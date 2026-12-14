import Foundation
import SwiftUI

@MainActor
final class ArgosTranslateService: ObservableObject {
    static let shared = ArgosTranslateService()

    static let supportedLanguageCodes = ["fr", "en", "es", "de", "it", "pt", "ar"]

    @Published private(set) var isRuntimeInstalled: Bool = false
    @Published private(set) var isInstalling: Bool = false
    @Published private(set) var installProgress: Double = 0
    @Published private(set) var statusText: String = ""
    @Published private(set) var installedPairs: [String] = []
    @Published private(set) var lastError: String? = nil

    private let daemon = ArgosDaemonClient()

    private init() {
        refreshStatus()
    }

    // MARK: - Paths

    nonisolated static var supportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nook", isDirectory: true)
    }

    nonisolated static var venvDir: URL {
        supportDir.appendingPathComponent("argos-venv", isDirectory: true)
    }

    nonisolated static var venvPythonURL: URL {
        venvDir.appendingPathComponent("bin/python")
    }

    nonisolated static var bridgeScriptURL: URL {
        supportDir.appendingPathComponent("argos_bridge.py")
    }

    nonisolated static var packagesDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/share/argos-translate/packages", isDirectory: true)
    }

    nonisolated static func findCompatibleBrewPython() -> String? {
        let candidates = [
            "/opt/homebrew/opt/python@3.12/bin/python3.12",
            "/opt/homebrew/bin/python3.12",
            "/opt/homebrew/opt/python@3.13/bin/python3.13",
            "/opt/homebrew/bin/python3.13",
            "/opt/homebrew/opt/python@3.11/bin/python3.11",
            "/opt/homebrew/bin/python3.11",
            "/opt/homebrew/opt/python@3.14/bin/python3.14",
            "/opt/homebrew/bin/python3.14",
            "/usr/local/bin/python3.12",
            "/usr/local/bin/python3.13",
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    nonisolated static func ensureBridgeScript() throws -> URL {
        try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        let existing = (try? String(contentsOf: bridgeScriptURL, encoding: .utf8)) ?? ""
        if existing != Self.bridgeScriptSource {
            try Self.bridgeScriptSource.write(to: bridgeScriptURL, atomically: true, encoding: .utf8)
        }
        return bridgeScriptURL
    }

    nonisolated static func nonInteractiveEnv() -> [String: String] {
        var env = ShellTools.defaultEnv()
        env.removeValue(forKey: "HOMEBREW_ASK")
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["PYTHONUNBUFFERED"] = "1"
        return env
    }

    // MARK: - Status & Discovery

    func refreshStatus() {
        Task.detached(priority: .utility) {
            let pythonExists = FileManager.default.isExecutableFile(atPath: Self.venvPythonURL.path)
            guard pythonExists else {
                await MainActor.run {
                    self.isRuntimeInstalled = false
                    self.installedPairs = []
                    if !self.isInstalling {
                        self.statusText = tr("Non installé")
                    }
                }
                return
            }

            let pairs = Self.readInstalledPairsFromDisk()
            let runtimeOK = Self.verifyImportArgos(pythonPath: Self.venvPythonURL.path)
            await MainActor.run {
                self.isRuntimeInstalled = runtimeOK
                self.installedPairs = pairs
                if !self.isInstalling {
                    self.statusText = runtimeOK
                        ? (pairs.isEmpty ? tr("Traduction prête (0 pack)") : tr("Traduction hors-ligne prête (%1$@ packs)", pairs.count))
                        : tr("Préparation requise")
                }
            }
        }
    }

    /// Reads installed Argos language pairs directly from package metadata JSON (instant, zero Python startup).
    nonisolated private static func readInstalledPairsFromDisk() -> [String] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: packagesDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var pairs: Set<String> = []
        for dir in entries {
            let metaURL = dir.appendingPathComponent("metadata.json")
            guard let data = try? Data(contentsOf: metaURL),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let fromCode = json["from_code"] as? String,
                  let toCode = json["to_code"] as? String else {
                continue
            }
            pairs.insert("\(fromCode)->\(toCode)")
        }
        return pairs.sorted()
    }

    nonisolated private static func verifyImportArgos(pythonPath: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: pythonPath)
        p.arguments = ["-c", "import argostranslate"]
        p.environment = nonInteractiveEnv()
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus == 0
        } catch {
            return false
        }
    }

    // MARK: - Installation (Runtime + Language Packs)

    func installRuntimeAndCorePacks(includeAllLanguages: Bool = false) {
        guard !isInstalling else { return }
        isInstalling = true
        lastError = nil
        installProgress = 0.08
        statusText = tr("Préparation de Python 3.12…")

        Task {
            let result = await Task.detached(priority: .utility) { () -> Result<[String], Error> in
                let env = Self.nonInteractiveEnv()
                do {
                    try FileManager.default.createDirectory(at: Self.supportDir, withIntermediateDirectories: true)
                    let scriptURL = try Self.ensureBridgeScript()

                    // 1. Ensure Python 3.12..3.14 for binary macOS arm64 wheels (ctranslate2/sentencepiece)
                    var pyBin = Self.findCompatibleBrewPython()
                    if pyBin == nil {
                        guard let brew = ShellTools.findExecutable(["brew"])?.path else {
                            throw NSError(domain: "MarkArgos", code: -1, userInfo: [NSLocalizedDescriptionKey: tr("Homebrew requis pour installer Python 3.12.")])
                        }
                        await MainActor.run {
                            self.installProgress = 0.2
                            self.statusText = tr("Téléchargement de Python 3.12…")
                        }
                        let (brewCode, brewErr) = Self.runCommand(brew, ["install", "python@3.12"], env: env)
                        pyBin = Self.findCompatibleBrewPython()
                        if pyBin == nil {
                            throw NSError(domain: "MarkArgos", code: Int(brewCode), userInfo: [NSLocalizedDescriptionKey: tr("Échec installation Python 3.12: %1$@", brewErr)])
                        }
                    }

                    // 2. Create virtualenv if missing
                    if !FileManager.default.isExecutableFile(atPath: Self.venvPythonURL.path), let pyBin {
                        await MainActor.run {
                            self.installProgress = 0.35
                            self.statusText = tr("Création de l’environnement de traduction…")
                        }
                        let (venvCode, venvErr) = Self.runCommand(pyBin, ["-m", "venv", Self.venvDir.path], env: env)
                        guard venvCode == 0 else {
                            throw NSError(domain: "MarkArgos", code: Int(venvCode), userInfo: [NSLocalizedDescriptionKey: "Venv error: \(venvErr)"])
                        }
                    }

                    let venvPy = Self.venvPythonURL.path

                    // 3. Install argostranslate if needed
                    if !Self.verifyImportArgos(pythonPath: venvPy) {
                        await MainActor.run {
                            self.installProgress = 0.55
                            self.statusText = tr("Téléchargement du moteur de traduction…")
                        }
                        let (pipCode, pipErr) = Self.runCommand(venvPy, ["-m", "pip", "install", "--upgrade", "pip", "argostranslate"], env: env)
                        guard pipCode == 0 else {
                            throw NSError(domain: "MarkArgos", code: Int(pipCode), userInfo: [NSLocalizedDescriptionKey: tr("pip install argostranslate échoué: %1$@", pipErr)])
                        }
                    }

                    // 4. Download core EN<->FR packs (or all 7 UI languages via EN hub)
                    await MainActor.run {
                        self.installProgress = 0.78
                        self.statusText = includeAllLanguages
                            ? tr("Téléchargement de tous les packs de langues…")
                            : tr("Téléchargement des packs FR ↔ EN…")
                    }
                    let pairArg = includeAllLanguages
                        ? "en:fr,fr:en,en:es,es:en,en:de,de:en,en:it,it:en,en:pt,pt:en,en:ar,ar:en"
                        : "en:fr,fr:en"

                    let (packCode, packOut) = Self.runCommand(venvPy, [scriptURL.path, "--install-pairs", pairArg], env: env)
                    guard packCode == 0 else {
                        throw NSError(domain: "MarkArgos", code: Int(packCode), userInfo: [NSLocalizedDescriptionKey: tr("Téléchargement des modèles échoué: %1$@", packOut)])
                    }

                    return .success(Self.readInstalledPairsFromDisk())
                } catch {
                    return .failure(error)
                }
            }.value

            await MainActor.run {
                self.isInstalling = false
                switch result {
                case .success(let pairs):
                    self.isRuntimeInstalled = true
                    self.installedPairs = pairs
                    self.installProgress = 1.0
                    self.lastError = nil
                    self.statusText = tr("Traduction hors-ligne prête (%1$@ packs)", pairs.count)
                    self.daemon.shutdown()
                case .failure(let err):
                    self.lastError = err.localizedDescription
                    self.statusText = tr("Erreur préparation traduction")
                    self.refreshStatus()
                }
            }
        }
    }

    // MARK: - Translation Execution

    func translate(text: String, from sourceCode: String, to targetCode: String) async -> Result<String, Error> {
        if sourceCode == targetCode {
            return .success(text)
        }

        let pyURL = Self.venvPythonURL
        guard FileManager.default.isExecutableFile(atPath: pyURL.path) else {
            return .failure(NSError(domain: "MarkTranslate", code: -10, userInfo: [NSLocalizedDescriptionKey: tr("Moteur hors-ligne en cours de préparation.")]))
        }

        let daemon = self.daemon
        let res = await Task.detached(priority: .userInitiated) { () -> Result<(translated: String, pairs: [String]), Error> in
            daemon.translate(
                pythonPath: pyURL.path,
                text: text,
                from: sourceCode,
                to: targetCode,
                autoInstallMissing: true
            ) { msg in
                Task { @MainActor [weak self] in
                    self?.statusText = msg
                }
            }
        }.value

        switch res {
        case .success(let payload):
            if !payload.pairs.isEmpty {
                installedPairs = payload.pairs
            } else {
                installedPairs = Self.readInstalledPairsFromDisk()
            }
            isRuntimeInstalled = true
            lastError = nil
            statusText = "Traduction locale (\(installedPairs.count) packs)"
            return .success(payload.translated)
        case .failure(let err):
            lastError = err.localizedDescription
            return .failure(err)
        }
    }

    func terminateDaemon() {
        daemon.shutdown()
    }

    // MARK: - Helpers

    nonisolated private static func runCommand(_ exe: String, _ args: [String], env: [String: String]) -> (Int32, String) {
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
            let txt = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (p.terminationStatus, String(txt.suffix(600)))
        } catch {
            return (-1, error.localizedDescription)
        }
    }

    // MARK: - Embedded Python Bridge (argos_bridge.py)

    nonisolated private static let bridgeScriptSource = #"""
