import Darwin
import Foundation

// MARK: - KeePassXC Native Messaging + Python KDBX/NaCl Daemon Bridge

final class KeePassDaemonBridge: @unchecked Sendable {
    static let shared = KeePassDaemonBridge()

    private let lock = NSLock()
    private var process: Process?
    private var stdinHandle: FileHandle?
    private var readerThread: Thread?
    private var nextId: Int = 1
    private var pending: [Int: CheckedContinuation<[String: Any], Error>] = [:]
    private var eventHandler: (@Sendable ([String: Any]) -> Void)?

    private init() {}

    // MARK: - Paths

    nonisolated static var supportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nook", isDirectory: true)
    }

    nonisolated static var venvDir: URL {
        supportDir.appendingPathComponent("kpxc-venv", isDirectory: true)
    }

    nonisolated static var venvPythonURL: URL {
        venvDir.appendingPathComponent("bin/python")
    }

    nonisolated static var daemonScriptURL: URL {
        supportDir.appendingPathComponent("kpxc_daemon.py")
    }

    /// Official KeePassXC macOS socket path matching BrowserShared::localServerPath()
    nonisolated static func browserServerSocketPath() -> String {
        let size = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
        if size > 0 && size <= 1024 {
            var buf = [CChar](repeating: 0, count: size)
            confstr(_CS_DARWIN_USER_TEMP_DIR, &buf, size)
            var dir = String(cString: buf)
            if dir.hasSuffix("/") { dir.removeLast() }
            return dir + "/org.keepassxc.KeePassXC.BrowserServer"
        }
        var tmp = NSTemporaryDirectory()
        if tmp.hasSuffix("/") { tmp.removeLast() }
        return tmp + "/org.keepassxc.KeePassXC.BrowserServer"
    }

    nonisolated static func proxyBinaryPath() -> String {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/nook-kpxc-proxy").path
        if FileManager.default.isExecutableFile(atPath: bundled) {
            return bundled
        }
        let applicationsNook = "/Applications/Nook.app/Contents/MacOS/nook-kpxc-proxy"
        if FileManager.default.isExecutableFile(atPath: applicationsNook) {
            return applicationsNook
        }
        let desktopNook = NSHomeDirectory() + "/Desktop/Nook.app/Contents/MacOS/nook-kpxc-proxy"
        if FileManager.default.isExecutableFile(atPath: desktopNook) {
            return desktopNook
        }
        return bundled
    }

    nonisolated static func isRuntimeAvailable() -> Bool {
        FileManager.default.isExecutableFile(atPath: venvPythonURL.path)
    }

    nonisolated static func ensureDaemonScript() throws -> URL {
        try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let current = (try? String(contentsOf: daemonScriptURL, encoding: .utf8)) ?? ""
        if current != daemonScriptSource {
            try daemonScriptSource.write(to: daemonScriptURL, atomically: true, encoding: .utf8)
        }
        return daemonScriptURL
    }

    // MARK: - Event Registration & Daemon Lifecycle

    func setEventHandler(_ handler: @escaping @Sendable ([String: Any]) -> Void) {
        lock.lock()
        eventHandler = handler
        lock.unlock()
    }

    func ensureStarted() throws {
        lock.lock()
        defer { lock.unlock() }
        try startProcessLocked()
    }

    func shutdown() {
        lock.lock()
        let toFail = pending
        pending.removeAll()
        try? stdinHandle?.close()
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
        stdinHandle = nil
        readerThread = nil
        lock.unlock()

        let err = NSError(domain: "MarkKeePass", code: -99, userInfo: [NSLocalizedDescriptionKey: tr("Daemon arrêté")])
        for (_, cont) in toFail {
            cont.resume(throwing: err)
        }
    }

    func call(cmd: String, args: [String: Any] = [:]) async throws -> [String: Any] {
        return try await withCheckedThrowingContinuation { cont in
            lock.lock()
            var insertedReqId: Int? = nil
            do {
                try startProcessLocked()
                guard let stdinHandle else {
                    throw NSError(domain: "MarkKeePass", code: -10, userInfo: [NSLocalizedDescriptionKey: "Pipe daemon indisponible"])
                }
                let reqId = nextId
                nextId += 1
                let payload: [String: Any] = [
                    "id": reqId,
                    "cmd": cmd,
                    "args": args,
                ]
                var lineData = try JSONSerialization.data(withJSONObject: payload)
                lineData.append(0x0A)
                pending[reqId] = cont
                insertedReqId = reqId
                try stdinHandle.write(contentsOf: lineData)
                lock.unlock()
            } catch {
                let toResume: CheckedContinuation<[String: Any], Error>?
                if let reqId = insertedReqId {
                    toResume = pending.removeValue(forKey: reqId)
                } else {
                    toResume = cont
                }
                lock.unlock()
                toResume?.resume(throwing: error)
            }
        }
    }

    private func startProcessLocked() throws {
        if let proc = process, proc.isRunning {
            return
        }
        guard FileManager.default.isExecutableFile(atPath: Self.venvPythonURL.path) else {
            throw NSError(domain: "MarkKeePass", code: -11, userInfo: [NSLocalizedDescriptionKey: tr("Moteur KeePassXC Python non installé.")])
        }

        let scriptURL = try Self.ensureDaemonScript()
        let socketPath = Self.browserServerSocketPath()

        let proc = Process()
        proc.executableURL = Self.venvPythonURL
        proc.arguments = [scriptURL.path, "--socket-path", socketPath]
        var env = ArgosTranslateService.nonInteractiveEnv()
        env["PYTHONUNBUFFERED"] = "1"
        proc.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        try proc.run()
        self.process = proc
        self.stdinHandle = inPipe.fileHandleForWriting

        let outHandle = outPipe.fileHandleForReading
        let thread = Thread { [weak self] in
            self?.readLoop(handle: outHandle)
        }
        thread.name = "io.github.originels.nook.KPXCReader"
        self.readerThread = thread
        thread.start()
    }

    private func readLoop(handle: FileHandle) {
        var buffer = Data()
        while true {
            if let nlRange = buffer.firstRange(of: Data([0x0A])) {
                let lineData = buffer.subdata(in: buffer.startIndex..<nlRange.lowerBound)
                buffer.removeSubrange(buffer.startIndex..<nlRange.upperBound)
                if let line = String(data: lineData, encoding: .utf8) {
                    handleOutputLine(line)
                }
                continue
            }
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
        }

        // EOF: fail pending continuations & mark process dead
        lock.lock()
        let dropped = pending
        pending.removeAll()
        process = nil
        stdinHandle = nil
        readerThread = nil
        lock.unlock()

        let err = NSError(domain: "MarkKeePass", code: -12, userInfo: [NSLocalizedDescriptionKey: tr("Moteur KeePassXC fermé")])
        for (_, cont) in dropped {
            cont.resume(throwing: err)
        }
    }

    private func handleOutputLine(_ line: String) {
        if line.hasPrefix("__KPXC_EVENT__:") {
            let jsonStr = String(line.dropFirst("__KPXC_EVENT__:".count))
            guard let data = jsonStr.data(using: .utf8),
                  let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return
            }
            lock.lock()
            let handler = eventHandler
            lock.unlock()
            handler?(dict)
            return
        }

        guard line.hasPrefix("__KPXC_JSON__:") else { return }
        let jsonStr = String(line.dropFirst("__KPXC_JSON__:".count))
        guard let data = jsonStr.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let reqId = dict["id"] as? Int else {
            return
        }

        lock.lock()
        let cont = pending.removeValue(forKey: reqId)
        lock.unlock()

        guard let cont else { return }
        if dict["ok"] as? Bool == true {
            cont.resume(returning: dict)
        } else {
            let msg = (dict["error"] as? String) ?? tr("Erreur coffre d’identifiants")
            cont.resume(throwing: NSError(domain: "MarkKeePass", code: -13, userInfo: [NSLocalizedDescriptionKey: msg]))
        }
    }

    // MARK: - Runtime Installation (python@3.12 + pykeepass + pynacl + pyotp)

    nonisolated static func installRuntime(progress: @escaping @Sendable (String) -> Void) -> Result<Void, Error> {
        let env = ArgosTranslateService.nonInteractiveEnv()
        do {
            try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
            _ = try ensureDaemonScript()

            if verifyRuntimeImport() {
                progress(tr("Moteur de sécurité prêt"))
                return .success(())
            }

            var pyBin = ArgosTranslateService.findCompatibleBrewPython()
            if pyBin == nil {
                guard let brew = ShellTools.findExecutable(["brew"])?.path else {
                    throw NSError(domain: "MarkKeePass", code: -20, userInfo: [NSLocalizedDescriptionKey: tr("Homebrew requis pour Python 3.12")])
                }
                progress(tr("Téléchargement de Python 3.12…"))
                _ = runSync(brew, ["install", "python@3.12"], env: env)
                pyBin = ArgosTranslateService.findCompatibleBrewPython()
            }

            guard let pyBin else {
                throw NSError(domain: "MarkKeePass", code: -21, userInfo: [NSLocalizedDescriptionKey: "Python 3.12 introuvable"])
            }

            if !FileManager.default.isExecutableFile(atPath: venvPythonURL.path) {
                progress(tr("Création de l’environnement sécurisé…"))
                let (c, out) = runSync(pyBin, ["-m", "venv", venvDir.path], env: env)
                guard c == 0 else {
                    throw NSError(domain: "MarkKeePass", code: Int(c), userInfo: [NSLocalizedDescriptionKey: out])
                }
            }

            progress(tr("Installation des composants de chiffrement & 2FA…"))
            let (c2, out2) = runSync(venvPythonURL.path, ["-m", "pip", "install", "--upgrade", "pip", "pykeepass", "pynacl", "pyotp", "cbor2", "cryptography"], env: env)
            guard c2 == 0 else {
                throw NSError(domain: "MarkKeePass", code: Int(c2), userInfo: [NSLocalizedDescriptionKey: out2])
            }
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    nonisolated static func verifyRuntimeImport() -> Bool {
        guard FileManager.default.isExecutableFile(atPath: venvPythonURL.path) else { return false }
        let (code, _) = runSync(venvPythonURL.path, ["-c", "import pykeepass, nacl.bindings, pyotp, cbor2, cryptography"], env: ArgosTranslateService.nonInteractiveEnv())
        return code == 0
    }

    nonisolated private static func runSync(_ exe: String, _ args: [String], env: [String: String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
        } catch {
            return (-1, error.localizedDescription)
        }
    }

    // MARK: - Browser Native Messaging Manifest Management

    private struct BrowserTarget {
        let name: String
        let appPaths: [String]
        let supportDir: URL
        let manifestPath: URL
        let isFirefox: Bool
    }

    private nonisolated static var browserTargets: [BrowserTarget] {
        let appSup = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return [
            BrowserTarget(
                name: "Google Chrome",
                appPaths: ["/Applications/Google Chrome.app"],
                supportDir: appSup.appendingPathComponent("Google/Chrome", isDirectory: true),
                manifestPath: appSup.appendingPathComponent("Google/Chrome/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json"),
                isFirefox: false
            ),
            BrowserTarget(
                name: "Brave Browser",
                appPaths: ["/Applications/Brave Browser.app"],
                supportDir: appSup.appendingPathComponent("BraveSoftware/Brave-Browser", isDirectory: true),
                manifestPath: appSup.appendingPathComponent("BraveSoftware/Brave-Browser/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json"),
                isFirefox: false
            ),
            BrowserTarget(
                name: "Arc",
                appPaths: ["/Applications/Arc.app"],
                supportDir: appSup.appendingPathComponent("Arc/User Data", isDirectory: true),
                manifestPath: appSup.appendingPathComponent("Arc/User Data/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json"),
                isFirefox: false
            ),
            BrowserTarget(
                name: "Microsoft Edge",
                appPaths: ["/Applications/Microsoft Edge.app"],
                supportDir: appSup.appendingPathComponent("Microsoft Edge", isDirectory: true),
                manifestPath: appSup.appendingPathComponent("Microsoft Edge/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json"),
                isFirefox: false
            ),
            BrowserTarget(
                name: "Chromium",
                appPaths: ["/Applications/Chromium.app"],
                supportDir: appSup.appendingPathComponent("Chromium", isDirectory: true),
                manifestPath: appSup.appendingPathComponent("Chromium/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json"),
                isFirefox: false
            ),
            BrowserTarget(
                name: "Vivaldi",
                appPaths: ["/Applications/Vivaldi.app"],
                supportDir: appSup.appendingPathComponent("Vivaldi", isDirectory: true),
                manifestPath: appSup.appendingPathComponent("Vivaldi/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json"),
                isFirefox: false
            ),
            BrowserTarget(
                name: "Firefox",
                appPaths: ["/Applications/Firefox.app"],
                supportDir: appSup.appendingPathComponent("Mozilla", isDirectory: true),
                manifestPath: appSup.appendingPathComponent("Mozilla/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json"),
                isFirefox: true
            ),
        ]
    }

    nonisolated static func inspectBrowsers() -> [KeePassBrowserStatus] {
        let proxy = proxyBinaryPath()
        let fm = FileManager.default
        return browserTargets.map { target in
            let installed = target.appPaths.contains { fm.fileExists(atPath: $0) } || fm.fileExists(atPath: target.supportDir.path)
            var configured = false
            if let data = try? Data(contentsOf: target.manifestPath),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let path = json["path"] as? String {
                configured = (path == proxy) && fm.isExecutableFile(atPath: path)
            }
            return KeePassBrowserStatus(
                name: target.name,
                appInstalled: installed,
                manifestPath: target.manifestPath.path,
                isConfigured: configured
            )
        }
    }

    nonisolated static func installBrowserManifests(onlyInstalled: Bool = true) -> Int {
        let proxy = proxyBinaryPath()
        let fm = FileManager.default
        var updated = 0

        for target in browserTargets {
            let installed = target.appPaths.contains { fm.fileExists(atPath: $0) } || fm.fileExists(atPath: target.supportDir.path)
            if onlyInstalled && !installed { continue }

            let dir = target.manifestPath.deletingLastPathComponent()
            var payload: [String: Any] = [
                "name": "org.keepassxc.keepassxc_browser",
                "description": "Nook KeePassXC integration with native messaging support",
                "path": proxy,
                "type": "stdio",
            ]
            if target.isFirefox {
                payload["allowed_extensions"] = ["keepassxc-browser@keepassxc.org"]
            } else {
                payload["allowed_origins"] = [
                    "chrome-extension://pdffhmdngciaglkoonimfcmckehcpafo/",
                    "chrome-extension://oboonakemofpalcgghocfoadofidjkkk/",
                ]
            }

            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
                try data.write(to: target.manifestPath, options: .atomic)
                updated += 1
            } catch {
                NSLog("[Nook KeePass] Failed to write manifest %@: %@", target.manifestPath.path, error.localizedDescription)
            }
        }
        return updated
    }

    // MARK: - Embedded Python Daemon + NaCl Browser Socket Server (kpxc_daemon.py)

    nonisolated private static let daemonScriptSource = #"""
import argparse
import base64
import csv
import datetime
import gc
import hashlib
import json
import os
import secrets
import socket
import string
import struct
import sys
import threading
import time
import urllib.parse
import urllib.request
import uuid as uuid_mod
from io import StringIO

import cbor2
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec, ed25519, padding, rsa
import lxml.etree as ET
import nacl.bindings
import nacl.public
import pykeepass
from pykeepass import PyKeePass, create_database
import pyotp

KEEPASSXC_VERSION = "2.7.9"
JSON_PREFIX = "__KPXC_JSON__:"
EVENT_PREFIX = "__KPXC_EVENT__:"
BROWSER_KEY_PREFIX = "KPXC_BROWSER_"
SETTINGS_ENTRY_TITLE = "KeePassXC-Browser Settings"
DEFAULT_BROWSER_GROUP = "KeePassXC-Browser Passwords"
PASSKEYS_DEFAULT_GROUP = "KeePassXC-Browser Passkeys"
PASSKEY_AAGUID_HEX = "fdb141b25d84443e8a354698c205a502"
LOOKALIKE_CHARS = set("Il1O0|`")


def b64url_encode(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def b64url_decode(s: str) -> bytes:
    pad = (-len(s)) % 4
    return base64.urlsafe_b64decode(s + ("=" * pad))

DICEWARE_WORDS = [
    "acier", "actuel", "adresse", "agent", "agile", "aigle", "aire", "alarme",
    "album", "algue", "allier", "alpin", "ambre", "ami", "ancre", "angle",
    "anime", "antenne", "appel", "appui", "arbre", "arc", "argent", "armure",
    "arome", "art", "asphalte", "astuce", "atelier", "atome", "aube", "audio",
    "aurore", "autre", "aval", "avion", "azote", "azur", "badge", "bague",
    "baie", "balade", "balcon", "balle", "bambou", "banane", "banc", "banque",
    "barque", "barre", "basalt", "bassin", "bateau", "batterie", "bazar", "beaute",
    "bec", "beige", "belier", "berceau", "berger", "beta", "beton", "biche",
    "bidon", "bijou", "bilan", "bille", "billet", "binaire", "biseau", "blason",
    "bleu", "bloc", "blond", "bobine", "boite", "bolide", "bombe", "bonus",
    "bord", "borne", "bosquet", "botte", "boucle", "bouee", "bouge", "boule",
    "bouquet", "bourge", "bourse", "boussole", "bouton", "boxe", "branche", "bras",
    "bravo", "brebis", "brise", "broche", "bronze", "brosse", "bruit", "brume",
    "budget", "buffle", "buisson", "bulle", "bureau", "buste", "butin", "cabane",
    "cable", "cacao", "cache", "cactus", "cadran", "cadre", "cafe", "cage",
    "cahier", "caillou", "caisse", "calme", "camera", "camion", "camp", "canal",
    "canape", "canard", "canne", "canon", "canton", "cap", "capot", "capsule",
    "capteur", "carafe", "carbone", "cargo", "carnet", "carre", "carte", "carton",
    "cascade", "casque", "casser", "castle", "castor", "cause", "cavalier", "cave",
    "ceinture", "cellule", "cendre", "centre", "cercle", "cerise", "certes", "cesar",
    "chacun", "chaine", "chaise", "chalet", "chaleur", "champ", "chance", "change",
    "chant", "chaos", "chapeau", "chapitre", "charbon", "charge", "charme", "charte",
    "chasse", "chat", "chateau", "chaud", "chemin", "chemise", "chene", "cheque",
    "cheval", "cheveu", "chevre", "chiffre", "chimie", "chloe", "choc", "choeur",
    "choix", "chose", "chrome", "chrono", "chute", "cible", "cidre", "ciel",
    "cierge", "cigale", "cigare", "cil", "cime", "ciment", "cinema", "cintre",
    "cirque", "ciseau", "citron", "civet", "clair", "clame", "clapet", "clarte",
    "classe", "clavier", "cle", "client", "climat", "cloche", "clone", "clore",
    "clou", "clown", "club", "cobalt", "cobra", "cocon", "code", "coeur",
    "coffre", "coiffe", "coin", "col", "colere", "colis", "colle", "colline",
    "colonel", "colonne", "combat", "comete", "comite", "comme", "compact", "compas",
    "compte", "comte", "concert", "conduit", "confort", "congre", "conseil", "console",
    "conte", "contour", "contrat", "convoi", "copain", "copie", "coque", "corail",
    "corbeau", "corde", "cornet", "corps", "corsair", "cortege", "cosmos", "cote",
    "coton", "couche", "coude", "coule", "couleur", "couloir", "coup", "coupe",
    "couple", "cour", "courant", "courbe", "coureur", "courge", "course", "court",
    "cousin", "cout", "couteau", "couture", "couvert", "crabe", "craie", "crane",
    "cratere", "crayon", "creme", "crepe", "crete", "creux", "cri", "crime",
    "crin", "crise", "cristal", "crochet", "croire", "croix", "croquis", "croute",
    "cruche", "cube", "cueillir", "cuir", "cuisine", "cuivre", "culotte", "culture",
    "cumul", "cupule", "cure", "curieux", "curseur", "curve", "cycle", "cygne",
    "cylindre", "dague", "dahlia", "dalle", "dame", "danger", "danse", "dard",
    "date", "dauphin", "debat", "debit", "debut", "decale", "deces", "dechet",
    "decide", "declic", "decor", "dedans", "defaut", "defi", "degre", "dehors",
    "delai", "delice", "delta", "demain", "demande", "demi", "demon", "dense",
    "dent", "depart", "depense", "depit", "depot", "depuis", "dernier", "derobe",
    "desert", "design", "desir", "dessin", "destin", "detail", "detour", "dette",
    "deuil", "devant", "devenir", "devin", "devoir", "devise", "diable", "diademe",
    "diamant", "diapo", "dicton", "diesel", "diffus", "digue", "dilue", "dinde",
    "diner", "dingue", "diode", "diplome", "direct", "dirige", "disc", "disque",
    "distanc", "divers", "divin", "dix", "docile", "dock", "docteur", "dogme",
    "doigt", "dollar", "domaine", "domino", "dompte", "don", "donjon", "donnee",
    "donneur", "dorer", "dormir", "dorsal", "dos", "dose", "dossier", "dot",
    "douane", "double", "douce", "douche", "douer", "douleur", "doute", "doux",
    "douze", "dragon", "drame", "drap", "drapeau", "dresser", "droit", "drole",
    "drone", "duc", "duel", "dune", "duo", "dupe", "durable", "duree",
    "dur", "duvet", "dynamo", "eau", "ebene", "ebloui", "ecaille", "ecart",
    "echange", "echappe", "echarpe", "echec", "echelle", "echine", "echo", "eclair",
    "eclat", "eclipse", "ecluse", "ecole", "ecorce", "ecoute", "ecran", "ecrevis",
    "ecrire", "ecrit", "ecrou", "ecume", "ecureuil", "edifice", "edition", "effet",
    "effort", "egal", "egard", "eglise", "ego", "elan", "elargi", "elegie",
    "element", "eleve", "elire", "elite", "ellipse", "eloge", "eloigne", "elude",
    "email", "emane", "embleme", "embrun", "emeraud", "emigre", "emotion", "empire",
    "emploi", "emport", "emprein", "emprunt", "encan", "encens", "enclin", "enclos",
    "encoche", "encore", "encre", "endive", "endroit", "enduit", "energie", "enfance",
    "enfant", "enfer", "enfin", "enfler", "enfoui", "engage", "engin", "engrais",
    "enigme", "enjeu", "enleve", "ennemi", "ennui", "enorme", "enquete", "enrager",
    "ensuite", "entame", "entente", "entier", "entoure", "entrain", "entree", "entrer",
    "envers", "envie", "envoi", "epais", "epargne", "epars", "epaule", "epee",
    "eperon", "epi", "epice", "epier", "epilogue", "epinard", "epine", "epingle",
    "episode", "epoque", "epouse", "epreuve", "epuiser", "equipe", "equite", "erable",
    "ere", "ergot", "ermite", "errance", "erreur", "escale", "espace", "espece",
    "espoir", "esprit", "essai", "essence", "essor", "est", "estime", "etabli",
    "etage", "etain", "etaler", "etalon", "etang", "etape", "etat", "ete",
    "eteindre", "etendue", "eternel", "ethique", "etoffe", "etoile", "etonne", "etouffe",
    "etrange", "etre", "etrier", "etroit", "etude", "etui", "evader", "evaluer",
    "evasion", "eveil", "event", "everest", "evier", "eviter", "evoquer", "exact",
    "examen", "exces", "excuse", "exemple", "exerce", "exil", "exister", "exode",
    "expert", "exploit", "export", "expose", "express", "extase", "externe", "extra",
    "extreme", "fable", "facade", "face", "fache", "facile", "facon", "facteur",
    "fade", "fagot", "faible", "faille", "faim", "faire", "faisan", "fait",
    "falaise", "falloir", "fameux", "famille", "famine", "fan", "fanfare", "fantome",
    "farce", "fardeau", "farine", "farouche", "fascine", "fast", "fatal", "fatigue",
    "faucon", "faune", "faute", "fauve", "faveur", "favori", "fecond", "fee",
    "feindre", "feler", "felin", "femme", "fendre", "fenetre", "fente", "fer",
    "ferme", "fermet", "feroce", "fertile", "fete", "feu", "feuille", "feutre",
    "feve", "fiable", "fiacre", "fiance", "fibre", "ficelle", "fiche", "fictif",
    "fidele", "fief", "fier", "fievre", "figaro", "figer", "figue", "figure",
    "fil", "filiere", "fille", "film", "filon", "filtre", "fin", "final",
    "finance", "finesse", "fini", "fiole", "firme", "fiscal", "fissure", "fixe",
    "flacon", "flair", "flamme", "flan", "flanc", "flaque", "flash", "flatter",
    "fleau", "fleche", "fleur", "fleuve", "flex", "flocon", "flot", "flotte",
    "flou", "fluide", "flute", "flux", "focale", "foi", "foie", "foin",
    "foire", "fois", "folie", "fonce", "fond", "fondre", "fontaine", "fonte",
    "forage", "force", "foret", "forge", "forme", "formule", "fort", "fortune",
    "forum", "fosse", "fossile", "fou", "foudre", "fouet", "fougue", "fouille",
    "foule", "four", "fourbe", "fourche", "fourmi", "foyer", "fracas", "fragile",
    "frai", "fraise", "franc", "frange", "frappe", "fraude", "frayer", "frein",
    "frelon", "fremir", "frene", "frere", "fresque", "fret", "friand", "friche",
    "frigo", "frime", "frisson", "frite", "frivole", "froid", "froisse", "froler",
    "fromage", "fronde", "front", "frotter", "fruit", "fuir", "fuite", "fumee",
    "fumer", "fumier", "funebre", "fureur", "furie", "fuseau", "fusee", "fusil",
    "fusion", "fut", "futile", "futur", "gabarit", "gache", "gadget", "gaffe",
    "gage", "gagnant", "gagner", "gai", "gain", "gaine", "gala", "galaxie",
    "galere", "galet", "galop", "gambade", "gamelle", "gamme", "gant", "garage",
    "garant", "garcon", "garde", "gardien", "gare", "garnir", "garrot", "gaspi",
    "gateau", "gater", "gauche", "gaufre", "gaule", "gave", "gaz", "gazelle",
    "gazon", "geant", "gel", "gelee", "gemir", "gemme", "gendre", "gene",
    "general", "genese", "genet", "genie", "genou", "genre", "gens", "gentil",
    "geode", "gerbe", "gerer", "germe", "geste", "gestion", "gibier", "gifle",
    "gigogne", "gigot", "gilet", "girafe", "girofle", "gite", "givre", "glace",
    "glacier", "glaive", "gland", "glane", "glisse", "globe", "gloire", "glorie",
    "glouton", "glu", "glycine", "gnome", "goal", "gobelet", "goeland", "golfe",
    "gomme", "gond", "gondole", "gonfle", "gorge", "gosier", "gouffre", "goujon",
    "goulot", "goupil", "gourde", "gourmand", "gout", "goutte", "grace", "grade",
    "gradin", "grain", "graine", "graisse", "gramme", "grand", "grange", "granit",
    "grappe", "gras", "gratter", "gratuit", "grave", "gravier", "gravite", "gre",
    "grec", "greffe", "grele", "grelot", "grenade", "grenier", "grenoui", "greve",
    "grief", "griffe", "grignot", "grille", "grillon", "grimace", "grimper", "grincer",
    "grippe", "gris", "grive", "groin", "gronder", "gros", "grosse", "grotte",
    "groupe", "grue", "gruyere", "gue", "guenon", "guepe", "guere", "guerir",
    "guerre", "guet", "gueule", "gui", "guichet", "guide", "guidon", "guigne",
    "guilde", "guimauv", "guise", "guitare", "gustav", "gymnase", "habile", "habit",
    "habiter", "hache", "haie", "haine", "haleine", "haler", "halo", "halte",
    "hamac", "hameau", "hamecon", "hampe", "hamster", "hanche", "hangar", "hanter",
    "happer", "harang", "haras", "hardi", "hareng", "haricot", "harnais", "harpe",
    "hasard", "hate", "hausse", "haut", "havre", "heberger", "helas", "helice",
    "helium", "herbe", "herisson", "heriter", "hermine", "heros", "herse", "hesiter",
    "hetre", "heure", "heureux", "heurter", "hibou", "hideux", "hier", "histoire",
    "hiver", "hochet", "homard", "homme", "homony", "hongre", "honnete", "honneur",
    "honte", "hopital", "hoquet", "horaire", "horde", "horizon", "horloge", "hormis",
    "horreur", "hors", "hostile", "hote", "hotel", "hotte", "houblon", "houille",
    "houle", "houppe", "hourra", "house", "housse", "hublot", "huche", "hue",
    "huile", "huit", "huitre", "humain", "humble", "humeur", "humide", "humour",
    "huppe", "hurler", "hutte", "hybride", "hydre", "hyene", "hymne", "hyper",
]

stdout_lock = threading.Lock()
vault_lock = threading.RLock()


def emit_json(payload: dict):
    with stdout_lock:
        sys.stdout.write(JSON_PREFIX + json.dumps(payload, ensure_ascii=False) + "\n")
        sys.stdout.flush()


def emit_event(payload: dict):
    with stdout_lock:
        sys.stdout.write(EVENT_PREFIX + json.dumps(payload, ensure_ascii=False) + "\n")
        sys.stdout.flush()


def increment_nonce(nonce_b64: str) -> str:
    raw = base64.b64decode(nonce_b64)
    if len(raw) != nacl.bindings.crypto_box_NONCEBYTES:
        raise ValueError("Invalid nonce length")
    inc = nacl.bindings.sodium_increment(raw)
    return base64.b64encode(inc).decode("ascii")


def calculate_totp(otp_str: str):
    if not otp_str:
        return None, None
    try:
        otp_str = otp_str.strip()
        if otp_str.startswith("otpauth://"):
            totp = pyotp.parse_uri(otp_str)
            if isinstance(totp, pyotp.TOTP):
                now = time.time()
                rem = max(1, totp.interval - int(now) % totp.interval)
                return totp.now(), rem
        else:
            cleaned = "".join(otp_str.split()).upper()
            totp = pyotp.TOTP(cleaned)
            now = time.time()
            rem = max(1, totp.interval - int(now) % totp.interval)
            return totp.now(), rem
    except Exception:
        return None, None
    return None, None


def extract_host(url: str) -> str:
    if not url:
        return ""
    u = url.strip()
    if "://" not in u:
        u = "https://" + u
    try:
        parsed = urllib.parse.urlparse(u)
        host = (parsed.hostname or "").lower()
        if host.startswith("www."):
            host = host[4:]
        return host
    except Exception:
        return ""


def hosts_match(site_host: str, entry_url: str) -> bool:
    e_host = extract_host(entry_url)
    if not site_host or not e_host:
        return False
    if site_host == e_host:
        return True
    if site_host.endswith("." + e_host) or e_host.endswith("." + site_host):
        return True
    s_parts = site_host.split(".")
    e_parts = e_host.split(".")
    if len(s_parts) >= 2 and len(e_parts) >= 2 and s_parts[-2:] == e_parts[-2:]:
        # Avoid false positives on generic co.uk if TLD <= 3 chars and 2-part domain is short SLD
        if len(s_parts[-2]) > 3:
            return True
    return False


class KeePassState:
    def __init__(self):
        self.kp: PyKeePass | None = None
        self.db_path: str = ""
        self.browser_enabled: bool = True
        self.pending_associations: dict[str, dict] = {}
        self.pending_passkeys: dict[str, dict] = {}
        self.unlock_waiters: list[threading.Event] = []
        self.last_unlock_prompt_ts: float = 0.0
        self.gen_config: dict = {
            "isPassphrase": False,
            "length": 20,
            "useUpper": True,
            "useLower": True,
            "useDigits": True,
            "useSpecial": True,
            "excludeLookAlike": False,
            "excludedChars": "",
            "wordCount": 6,
            "separator": "-",
            "capitalize": True,
        }
        self.client_sessions: dict[str, dict] = {}
        self.active_sockets: list[socket.socket] = []

    def generate_password(self, cfg: dict | None = None) -> str:
        c = cfg or self.gen_config
        if c.get("isPassphrase"):
            count = max(3, min(24, int(c.get("wordCount", 6))))
            sep = str(c.get("separator", "-"))
            cap = bool(c.get("capitalize", True))
            words = [secrets.choice(DICEWARE_WORDS) for _ in range(count)]
            if cap:
                words = [w.capitalize() for w in words]
            return sep.join(words)

        length = max(4, min(128, int(c.get("length", 20))))
        groups = []
        excluded = set(str(c.get("excludedChars", "")))
        if c.get("excludeLookAlike"):
            excluded |= LOOKALIKE_CHARS

        if c.get("useLower", True):
            pool = [ch for ch in string.ascii_lowercase if ch not in excluded]
            if pool:
                groups.append(pool)
        if c.get("useUpper", True):
            pool = [ch for ch in string.ascii_uppercase if ch not in excluded]
            if pool:
                groups.append(pool)
        if c.get("useDigits", True):
            pool = [ch for ch in string.digits if ch not in excluded]
            if pool:
                groups.append(pool)
        if c.get("useSpecial", True):
            specials = "!@#$%^&*()-_=+[]{};:,.<>?/"
            pool = [ch for ch in specials if ch not in excluded]
            if pool:
                groups.append(pool)

        if not groups:
            groups = [list(string.ascii_letters + string.digits)]

        all_chars = [ch for g in groups for ch in g]
        chars = [secrets.choice(g) for g in groups if length >= len(groups)]
        while len(chars) < length:
            chars.append(secrets.choice(all_chars))
        secrets.SystemRandom().shuffle(chars)
        return "".join(chars[:length])

    def database_hash(self) -> str:
        if not self.kp or not self.kp.root_group:
            return ""
        return hashlib.sha256(self.kp.root_group.uuid.hex.encode("utf-8")).hexdigest()

    def _custom_icons_map(self) -> dict[str, str]:
        if not self.kp:
            return {}
        icons = {}
        for icon in self.kp.tree.xpath("//Meta/CustomIcons/Icon"):
            u = icon.findtext("UUID")
            d = icon.findtext("Data")
            if u and d:
                icons[u.strip()] = d.strip()
        return icons

    def _browser_keys(self) -> list[dict]:
        if not self.kp:
            return []
        keys = []
        created_map = {}
        for item in self.kp.tree.xpath("//Meta/CustomData/Item"):
            k = item.findtext("Key") or ""
            v = item.findtext("Value") or ""
            if k.startswith(BROWSER_KEY_PREFIX + "_CREATED_"):
                cid = k[len(BROWSER_KEY_PREFIX + "_CREATED_"):]
                created_map[cid] = v
        for item in self.kp.tree.xpath("//Meta/CustomData/Item"):
            k = item.findtext("Key") or ""
            v = item.findtext("Value") or ""
            if k.startswith(BROWSER_KEY_PREFIX) and not k.startswith(BROWSER_KEY_PREFIX + "_CREATED_"):
                cid = k[len(BROWSER_KEY_PREFIX):]
                keys.append({
                    "id": cid,
                    "publicKey": v,
                    "created": created_map.get(cid, ""),
                })
        # Also include legacy KeePassXC-Browser Settings entry custom strings
        if self.kp.root_group:
            for e in self.kp.root_group.entries:
                if e.title in (SETTINGS_ENTRY_TITLE, "keepassxc-browser Settings"):
                    for prop_k, prop_v in e.custom_properties.items():
                        if not any(x["id"] == prop_k for x in keys):
                            keys.append({"id": prop_k, "publicKey": prop_v or "", "created": "Legacy"})
        return keys

    def _verify_browser_key(self, kid: str, pubkey: str) -> bool:
        for item in self._browser_keys():
            if item["id"] == kid and item["publicKey"] == pubkey:
                return True
        return False

    def _store_browser_key(self, kid: str, pubkey: str):
        if not self.kp:
            return
        meta = self.kp.tree.find(".//Meta")
        if meta is None:
            return
        cd = meta.find("CustomData")
        if cd is None:
            cd = ET.SubElement(meta, "CustomData")

        full_key = BROWSER_KEY_PREFIX + kid
        created_key = BROWSER_KEY_PREFIX + "_CREATED_" + kid
        now_str = datetime.datetime.utcnow().strftime("%Y-%m-%d %H:%M:%S")

        for k_name, v_val in [(full_key, pubkey), (created_key, now_str)]:
            existing = next((it for it in cd.findall("Item") if it.findtext("Key") == k_name), None)
            if existing is not None:
                val_el = existing.find("Value")
                if val_el is not None:
                    val_el.text = v_val
            else:
                item = ET.SubElement(cd, "Item")
                ET.SubElement(item, "Key").text = k_name
                ET.SubElement(item, "Value").text = v_val
        self.kp.save()

    def _remove_browser_key(self, kid: str):
        if not self.kp:
            return
        cd = self.kp.tree.find(".//Meta/CustomData")
        if cd is not None:
            for it in list(cd.findall("Item")):
                k = it.findtext("Key") or ""
                if k in (BROWSER_KEY_PREFIX + kid, BROWSER_KEY_PREFIX + "_CREATED_" + kid):
                    cd.remove(it)
        if self.kp.root_group:
            for e in self.kp.root_group.entries:
                if e.title in (SETTINGS_ENTRY_TITLE, "keepassxc-browser Settings"):
                    if kid in e.custom_properties:
                        e.delete_custom_property(kid)
        self.kp.save()

    def serialize_snapshot(self) -> dict:
        if not self.kp:
            return {}
        kp = self.kp
        rb = kp.recyclebin_group
        rb_uuid = rb.uuid.hex if rb else None
        icons_map = self._custom_icons_map()

        groups_out = []
        for g in kp.groups:
            if g.is_root_group:
                path_str = g.name or "Root"
            else:
                path_str = "/".join(str(p) for p in g.path if p)
            groups_out.append({
                "uuid": g.uuid.hex,
                "name": g.name or "Root",
                "notes": g.notes or "",
                "parentUuid": g.parentgroup.uuid.hex if g.parentgroup else None,
                "path": path_str,
                "isRoot": bool(g.is_root_group),
                "isRecycleBin": bool(rb_uuid and g.uuid.hex == rb_uuid),
                "iconId": int(g.icon) if str(g.icon).isdigit() else 48,
                "entryCount": len(g.entries),
            })

        entries_out = []
        for e in kp.entries:
            if e.title in (SETTINGS_ENTRY_TITLE, "keepassxc-browser Settings"):
                continue
            grp = e.group
            grp_uuid = grp.uuid.hex if grp else ""
            is_trashed = False
            cur = grp
            while cur is not None:
                if rb_uuid and cur.uuid.hex == rb_uuid:
                    is_trashed = True
                    break
                cur = cur.parentgroup

            grp_path = "/".join(str(p) for p in grp.path if p) if grp else ""
            custom_icon_uuid = e._element.findtext("CustomIconUUID")
            custom_icon_b64 = icons_map.get(custom_icon_uuid.strip()) if custom_icon_uuid else None

            otp_uri = e.otp or ""
            totp_code, totp_rem = calculate_totp(otp_uri)

            custom_props = []
            passkey_rp = None
            passkey_user = None
            for k, v in (e.custom_properties or {}).items():
                if k == "KPEX_PASSKEY_RELYING_PARTY" and v:
                    passkey_rp = str(v)
                elif k == "KPEX_PASSKEY_USERNAME" and v:
                    passkey_user = str(v)
                if k.startswith("KPXC_") or k.startswith("KPEX_PASSKEY_"):
                    continue
                is_prot = False
                try:
                    is_prot = bool(e.is_custom_property_protected(k))
                except Exception:
                    pass
                custom_props.append({
                    "key": k,
                    "value": "" if v is None else str(v),
                    "isProtected": is_prot,
                })

            atts = []
            for a in (e.attachments or []):
                atts.append({
                    "id": int(a.id),
                    "filename": a.filename or f"piece_{a.id}",
                    "size": len(a.data) if a.data is not None else 0,
                })

            hist_out = []
            for idx, h in enumerate(e.history or []):
                hist_out.append({
                    "index": idx,
                    "title": h.title or "",
                    "username": h.username or "",
                    "password": h.password or "",
                    "url": h.url or "",
                    "notes": h.notes or "",
                    "mtime": h.mtime.isoformat() if h.mtime else "",
                })

            exp_iso = e.expiry_time.isoformat() if e.expiry_time else None
            entries_out.append({
                "uuid": e.uuid.hex,
                "groupUuid": grp_uuid,
                "groupPath": grp_path,
                "isTrashed": is_trashed,
                "title": e.title or "",
                "username": e.username or "",
                "password": e.password or "",
                "url": e.url or "",
                "notes": e.notes or "",
                "tags": list(e.tags or []),
                "iconId": int(e.icon) if str(e.icon).isdigit() else 0,
                "customIconBase64": custom_icon_b64,
                "expires": bool(e.expires),
                "expiryTime": exp_iso,
                "isExpired": bool(e.expired),
                "ctime": e.ctime.isoformat() if e.ctime else None,
                "mtime": e.mtime.isoformat() if e.mtime else None,
                "otpUri": otp_uri if otp_uri else None,
                "totpCode": totp_code,
                "totpRemaining": totp_rem,
                "autotypeEnabled": bool(e.autotype_enabled) if e.autotype_enabled is not None else True,
                "autotypeSequence": e.autotype_sequence,
                "customProperties": custom_props,
                "attachments": atts,
                "history": hist_out,
                "passkeyRpId": passkey_rp,
                "passkeyUsername": passkey_user,
            })

        ver = ".".join(str(x) for x in kp.version) if kp.version else "4.0"
        db_info = {
            "path": self.db_path,
            "name": kp.database_name or os.path.basename(self.db_path),
            "description": kp.database_description or "",
            "defaultUsername": kp.default_username or "",
            "version": f"KDBX {ver}",
            "kdf": str(kp.kdf_algorithm or "argon2"),
            "cipher": str(kp.encryption_algorithm or "aes256"),
            "databaseHash": self.database_hash(),
            "rootGroupUuid": kp.root_group.uuid.hex if kp.root_group else "",
            "recycleBinUuid": rb_uuid,
        }

        return {
            "database": db_info,
            "groups": groups_out,
            "entries": entries_out,
            "browserKeys": self._browser_keys(),
        }

    def broadcast_browser_event(self, payload: dict):
        data = json.dumps(payload, separators=(",", ":")).encode("utf-8")
        dead = []
        for s in list(self.active_sockets):
            try:
                s.sendall(data)
            except Exception:
                dead.append(s)
        for s in dead:
            try:
                self.active_sockets.remove(s)
            except ValueError:
                pass

    def _find_group_hex(self, group_hex: str):
        if not self.kp:
            return None
        try:
            u = uuid_mod.UUID(hex=group_hex)
            return self.kp.find_groups(uuid=u, first=True)
        except Exception:
            return None

    def _find_entry_hex(self, entry_hex: str):
        if not self.kp:
            return None
        try:
            u = uuid_mod.UUID(hex=entry_hex)
            return self.kp.find_entries(uuid=u, first=True)
        except Exception:
            return None

    def _is_entry_trashed(self, entry) -> bool:
        rb = self.kp.recyclebin_group if self.kp else None
        if not rb:
            return False
        cur = entry.group
        while cur is not None:
            if cur.uuid == rb.uuid:
                return True
            cur = cur.parentgroup
        return False

    # MARK: - Browser Server Protocol Handlers

    def handle_browser_message(self, sock: socket.socket, msg: dict) -> dict | None:
        if not self.browser_enabled:
            return None
        action = str(msg.get("action") or "")
        if not action:
            return {"action": "", "errorCode": "12", "error": "Incorrect action"}

        client_id = str(msg.get("clientID") or "")
        if action == "change-public-keys":
            pub_b64 = msg.get("publicKey") or ""
            nonce_b64 = msg.get("nonce") or ""
            if not pub_b64 or not nonce_b64 or not client_id:
                return {"action": action, "errorCode": "3", "error": "Client public key not received"}
            client_pk = base64.b64decode(pub_b64)
            host_sk = nacl.public.PrivateKey.generate()
            host_pk_b64 = base64.b64encode(bytes(host_sk.public_key)).decode("ascii")
            self.client_sessions[client_id] = {
                "client_pk": client_pk,
                "host_sk": bytes(host_sk),
                "host_pk_b64": host_pk_b64,
            }
            return {
                "action": action,
                "version": KEEPASSXC_VERSION,
                "publicKey": host_pk_b64,
                "nonce": increment_nonce(nonce_b64),
                "clientID": client_id,
                "success": "true",
            }

        session = self.client_sessions.get(client_id)
        if not session:
            return {"action": action, "errorCode": "3", "error": "Client public key not received"}

        # generate-password doesn't require an encrypted payload body
        if action == "generate-password":
            nonce_b64 = msg.get("nonce") or ""
            inc_nonce = increment_nonce(nonce_b64)
            with vault_lock:
                pw = self.generate_password()
            resp = self._build_encrypted_response(action, inc_nonce, {"password": pw}, session)
            if "requestID" in msg:
                resp["requestID"] = msg["requestID"]
            return resp

        nonce_b64 = msg.get("nonce") or ""
        enc_msg = msg.get("message") or ""
        try:
            nonce_raw = base64.b64decode(nonce_b64)
            ct_raw = base64.b64decode(enc_msg)
            plain = nacl.bindings.crypto_box_open_easy(ct_raw, nonce_raw, session["client_pk"], session["host_sk"])
            inner = json.loads(plain.decode("utf-8"))
            inc_nonce = increment_nonce(nonce_b64)
        except Exception:
            return {"action": action, "errorCode": "4", "error": "Cannot decrypt message"}

        cmd = inner.get("action") or action

        if cmd not in ("request-autotype", "generate-password", "lock-database", "passkeys-get-supported-rp") and self.kp is None:
            now_ts = time.time()
            trigger_flag = (
                str(msg.get("triggerUnlock", "")).lower() in ("true", "1")
                or str(inner.get("triggerUnlock", "")).lower() in ("true", "1")
            )
            interactive_action = cmd in ("associate", "passkeys-register", "passkeys-get", "set-login")
            should_prompt = trigger_flag or interactive_action or (
                cmd == "get-logins"
                and (now_ts - self.last_unlock_prompt_ts) > 8.0
            )
            if should_prompt:
                self.last_unlock_prompt_ts = now_ts
                ev = threading.Event()
                self.unlock_waiters.append(ev)
                emit_event({"event": "request_unlock", "action": cmd})
                ev.wait(timeout=60.0)
                if ev in self.unlock_waiters:
                    self.unlock_waiters.remove(ev)
                if self.kp is None:
                    emit_event({"event": "unlock_cancelled"})
            if self.kp is None:
                return {"action": action, "errorCode": "1", "error": "Database not opened"}

        if cmd == "get-databasehash":
            with vault_lock:
                return self._build_encrypted_response(action, inc_nonce, {"hash": self.database_hash()}, session)

        if cmd == "lock-database":
            with vault_lock:
                self.kp = None
                self.db_path = ""
                gc.collect()
            self.broadcast_browser_event({"action": "database-locked"})
            emit_event({"event": "vault_locked"})
            return {"action": action, "errorCode": "1", "error": "Database not opened"}

        if cmd == "test-associate":
            kid = inner.get("id") or ""
            kpub = inner.get("key") or ""
            with vault_lock:
                ok = self._verify_browser_key(kid, kpub)
                if not ok:
                    return {"action": action, "errorCode": "8", "error": "KeePassXC association failed"}
                return self._build_encrypted_response(action, inc_nonce, {"id": kid, "hash": self.database_hash()}, session)

        if cmd == "associate":
            id_key = inner.get("idKey") or inner.get("key") or ""
            req_id = secrets.token_hex(8)
            wait_ev = threading.Event()
            self.pending_associations[req_id] = {
                "event": wait_ev,
                "approved": False,
                "assignedId": f"Mark-{secrets.token_hex(3)}",
            }
            emit_event({
                "event": "associate_request",
                "requestId": req_id,
                "clientId": client_id,
                "idKey": id_key,
                "suggestedId": self.pending_associations[req_id]["assignedId"],
            })
            completed = wait_ev.wait(timeout=60.0)
            info = self.pending_associations.pop(req_id, None)
            if not completed:
                emit_event({"event": "associate_expired", "requestId": req_id})
            if not info or not info.get("approved") or self.kp is None:
                return {"action": action, "errorCode": "6", "error": "Action cancelled or denied"}
            assigned_id = info["assignedId"]
            with vault_lock:
                self._store_browser_key(assigned_id, id_key)
                db_hash = self.database_hash()
            emit_event({"event": "vault_updated"})
            return self._build_encrypted_response(action, inc_nonce, {"id": assigned_id, "hash": db_hash}, session)

        if cmd == "get-logins":
            keys = inner.get("keys") or []
            url = inner.get("url") or ""
            submit_url = inner.get("submitUrl") or ""
            if not url:
                return {"action": action, "errorCode": "14", "error": "No URL provided"}
            with vault_lock:
                if not any(self._verify_browser_key(k.get("id", ""), k.get("key", "")) for k in keys):
                    return {"action": action, "errorCode": "10", "error": "Encryption key is not recognized"}

                site_host = extract_host(url)
                submit_host = extract_host(submit_url)
                matched = []
                for e in self.kp.entries:
                    if e.title in (SETTINGS_ENTRY_TITLE, "keepassxc-browser Settings"):
                        continue
                    if self._is_entry_trashed(e):
                        continue
                    urls_to_check = [e.url or ""]
                    for pk, pv in (e.custom_properties or {}).items():
                        if pk.startswith("KPXC_ADDITIONAL_URL") or pk.upper().startswith("URL"):
                            if pv:
                                urls_to_check.append(str(pv))
                    if not any(hosts_match(site_host, u) or (submit_host and hosts_match(submit_host, u)) for u in urls_to_check if u):
                        continue
                    login_val = self.kp.deref(e.username or "") if e.username else ""
                    pass_val = self.kp.deref(e.password or "") if e.password else ""
                    item = {
                        "login": login_val,
                        "name": e.title or login_val or site_host,
                        "password": pass_val,
                        "uuid": e.uuid.hex,
                        "stringFields": [],
                    }
                    if e.expired:
                        item["expired"] = "true"
                    if e.otp:
                        totp_val, _ = calculate_totp(e.otp)
                        if totp_val:
                            item["totp"] = totp_val
                    for pk, pv in (e.custom_properties or {}).items():
                        if not pk.startswith("KPXC_") and pv is not None:
                            item["stringFields"].append({f"KPH: {pk}": str(pv)})
                    matched.append(item)

                if not matched:
                    return {"action": action, "errorCode": "15", "error": "No logins found"}
                return self._build_encrypted_response(
                    action,
                    inc_nonce,
                    {"count": str(len(matched)), "entries": matched, "hash": self.database_hash()},
                    session,
                )

        if cmd == "get-totp":
            entry_uuid = inner.get("uuid") or ""
            with vault_lock:
                e = self._find_entry_hex(entry_uuid)
                if not e or not e.otp:
                    return {"action": action, "errorCode": "18", "error": "No valid UUID provided"}
                code, _ = calculate_totp(e.otp)
                if not code:
                    return {"action": action, "errorCode": "18", "error": "TOTP unavailable"}
                return self._build_encrypted_response(action, inc_nonce, {"totp": code}, session)

        if cmd == "get-database-groups":
            with vault_lock:
                def serialize_group_tree(grp):
                    return {
                        "name": grp.name or "Root",
                        "uuid": grp.uuid.hex,
                        "children": [serialize_group_tree(c) for c in grp.subgroups],
                    }
                tree = [serialize_group_tree(self.kp.root_group)] if self.kp.root_group else []
                return self._build_encrypted_response(
                    action,
                    inc_nonce,
                    {"defaultGroup": DEFAULT_BROWSER_GROUP, "defaultGroupAlwaysAllow": False, "groups": tree},
                    session,
                )

        if cmd == "create-new-group":
            gname = (inner.get("groupName") or "").strip()
            if not gname:
                return {"action": action, "errorCode": "17", "error": "Cannot create new group"}
            with vault_lock:
                grp = self.kp.add_group(self.kp.root_group, gname)
                self.kp.save()
                res = {"name": grp.name, "uuid": grp.uuid.hex}
            emit_event({"event": "vault_updated"})
            return self._build_encrypted_response(action, inc_nonce, res, session)

        if cmd == "set-login":
            url = inner.get("url") or ""
            login = inner.get("login") or ""
            pw = inner.get("password") or ""
            entry_uuid = inner.get("uuid") or ""
            group_name = inner.get("group") or DEFAULT_BROWSER_GROUP
            group_uuid = inner.get("groupUuid") or ""
            with vault_lock:
                target_entry = self._find_entry_hex(entry_uuid) if entry_uuid else None
                if target_entry:
                    target_entry.save_history()
                    target_entry.username = login
                    target_entry.password = pw
                    if url:
                        target_entry.url = url
                else:
                    grp = self._find_group_hex(group_uuid) if group_uuid else None
                    if grp is None:
                        grp = self.kp.find_groups(name=group_name, first=True)
                    if grp is None:
                        grp = self.kp.add_group(self.kp.root_group, group_name)
                    title = extract_host(url) or login or "Nouvel identifiant"
                    self.kp.add_entry(grp, title, login, pw, url=url)
                self.kp.save()
                db_hash = self.database_hash()
            emit_event({"event": "vault_updated"})
            return self._build_encrypted_response(
                action,
                inc_nonce,
                {"count": None, "entries": None, "error": "", "hash": db_hash},
                session,
            )

        if cmd == "request-autotype":
            search = inner.get("search") or ""
            if self.kp is not None and search:
                with vault_lock:
                    host = extract_host(search) or search.lower()
                    for e in self.kp.entries:
                        if self._is_entry_trashed(e):
                            continue
                        if hosts_match(host, e.url or "") or host in (e.title or "").lower():
                            emit_event({"event": "request_autotype", "uuid": e.uuid.hex})
                            break
            return self._build_encrypted_response(action, inc_nonce, {}, session)

        if cmd == "passkeys-get-supported-rp":
            with vault_lock:
                rps = sorted({
                    str(e.custom_properties.get("KPEX_PASSKEY_RELYING_PARTY"))
                    for e in self.kp.entries
                    if not self._is_entry_trashed(e) and e.custom_properties and e.custom_properties.get("KPEX_PASSKEY_RELYING_PARTY")
                })
            return self._build_encrypted_response(action, inc_nonce, {"rpIds": rps}, session)

        if cmd == "passkeys-register":
            return self._handle_passkeys_register(action, inc_nonce, inner, session)

        if cmd == "passkeys-get":
            return self._handle_passkeys_get(action, inc_nonce, inner, session)

        return {"action": action, "errorCode": "12", "error": "Incorrect action"}

    def _find_passkey_entries(self, rp_id: str, cred_ids: list[str] | None = None):
        matches = []
        rp_low = rp_id.strip().lower().rstrip(".")
        norm_creds = {c.rstrip("=") for c in cred_ids if c} if cred_ids else None
        for e in self.kp.entries:
            if self._is_entry_trashed(e):
                continue
            props = e.custom_properties or {}
            erp = (props.get("KPEX_PASSKEY_RELYING_PARTY") or "").strip().lower().rstrip(".")
            cid = (props.get("KPEX_PASSKEY_CREDENTIAL_ID") or "").strip()
            pem = props.get("KPEX_PASSKEY_PRIVATE_KEY_PEM") or ""
            if not erp or not cid or not pem:
                continue
            if erp != rp_low and not (rp_low.endswith("." + erp)):
                continue
            if norm_creds is not None and cid.rstrip("=") not in norm_creds:
                continue
            matches.append(e)
        return matches

    def _handle_passkeys_register(self, action: str, inc_nonce: str, inner: dict, session: dict) -> dict:
        keys = inner.get("keys") or []
        with vault_lock:
            if keys and not any(self._verify_browser_key(k.get("id", ""), k.get("key", "")) for k in keys):
                return self._build_encrypted_response(action, inc_nonce, {"response": {"errorCode": "22"}}, session)

        pk_opts = inner.get("publicKey") or {}
        origin = inner.get("origin") or ""
        group_name = inner.get("groupName") or PASSKEYS_DEFAULT_GROUP
        rp_obj = pk_opts.get("rp") or {}
        rp_id = str(rp_obj.get("id") or extract_host(origin))
        rp_name = str(rp_obj.get("name") or rp_id)
        user_obj = pk_opts.get("user") or {}
        username = str(user_obj.get("name") or user_obj.get("displayName") or "user")
        user_id = str(user_obj.get("id") or b64url_encode(os.urandom(16)))
        challenge = str(pk_opts.get("challenge") or "")
        exclude_ids = [c.get("id") for c in (pk_opts.get("excludeCredentials") or []) if isinstance(c, dict) and c.get("id")]

        if not rp_id or not origin:
            return self._build_encrypted_response(action, inc_nonce, {"response": {"errorCode": "25"}}, session)

        with vault_lock:
            if exclude_ids and self._find_passkey_entries(rp_id, exclude_ids):
                return self._build_encrypted_response(action, inc_nonce, {"response": {"errorCode": "21"}}, session)

        req_id = secrets.token_hex(8)
        wait_ev = threading.Event()
        self.pending_passkeys[req_id] = {"event": wait_ev, "approved": False, "selectedUuid": None}
        emit_event({
            "event": "passkey_register_request",
            "requestId": req_id,
            "rpId": rp_id,
            "rpName": rp_name,
            "username": username,
            "origin": origin,
        })
        completed = wait_ev.wait(timeout=60.0)
        info = self.pending_passkeys.pop(req_id, None)
        if not completed:
            emit_event({"event": "passkey_expired", "requestId": req_id})
        if not info or not info.get("approved") or self.kp is None:
            return self._build_encrypted_response(action, inc_nonce, {"response": {"errorCode": "22"}}, session)

        # Pick WebAuthn algorithm (-7 ES256 preferred, else -8 EdDSA)
        requested_algs = [p.get("alg") for p in (pk_opts.get("pubKeyCredParams") or []) if isinstance(p, dict)]
        use_eddsa = (-8 in requested_algs and -7 not in requested_algs)

        if use_eddsa:
            priv_key = ed25519.Ed25519PrivateKey.generate()
            pub_raw = priv_key.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
            spki_der = priv_key.public_key().public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
            cose_key = cbor2.dumps({1: 1, 3: -8, -1: 6, -2: pub_raw})
            alg_num = -8
        else:
            priv_key = ec.generate_private_key(ec.SECP256R1())
            nums = priv_key.public_key().public_numbers()
            x_bytes = nums.x.to_bytes(32, "big")
            y_bytes = nums.y.to_bytes(32, "big")
            spki_der = priv_key.public_key().public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
            cose_key = cbor2.dumps({1: 2, 3: -7, -1: 1, -2: x_bytes, -3: y_bytes})
            alg_num = -7

        pem_str = priv_key.private_bytes(
            serialization.Encoding.PEM,
            serialization.PrivateFormat.PKCS8,
            serialization.NoEncryption(),
        ).decode("ascii")

        cred_id_raw = os.urandom(32)
        cred_id_b64 = b64url_encode(cred_id_raw)
        client_data_bytes = json.dumps(
            {"type": "webauthn.create", "challenge": challenge, "origin": origin, "crossOrigin": False},
            separators=(",", ":"),
        ).encode("utf-8")

        rp_hash = hashlib.sha256(rp_id.encode("utf-8")).digest()
        flags_register = bytes([0x5D])  # UP(1) | UV(4) | BE(8) | BS(16) | AT(64)
        counter = b"\x00\x00\x00\x00"
        aaguid = bytes.fromhex(PASSKEY_AAGUID_HEX)
        cred_len = struct.pack(">H", len(cred_id_raw))
        auth_data = rp_hash + flags_register + counter + aaguid + cred_len + cred_id_raw + cose_key
        attestation_obj = cbor2.dumps({"fmt": "none", "attStmt": {}, "authData": auth_data})

        with vault_lock:
            grp = self.kp.find_groups(name=group_name, first=True) or self.kp.add_group(self.kp.root_group, group_name)
            entry = self.kp.add_entry(grp, f"{rp_name} ({username})", username, "", url=origin)
            entry.set_custom_property("KPEX_PASSKEY_USERNAME", username, protect=False)
            entry.set_custom_property("KPEX_PASSKEY_CREDENTIAL_ID", cred_id_b64, protect=False)
            entry.set_custom_property("KPEX_PASSKEY_PRIVATE_KEY_PEM", pem_str, protect=True)
            entry.set_custom_property("KPEX_PASSKEY_RELYING_PARTY", rp_id, protect=False)
            entry.set_custom_property("KPEX_PASSKEY_USER_HANDLE", user_id, protect=False)
            entry.set_custom_property("KPEX_PASSKEY_FLAG_BE", "1", protect=False)
            entry.set_custom_property("KPEX_PASSKEY_FLAG_BS", "1", protect=False)
            self.kp.save()
        emit_event({"event": "vault_updated"})

        cred_resp = {
            "authenticatorAttachment": "platform",
            "id": cred_id_b64,
            "rawId": cred_id_b64,
            "type": "public-key",
            "response": {
                "attestationObject": b64url_encode(attestation_obj),
                "authenticatorData": b64url_encode(auth_data),
                "clientDataJSON": b64url_encode(client_data_bytes),
                "clientExtensionResults": pk_opts.get("clientExtensionResults") or {},
                "publicKey": b64url_encode(spki_der),
                "publicKeyAlgorithm": alg_num,
                "transports": ["internal"],
            },
        }
        return self._build_encrypted_response(action, inc_nonce, {"response": cred_resp}, session)

    def _handle_passkeys_get(self, action: str, inc_nonce: str, inner: dict, session: dict) -> dict:
        keys = inner.get("keys") or []
        with vault_lock:
            if keys and not any(self._verify_browser_key(k.get("id", ""), k.get("key", "")) for k in keys):
                return self._build_encrypted_response(action, inc_nonce, {"response": {"errorCode": "22"}}, session)

        pk_opts = inner.get("publicKey") or {}
        origin = inner.get("origin") or ""
        rp_id = str(pk_opts.get("rpId") or extract_host(origin))
        challenge = str(pk_opts.get("challenge") or "")
        allow_ids = [c.get("id") for c in (pk_opts.get("allowCredentials") or []) if isinstance(c, dict) and c.get("id")]

        if not rp_id or not origin:
            return self._build_encrypted_response(action, inc_nonce, {"response": {"errorCode": "25"}}, session)

        with vault_lock:
            candidates = self._find_passkey_entries(rp_id, allow_ids or None)
            cand_payload = [
                {
                    "uuid": e.uuid.hex,
                    "username": (e.custom_properties or {}).get("KPEX_PASSKEY_USERNAME") or e.username or "",
                    "title": e.title or rp_id,
                    "credentialId": (e.custom_properties or {}).get("KPEX_PASSKEY_CREDENTIAL_ID") or "",
                }
                for e in candidates
            ]

        if not cand_payload:
            return self._build_encrypted_response(action, inc_nonce, {"response": {"errorCode": "22"}}, session)

        req_id = secrets.token_hex(8)
        wait_ev = threading.Event()
        self.pending_passkeys[req_id] = {"event": wait_ev, "approved": False, "selectedUuid": cand_payload[0]["uuid"]}
        emit_event({
            "event": "passkey_get_request",
            "requestId": req_id,
            "rpId": rp_id,
            "rpName": rp_id,
            "username": cand_payload[0]["username"],
            "origin": origin,
            "candidates": cand_payload,
        })
        completed = wait_ev.wait(timeout=60.0)
        info = self.pending_passkeys.pop(req_id, None)
        if not completed:
            emit_event({"event": "passkey_expired", "requestId": req_id})
        if not info or not info.get("approved") or self.kp is None:
            return self._build_encrypted_response(action, inc_nonce, {"response": {"errorCode": "22"}}, session)

        chosen_uuid = info.get("selectedUuid") or cand_payload[0]["uuid"]
        with vault_lock:
            entry = self._find_entry_hex(chosen_uuid)
            if not entry:
                return self._build_encrypted_response(action, inc_nonce, {"response": {"errorCode": "22"}}, session)
            props = entry.custom_properties or {}
            cred_id_b64 = props.get("KPEX_PASSKEY_CREDENTIAL_ID") or ""
            pem_str = props.get("KPEX_PASSKEY_PRIVATE_KEY_PEM") or ""
            user_handle = props.get("KPEX_PASSKEY_USER_HANDLE") or ""

        priv_key = serialization.load_pem_private_key(pem_str.encode("ascii"), password=None)
        client_data_bytes = json.dumps(
            {"type": "webauthn.get", "challenge": challenge, "origin": origin, "crossOrigin": False},
            separators=(",", ":"),
        ).encode("utf-8")

        rp_hash = hashlib.sha256(rp_id.encode("utf-8")).digest()
        flags_get = bytes([0x1D])  # UP(1) | UV(4) | BE(8) | BS(16)
        auth_data = rp_hash + flags_get + b"\x00\x00\x00\x00"
        signed_data = auth_data + hashlib.sha256(client_data_bytes).digest()

        if isinstance(priv_key, ec.EllipticCurvePrivateKey):
            sig = priv_key.sign(signed_data, ec.ECDSA(hashes.SHA256()))
        elif isinstance(priv_key, ed25519.Ed25519PrivateKey):
            sig = priv_key.sign(signed_data)
        elif isinstance(priv_key, rsa.RSAPrivateKey):
            sig = priv_key.sign(signed_data, padding.PKCS1v15(), hashes.SHA256())
        else:
            return self._build_encrypted_response(action, inc_nonce, {"response": {"errorCode": "31"}}, session)

        cred_resp = {
            "authenticatorAttachment": "platform",
            "id": cred_id_b64,
            "type": "public-key",
            "response": {
                "authenticatorData": b64url_encode(auth_data),
                "clientDataJSON": b64url_encode(client_data_bytes),
                "clientExtensionResults": pk_opts.get("clientExtensionResults") or {},
                "signature": b64url_encode(sig),
                "userHandle": user_handle,
            },
        }
        return self._build_encrypted_response(action, inc_nonce, {"response": cred_resp}, session)

    def _build_encrypted_response(self, action: str, inc_nonce_b64: str, params: dict, session: dict) -> dict:
        inner = {
            "version": KEEPASSXC_VERSION,
            "success": "true",
            "nonce": inc_nonce_b64,
        }
        inner.update(params)
        plain_bytes = json.dumps(inner, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
        nonce_raw = base64.b64decode(inc_nonce_b64)
        ct = nacl.bindings.crypto_box_easy(plain_bytes, nonce_raw, session["client_pk"], session["host_sk"])
        return {
            "action": action,
            "message": base64.b64encode(ct).decode("ascii"),
            "nonce": inc_nonce_b64,
        }


state = KeePassState()


def handle_ipc_command(cmd: str, args: dict) -> dict:
    with vault_lock:
        if cmd == "ping":
            return {"unlocked": state.kp is not None}

        if cmd == "set_browser_enabled":
            state.browser_enabled = bool(args.get("enabled", True))
            return {"enabled": state.browser_enabled}

        if cmd == "unlock":
            path = args["path"]
            pw = args.get("password") or ""
            kf = args.get("keyfile") or None
            if kf == "":
                kf = None
            kp = PyKeePass(path, password=pw if pw else None, keyfile=kf)
            state.kp = kp
            state.db_path = path
            snap = state.serialize_snapshot()
            for ev in list(state.unlock_waiters):
                ev.set()
            state.broadcast_browser_event({"action": "database-unlocked"})
            return snap

        if cmd == "create_database":
            path = args["path"]
            pw = args.get("password") or ""
            kf = args.get("keyfile") or None
            if kf == "":
                kf = None
            os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
            kp = create_database(path, password=pw if pw else None, keyfile=kf)
            kp.database_name = args.get("name") or os.path.splitext(os.path.basename(path))[0]
            kp.database_description = args.get("description") or ""
            for folder in ["Internet", "Email", "Banque", "Travail", "Clés SSH", DEFAULT_BROWSER_GROUP]:
                kp.add_group(kp.root_group, folder)
            kp.save()
            state.kp = kp
            state.db_path = path
            snap = state.serialize_snapshot()
            for ev in list(state.unlock_waiters):
                ev.set()
            state.broadcast_browser_event({"action": "database-unlocked"})
            return snap

        if cmd == "create_keyfile":
            path = args["path"]
            raw = secrets.token_bytes(32)
            digest_hex = hashlib.sha256(raw).hexdigest()[:8].upper()
            hex_str = raw.hex().upper()
            xml = (
                '<?xml version="1.0" encoding="utf-8"?>\n'
                '<KeyFile>\n'
                '  <Meta><Version>2.0</Version></Meta>\n'
                '  <Key>\n'
                f'    <Data Hash="{digest_hex}">{hex_str}</Data>\n'
                '  </Key>\n'
                '</KeyFile>\n'
            )
            with open(path, "w", encoding="utf-8") as f:
                f.write(xml)
            os.chmod(path, 0o600)
            return {"path": path}

        if cmd == "lock":
            state.kp = None
            state.db_path = ""
            gc.collect()
            state.broadcast_browser_event({"action": "database-locked"})
            return {"locked": True}

        if cmd == "generate_password":
            cfg = args.get("config")
            pw = state.generate_password(cfg)
            return {"password": pw}

        if cmd == "set_generator_config":
            state.gen_config = args.get("config") or state.gen_config
            return {"saved": True}

        if cmd == "respond_associate":
            req_id = args["requestId"]
            info = state.pending_associations.get(req_id)
            if info:
                info["approved"] = bool(args.get("approved", False))
                if args.get("assignedId"):
                    info["assignedId"] = str(args["assignedId"])
                info["event"].set()
            return {"ok": True}

        if cmd == "respond_passkey":
            req_id = args["requestId"]
            info = state.pending_passkeys.get(req_id)
            if info:
                info["approved"] = bool(args.get("approved", False))
                if args.get("selectedUuid"):
                    info["selectedUuid"] = str(args["selectedUuid"])
                info["event"].set()
            return {"ok": True}

        if cmd == "cancel_unlock":
            state.last_unlock_prompt_ts = 0.0
            for ev in list(state.unlock_waiters):
                ev.set()
            state.unlock_waiters.clear()
            return {"ok": True}

        if state.kp is None:
            raise RuntimeError("Coffre verrouillé")

        kp = state.kp

        if cmd == "snapshot":
            return state.serialize_snapshot()

        if cmd == "backup":
            dest = args["destPath"]
            orig = kp.filename
            kp.filename = dest
            kp.save()
            kp.filename = orig
            return {"saved": dest}

        if cmd == "change_credentials":
            if "newPassword" in args:
                new_pw = args["newPassword"]
                kp.password = new_pw if new_pw else None
            if "newKeyfile" in args:
                new_kf = args["newKeyfile"]
                kp.keyfile = new_kf if new_kf else None
            if "name" in args:
                kp.database_name = args["name"]
            if "description" in args:
                kp.database_description = args["description"]
            if "defaultUsername" in args:
                kp.default_username = args["defaultUsername"]
            kp.save()
            return state.serialize_snapshot()

        if cmd == "add_group":
            parent = state._find_group_hex(args.get("parentUuid") or "") or kp.root_group
            kp.add_group(parent, args["name"])
            kp.save()
            return state.serialize_snapshot()

        if cmd == "rename_group":
            grp = state._find_group_hex(args["uuid"])
            if not grp:
                raise RuntimeError("Groupe introuvable")
            grp.name = args["name"]
            kp.save()
            return state.serialize_snapshot()

        if cmd == "delete_group":
            grp = state._find_group_hex(args["uuid"])
            if not grp or grp.is_root_group:
                raise RuntimeError("Impossible de supprimer la racine")
            if args.get("permanent"):
                kp.delete_group(grp)
            else:
                kp.trash_group(grp)
            kp.save()
            return state.serialize_snapshot()

        if cmd == "empty_recycle_bin":
            rb = kp.recyclebin_group
            if rb:
                kp.empty_group(rb)
                kp.save()
            return state.serialize_snapshot()

        if cmd == "save_entry":
            entry_uuid = args.get("uuid")
            grp = state._find_group_hex(args.get("groupUuid") or "") or kp.root_group
            title = args.get("title") or ""
            username = args.get("username") or ""
            password = args.get("password") or ""
            url = args.get("url") or ""
            notes = args.get("notes") or ""
            tags = [t.strip() for t in (args.get("tags") or []) if t.strip()]
            otp_uri = (args.get("otpUri") or "").strip()
            expires = bool(args.get("expires", False))
            expiry_str = args.get("expiryTime")
            autotype_enabled = bool(args.get("autotypeEnabled", True))
            autotype_seq = args.get("autotypeSequence") or ""
            custom_props = args.get("customProperties") or []

            if entry_uuid:
                e = state._find_entry_hex(entry_uuid)
                if not e:
                    raise RuntimeError("Entrée introuvable")
                e.save_history()
                e.title = title
                e.username = username
                e.password = password
                e.url = url
                e.notes = notes
                e.tags = tags
                if e.group and grp and e.group.uuid != grp.uuid:
                    kp.move_entry(e, grp)
            else:
                e = kp.add_entry(grp, title, username, password, url=url, notes=notes, tags=tags or None)

            if otp_uri:
                if "otpauth://" not in otp_uri:
                    secret_clean = "".join(otp_uri.split()).upper()
                    label = urllib.parse.quote(title or username or "Mark")
                    otp_uri = f"otpauth://totp/{label}?secret={secret_clean}"
                e.otp = otp_uri
            elif e.otp:
                for el in list(e._element.xpath('String[Key="otp"]')):
                    e._element.remove(el)

            e.expires = expires
            if expires and expiry_str:
                try:
                    dt = datetime.datetime.fromisoformat(expiry_str.replace("Z", "+00:00"))
                    e.expiry_time = dt
                except Exception:
                    pass

            try:
                e.autotype_enabled = autotype_enabled
                e.autotype_sequence = autotype_seq if autotype_seq else None
            except Exception:
                pass

            # Replace user custom properties while preserving KPXC_* and KPEX_PASSKEY_* internals
            existing_user_keys = [
                k for k in (e.custom_properties or {}).keys()
                if not k.startswith("KPXC_") and not k.startswith("KPEX_PASSKEY_")
            ]
            for old_k in existing_user_keys:
                e.delete_custom_property(old_k)
            for item in custom_props:
                k = (item.get("key") or "").strip()
                v = item.get("value") or ""
                prot = bool(item.get("isProtected", False))
                if k and k not in ("Title", "UserName", "Password", "URL", "Notes", "otp") and not k.startswith("KPEX_PASSKEY_"):
                    e.set_custom_property(k, str(v), protect=prot)

            e.touch(modify=True)
            kp.save()
            return state.serialize_snapshot()

        if cmd == "duplicate_entry":
            e = state._find_entry_hex(args["uuid"])
            if not e:
                raise RuntimeError("Entrée introuvable")
            copy = kp.add_entry(
                e.group or kp.root_group,
                (e.title or "") + " (copie)",
                e.username or "",
                e.password or "",
                url=e.url or "",
                notes=e.notes or "",
                tags=list(e.tags or []) or None,
            )
            if e.otp:
                copy.otp = e.otp
            for k, v in (e.custom_properties or {}).items():
                if not k.startswith("KPXC_"):
                    copy.set_custom_property(k, str(v or ""), protect=bool(e.is_custom_property_protected(k)))
            kp.save()
            return state.serialize_snapshot()

        if cmd == "delete_entry":
            e = state._find_entry_hex(args["uuid"])
            if not e:
                raise RuntimeError("Entrée introuvable")
            if args.get("permanent"):
                kp.delete_entry(e)
            else:
                kp.trash_entry(e)
            kp.save()
            return state.serialize_snapshot()

        if cmd == "restore_entry":
            e = state._find_entry_hex(args["uuid"])
            if not e:
                raise RuntimeError("Entrée introuvable")
            target = state._find_group_hex(args.get("groupUuid") or "") or kp.root_group
            kp.move_entry(e, target)
            kp.save()
            return state.serialize_snapshot()

        if cmd == "restore_history":
            e = state._find_entry_hex(args["uuid"])
            idx = int(args["index"])
            if not e or idx < 0 or idx >= len(e.history):
                raise RuntimeError("Historique introuvable")
            h = e.history[idx]
            e.save_history()
            e.title = h.title or e.title
            e.username = h.username or ""
            e.password = h.password or ""
            e.url = h.url or ""
            e.notes = h.notes or ""
            e.touch(modify=True)
            kp.save()
            return state.serialize_snapshot()

        if cmd == "add_attachment":
            e = state._find_entry_hex(args["uuid"])
            fpath = args["filePath"]
            if not e:
                raise RuntimeError("Entrée introuvable")
            with open(fpath, "rb") as f:
                data = f.read()
            bid = kp.add_binary(data)
            e.add_attachment(bid, os.path.basename(fpath))
            kp.save()
            return state.serialize_snapshot()

        if cmd == "get_attachment_base64":
            e = state._find_entry_hex(args["uuid"])
            att_id = int(args["attachmentId"])
            if not e:
                raise RuntimeError("Entrée introuvable")
            att = next((a for a in e.attachments if int(a.id) == att_id), None)
            if not att or att.data is None:
                raise RuntimeError("Pièce jointe introuvable")
            return {
                "filename": att.filename or f"attachment_{att_id}",
                "base64": base64.b64encode(att.data).decode("ascii"),
            }

        if cmd == "delete_attachment":
            e = state._find_entry_hex(args["uuid"])
            att_id = int(args["attachmentId"])
            if not e:
                raise RuntimeError("Entrée introuvable")
            att = next((a for a in e.attachments if int(a.id) == att_id), None)
            if att:
                e.delete_attachment(att)
                kp.save()
            return state.serialize_snapshot()

        if cmd == "fetch_favicon":
            e = state._find_entry_hex(args["uuid"])
            host = extract_host(args.get("url") or (e.url if e else ""))
            if not e or not host:
                raise RuntimeError("URL invalide pour le favicon")
            fav_url = f"https://icons.duckduckgo.com/ip3/{host}.ico"
            req = urllib.request.Request(fav_url, headers={"User-Agent": "MarkKeePass/1.0"})
            with urllib.request.urlopen(req, timeout=5) as resp:
                raw = resp.read()
            if not raw or len(raw) > 256_000:
                raise RuntimeError("Favicon introuvable")

            meta = kp.tree.find(".//Meta")
            ci = meta.find("CustomIcons")
            if ci is None:
                ci = ET.SubElement(meta, "CustomIcons")
            new_u = uuid_mod.uuid4()
            u_b64 = base64.b64encode(new_u.bytes).decode("ascii")
            icon_el = ET.SubElement(ci, "Icon")
            ET.SubElement(icon_el, "UUID").text = u_b64
            ET.SubElement(icon_el, "Data").text = base64.b64encode(raw).decode("ascii")

            ciu = e._element.find("CustomIconUUID")
            if ciu is None:
                ciu = ET.SubElement(e._element, "CustomIconUUID")
            ciu.text = u_b64
            kp.save()
            return state.serialize_snapshot()

        if cmd == "remove_browser_key":
            state._remove_browser_key(args["id"])
            return state.serialize_snapshot()

        if cmd == "export_csv":
            dest = args["destPath"]
            with open(dest, "w", newline="", encoding="utf-8") as f:
                w = csv.writer(f)
                w.writerow(["Group", "Title", "Username", "Password", "URL", "Notes", "TOTP"])
                for e in kp.entries:
                    if e.title in (SETTINGS_ENTRY_TITLE, "keepassxc-browser Settings") or state._is_entry_trashed(e):
                        continue
                    grp_path = "/".join(str(p) for p in e.group.path if p) if e.group else ""
                    w.writerow([grp_path, e.title or "", e.username or "", e.password or "", e.url or "", e.notes or "", e.otp or ""])
            return {"exported": dest}

        if cmd == "export_xml":
            dest = args["destPath"]
            kp.dump_xml(dest)
            return {"exported": dest}

        if cmd == "import_csv":
            src = args["srcPath"]
            imported = 0
            with open(src, "r", encoding="utf-8-sig") as f:
                reader = csv.DictReader(f)
                for row in reader:
                    norm = { (k or "").strip().lower(): (v or "") for k, v in row.items() }
                    grp_name = norm.get("group") or norm.get("folder") or "Import"
                    title = norm.get("title") or norm.get("name") or norm.get("url") or "Importé"
                    user = norm.get("username") or norm.get("login") or norm.get("login_username") or norm.get("user") or ""
                    pw = norm.get("password") or norm.get("login_password") or ""
                    url = norm.get("url") or norm.get("login_uri") or ""
                    notes = norm.get("notes") or norm.get("extra") or ""
                    totp = norm.get("totp") or norm.get("login_totp") or ""
                    grp = kp.find_groups(name=grp_name.split("/")[-1], first=True) or kp.add_group(kp.root_group, grp_name.split("/")[-1])
                    entry = kp.add_entry(grp, title, user, pw, url=url, notes=notes)
                    if totp:
                        entry.otp = totp
                    imported += 1
            kp.save()
            snap = state.serialize_snapshot()
            snap["importedCount"] = imported
            return snap

        raise RuntimeError(f"Commande inconnue: {cmd}")


def serve_browser_client(sock: socket.socket):
    state.active_sockets.append(sock)
    buf = ""
    decoder = json.JSONDecoder()
    try:
        while True:
            chunk = sock.recv(65536)
            if not chunk:
                break
            buf += chunk.decode("utf-8", errors="replace")
            while buf:
                stripped = buf.lstrip()
                if not stripped:
                    buf = ""
                    break
                try:
                    obj, end_idx = decoder.raw_decode(stripped)
                    buf = stripped[end_idx:]
                except json.JSONDecodeError:
                    break
                if isinstance(obj, dict):
                    resp = state.handle_browser_message(sock, obj)
                    if resp is not None:
                        sock.sendall(json.dumps(resp, separators=(",", ":"), ensure_ascii=False).encode("utf-8"))
    except Exception:
        pass
    finally:
        try:
            state.active_sockets.remove(sock)
        except ValueError:
            pass
        try:
            sock.close()
        except Exception:
            pass


def start_browser_socket_server(socket_path: str):
    try:
        if os.path.exists(socket_path):
            os.unlink(socket_path)
    except Exception:
        pass
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(socket_path)
    os.chmod(socket_path, 0o600)
    srv.listen(16)

    def accept_loop():
        while True:
            try:
                client, _ = srv.accept()
                t = threading.Thread(target=serve_browser_client, args=(client,), daemon=True)
                t.start()
            except Exception:
                time.sleep(0.2)

    threading.Thread(target=accept_loop, daemon=True).start()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--socket-path", required=True)
    args = parser.parse_args()

    start_browser_socket_server(args.socket_path)

    for raw in sys.stdin:
        raw = raw.strip()
        if not raw:
            continue
        req_id = None
        try:
            req = json.loads(raw)
            req_id = req.get("id")
            res = handle_ipc_command(req["cmd"], req.get("args") or {})
            payload = {"id": req_id, "ok": True}
            payload.update(res)
            emit_json(payload)
        except Exception as exc:
            emit_json({"id": req_id, "ok": False, "error": str(exc)})


if __name__ == "__main__":
    main()
"""#
}
