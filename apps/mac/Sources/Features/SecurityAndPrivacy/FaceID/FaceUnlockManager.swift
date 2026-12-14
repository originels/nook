#if !APPSTORE
import AppKit
import ApplicationServices
import CryptoKit
import LocalAuthentication
import OpenDirectory
import Security

/// Camera face unlock for the clipboard and, when switched on, the Mac lock screen.
///
/// This is a convenience, not Face ID: the camera has no depth sensor, so a video of the owner can pass.
/// Guards: a blink is required, three matching frames, three failed scans disable it until a manual unlock,
/// and the password is typed only while macOS itself reports the screen as locked.
@MainActor
final class FaceUnlockManager: ObservableObject {
    static let shared = FaceUnlockManager()

    @Published private(set) var sampleCount = 0
    @Published private(set) var message = ""
    @Published private(set) var isBusy = false
    @Published private(set) var hasPassword = false
    @Published var unlockScreen = UserDefaults.standard.bool(forKey: "nook.faceid.unlockScreen") {
        didSet { UserDefaults.standard.set(unlockScreen, forKey: "nook.faceid.unlockScreen") }
    }
    @Published var threshold = UserDefaults.standard.object(forKey: "nook.faceid.threshold") as? Double ?? 0.55 {
        didSet { UserDefaults.standard.set(threshold, forKey: "nook.faceid.threshold") }
    }

    var isEnrolled: Bool { sampleCount > 0 }
    var isReady: Bool { FaceEngine.isModelInstalled && isEnrolled }

    private let camera = FaceCamera()
    private var samples: [[Float]] = []
    private var failures = 0
    private var scanID = 0
    private var observers: [NSObjectProtocol] = []

    private var storeURL: URL {
        FaceEngine.modelURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("face.dat")
    }

    private init() {
        load()
        hasPassword = Keychain.read("faceid.password") != nil
    }