import argparse
import json
import sys

import argostranslate.package
import argostranslate.translate

PREFIX = "__ARGOS_JSON__:"


def emit(payload: dict):
    sys.stdout.write(PREFIX + json.dumps(payload, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def installed_pairs_list():
    pairs = set()
    for pkg in argostranslate.package.get_installed_packages():
        pairs.add(f"{pkg.from_code}->{pkg.to_code}")
    return sorted(pairs)


def has_translation_path(src: str, dst: str) -> bool:
    if src == dst:
        return True
    langs = {l.code: l for l in argostranslate.translate.get_installed_languages()}
    if src in langs and dst in langs:
        if langs[src].get_translation(langs[dst]) is not None:
            return True
    return False


def ensure_pairs(pairs, report_progress=False):
    needed = [(s, d) for (s, d) in pairs if s != d and not has_translation_path(s, d)]
    if not needed:
        return
    if report_progress:
        emit({"event": "progress", "message": "Mise à jour de l'index Argos…"})
    argostranslate.package.update_package_index()
    avail = argostranslate.package.get_available_packages()
    installed_now = set()

    def install_one(a: str, b: str):
        key = f"{a}->{b}"
        if key in installed_now or has_translation_path(a, b):
            return True
        pkg = next((p for p in avail if p.from_code == a and p.to_code == b), None)
        if not pkg:
            return False
        if report_progress:
            emit({"event": "progress", "message": f"Téléchargement pack {a.upper()} → {b.upper()}…"})
        argostranslate.package.install_from_path(pkg.download())
        installed_now.add(key)
        return True

    for src, dst in needed:
        if has_translation_path(src, dst):
            continue
        if install_one(src, dst):
            continue
        # Pivot automatically via English if no direct pack exists
        if src != "en" and dst != "en":
            install_one(src, "en")
            install_one("en", dst)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--status", action="store_true")
    parser.add_argument("--install-pairs", type=str, default="")
    parser.add_argument("--daemon", action="store_true")
    args = parser.parse_args()

    if args.status:
        emit({"event": "status", "pairs": installed_pairs_list()})
        return

    if args.install_pairs:
        pairs = []
        for token in args.install_pairs.split(","):
            token = token.strip()
            if ":" in token:
                s, d = token.split(":", 1)
                pairs.append((s.strip(), d.strip()))
        ensure_pairs(pairs, report_progress=True)
        emit({"event": "done", "pairs": installed_pairs_list()})
        return

    if args.daemon:
        for raw in sys.stdin:
            raw = raw.strip()
            if not raw:
                continue
            req_id = None
            try:
                req = json.loads(raw)
                req_id = req.get("id")
                src = req["from"]
                dst = req["to"]
                text = req["text"]
                auto_install = bool(req.get("auto_install", True))

                if auto_install and not has_translation_path(src, dst):
                    ensure_pairs([(src, dst)], report_progress=True)

                if not has_translation_path(src, dst):
                    emit({
                        "id": req_id,
                        "ok": False,
                        "error": f"Aucun pack Argos installé pour {src.upper()} → {dst.upper()}",
                        "pairs": installed_pairs_list(),
                    })
                    continue

                out = argostranslate.translate.translate(text, src, dst)
                emit({
                    "id": req_id,
                    "ok": True,
                    "translated": out,
                    "pairs": installed_pairs_list(),
                })
            except Exception as exc:
                emit({
                    "id": req_id,
                    "ok": False,
                    "error": str(exc),
                    "pairs": installed_pairs_list(),
                })


if __name__ == "__main__":
    main()
"""#
}

// MARK: - Persistent Python Daemon Client (eliminates cold import latency after first run)

private final class ArgosDaemonClient: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var stdinHandle: FileHandle?
    private var stdoutHandle: FileHandle?
    private var buffer = Data()
    private var nextId: Int = 1

    func shutdown() {
        lock.lock()
        defer { lock.unlock() }
        teardownLocked()
    }

    func translate(
        pythonPath: String,
        text: String,
        from src: String,
        to dst: String,
        autoInstallMissing: Bool,
        onProgress: @Sendable (String) -> Void
    ) -> Result<(translated: String, pairs: [String]), Error> {
        lock.lock()
        defer { lock.unlock() }

        for attempt in 0..<2 {
            do {
                try ensureProcessLocked(pythonPath: pythonPath)
                guard let stdinHandle, let stdoutHandle else {
                    throw NSError(domain: "MarkArgos", code: -11, userInfo: [NSLocalizedDescriptionKey: "Argos daemon pipes unavailable"])
                }

                let reqId = nextId
                nextId += 1
                let payload: [String: Any] = [
                    "id": reqId,
                    "from": src,
                    "to": dst,
                    "text": text,
                    "auto_install": autoInstallMissing,
                ]
                var lineData = try JSONSerialization.data(withJSONObject: payload)
                lineData.append(0x0A)
                try stdinHandle.write(contentsOf: lineData)

                while true {
                    guard let line = readLineLocked(from: stdoutHandle) else {
                        throw NSError(domain: "MarkArgos", code: -12, userInfo: [NSLocalizedDescriptionKey: "Argos worker EOF"])
                    }
                    guard line.hasPrefix("__ARGOS_JSON__:") else { continue }
                    let jsonStr = String(line.dropFirst("__ARGOS_JSON__:".count))
                    guard let data = jsonStr.data(using: .utf8),
                          let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                        continue
                    }

                    if (dict["event"] as? String) == "progress", let msg = dict["message"] as? String {
                        onProgress(msg)
                        continue
                    }

                    if let respId = dict["id"] as? Int, respId != reqId {
                        continue
                    }

                    let pairs = (dict["pairs"] as? [String]) ?? []
                    if dict["ok"] as? Bool == true {
                        let translated = (dict["translated"] as? String) ?? ""
                        return .success((translated: translated, pairs: pairs))
                    } else {
                        let msg = (dict["error"] as? String) ?? tr("Erreur Argos Translate")
                        return .failure(NSError(domain: "MarkArgos", code: -13, userInfo: [NSLocalizedDescriptionKey: msg]))
                    }
                }
            } catch {
                teardownLocked()
                if attempt == 0 { continue }
                return .failure(error)
            }
        }
        return .failure(NSError(domain: "MarkArgos", code: -14, userInfo: [NSLocalizedDescriptionKey: "Erreur inattendue Argos"]))
    }

    private func ensureProcessLocked(pythonPath: String) throws {
        if let proc = process, proc.isRunning {
            return
        }
        teardownLocked()

        let scriptURL = try ArgosTranslateService.ensureBridgeScript()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonPath)
        proc.arguments = [scriptURL.path, "--daemon"]
        proc.environment = ArgosTranslateService.nonInteractiveEnv()

        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        try proc.run()
        self.process = proc
        self.stdinHandle = inPipe.fileHandleForWriting
        self.stdoutHandle = outPipe.fileHandleForReading
        self.buffer.removeAll()
    }

    private func readLineLocked(from handle: FileHandle) -> String? {
        while true {
            if let nlRange = buffer.firstRange(of: Data([0x0A])) {
                let lineData = buffer.subdata(in: buffer.startIndex..<nlRange.lowerBound)
                buffer.removeSubrange(buffer.startIndex..<nlRange.upperBound)
                return String(data: lineData, encoding: .utf8)
            }
            let chunk = handle.availableData
            if chunk.isEmpty {
                return nil
            }
            buffer.append(chunk)
        }
    }

    private func teardownLocked() {
        try? stdinHandle?.close()
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
        stdinHandle = nil
        stdoutHandle = nil
        buffer.removeAll()
    }
}