    /// Called once at launch.
    func start() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1))
                    self?.unlockScreenIfPossible()
                }
            })
        }
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.failures = 0 }
            })
    }

    // MARK: Setup (each change asks for Touch ID or the Mac password)

    private func authenticate(_ reason: String, then action: @escaping @MainActor () -> Void) {
        LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            if ok { Task { @MainActor in action() } }
        }
    }

    func enroll() {
        guard FaceEngine.isModelInstalled, !isBusy else { return }
        authenticate(tr("enregistrer un visage")) { [self] in
            isBusy = true
            message = tr("Regarde la caméra et tourne très légèrement la tête…")
            var captured: [[Float]] = []
            var last = Date.distantPast
            run(timeout: 20) { face in
                guard Date().timeIntervalSince(last) > 0.6 else { return false }
                last = Date()
                captured.append(face.embedding)
                self.message = tr("Image %1$@ sur 5", captured.count)
                return captured.count == 5
            } done: { complete in
                if complete {
                    self.samples = captured
                    self.save()
                    self.message = tr("Visage enregistré.")
                } else {
                    self.message = tr("Enregistrement interrompu : aucun visage assez net.")
                }
            }
        }
    }

    func erase() {
        authenticate(tr("effacer le visage enregistré")) { [self] in
            samples = []
            sampleCount = 0
            unlockScreen = false
            try? FileManager.default.removeItem(at: storeURL)
            Keychain.delete("faceid.password")
            Keychain.delete("faceid.key")
            hasPassword = false
            message = tr("Visage et mot de passe effacés.")
        }
    }

    /// Stores the Mac password in the Keychain, after checking that it is the right one.
    func setPassword(_ password: String) {
        authenticate(tr("autoriser le déverrouillage de l’écran par le visage")) { [self] in
            do {
                let node = try ODNode(session: ODSession.default(), type: ODNodeType(kODNodeTypeLocalNodes))
                try node.record(withRecordType: kODRecordTypeUsers, name: NSUserName(), attributes: nil)
                    .verifyPassword(password)
            } catch {
                message = tr("Mot de passe du Mac incorrect.")
                return
            }
            hasPassword = Keychain.write("faceid.password", Data(password.utf8))
            if !AXIsProcessTrusted() {
                message = tr("Mot de passe enregistré. Autorise aussi Nook dans Accessibilité.")
            } else {
                message = tr("Mot de passe enregistré.")
            }
        }
    }

    // MARK: Recognition

    /// One scan: true when the enrolled face was seen three times and blinked.
    func verify(_ completion: @escaping @MainActor (Bool) -> Void) {
        guard isReady, !isBusy else { return completion(false) }
        isBusy = true
        message = tr("Regarde la caméra et cligne des yeux.")
        AppState.shared.faceIDScanState = .scanning

        var matches = 0, misses = 0
        var openMax: CGFloat = 0
        var closed = false, blinked = false
        var best: Float = 0
        run(timeout: 8) { [self] face in
            let score = samples.map { FaceEngine.similarity($0, face.embedding) }.max() ?? 0
            best = max(best, score)
            guard score >= Float(threshold) else {
                misses += 1
                if misses >= 3 { matches = 0; blinked = false; closed = false; openMax = 0 }
                return false
            }
            misses = 0
            matches += 1
            openMax = max(openMax, face.eyeOpening)
            if face.eyeOpening < openMax * 0.6 { closed = true }
            else if closed, face.eyeOpening > openMax * 0.8 { blinked = true }
            return matches >= 3 && blinked
        } done: { [self] ok in
            let score = String(format: "%.2f", best)
            message = ok ? tr("Visage reconnu (score %1$@).", score)
                : best >= Float(threshold) ? tr("Reconnu, mais aucun clignement vu (score %1$@).", score)
                : tr("Visage non reconnu (score %1$@).", score)
            AppState.shared.faceIDScanState = ok ? .verified : .failed
            SoundEngine.shared.play(ok ? "approve" : "blip")
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.2))
                AppState.shared.faceIDScanState = .idle
            }
            completion(ok)
        }
    }

    /// Feeds faces to `step` until it returns true or the time is up.
    private func run(timeout: Double,
                     step: @escaping @MainActor (FaceEngine.Face) -> Bool,
                     done: @escaping @MainActor (Bool) -> Void) {
        scanID += 1
        let id = scanID
        var finished = false
        let finish: @MainActor (Bool) -> Void = { [self] ok in
            guard !finished, id == scanID else { return }
            finished = true
            camera.stop()
            isBusy = false
            done(ok)
        }
        camera.start { face in
            Task { @MainActor in
                if !finished, step(face) { finish(true) }
            }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(timeout))
            finish(false)
        }
    }

    // MARK: Lock screen

    static func screenIsLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool == true
            && session[kCGSessionOnConsoleKey as String] as? Bool == true
    }

    private static func canType() -> Bool {
        screenIsLocked() && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.loginwindow"
    }

    private func unlockScreenIfPossible() {
        guard unlockScreen, hasPassword, isReady, failures < 3, !isBusy,
              AXIsProcessTrusted(), Self.screenIsLocked() else { return }
        verify { [self] ok in
            guard ok else { failures += 1; return }
            type()
        }
    }

    private func type() {
        guard let data = Keychain.read("faceid.password"), let password = String(data: data, encoding: .utf8) else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        func press(_ key: CGKeyCode, _ text: [UniChar]) -> Bool {
            for down in [true, false] {
                guard Self.canType(), let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
                else { return false }
                if !text.isEmpty { event.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text) }
                event.post(tap: .cghidEventTap)
            }
            return true
        }
        for character in password {
            guard press(0, Array(String(character).utf16)) else { return }
        }
        guard press(36, []) else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            // Still locked: the password was refused. Never retry it by itself.
            if Self.screenIsLocked() {
                unlockScreen = false
                message = tr("Déverrouillage refusé : option désactivée. Ressaisis ton mot de passe.")
            }
        }
    }

    // MARK: Encrypted storage

    private func key() -> SymmetricKey {
        if let data = Keychain.read("faceid.key") { return SymmetricKey(data: data) }
        let key = SymmetricKey(size: .bits256)
        _ = Keychain.write("faceid.key", key.withUnsafeBytes { Data($0) })
        return key
    }

    private func save() {
        guard let json = try? JSONEncoder().encode(samples),
              let sealed = try? AES.GCM.seal(json, using: key()).combined else { return }
        try? FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? sealed.write(to: storeURL, options: .atomic)
        sampleCount = samples.count
    }

    private func load() {
        guard let sealed = try? Data(contentsOf: storeURL),
              let box = try? AES.GCM.SealedBox(combined: sealed),
              let json = try? AES.GCM.open(box, using: key()),
              let stored = try? JSONDecoder().decode([[Float]].self, from: json) else { return }
        samples = stored
        sampleCount = stored.count
    }

    private enum Keychain {
        static func query(_ account: String) -> [String: Any] {
            [kSecClass as String: kSecClassGenericPassword,
             kSecAttrService as String: "io.github.originels.nook",
             kSecAttrAccount as String: account]
        }
        static func read(_ account: String) -> Data? {
            var q = query(account)
            q[kSecReturnData as String] = true
            var result: AnyObject?
            return SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess ? result as? Data : nil
        }
        static func write(_ account: String, _ data: Data) -> Bool {
            delete(account)
            var q = query(account)
            q[kSecValueData as String] = data
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
        }
        static func delete(_ account: String) { SecItemDelete(query(account) as CFDictionary) }
    }
}
#endif
