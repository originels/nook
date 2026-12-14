import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CryptoKit
import Foundation
import LocalAuthentication

// MARK: - Complete KeePassXC Manager (Vault, TOTP, Generator, Auto-Type, Browser Extension, HIBP, SSH)

@MainActor
final class KeePassManager: ObservableObject {
    static let shared = KeePassManager()

    // MARK: - Published State

    @Published var dbPath: String = UserDefaults.standard.string(forKey: "keepass-path") ?? "" {
        didSet {
            UserDefaults.standard.set(dbPath, forKey: "keepass-path")
            addRecentDatabase(dbPath)
        }
    }
    @Published var keyfilePath: String = UserDefaults.standard.string(forKey: "keepass-keyfile") ?? "" {
        didSet {
            UserDefaults.standard.set(keyfilePath, forKey: "keepass-keyfile")
            saveKeyfileMapping(keyfilePath, for: dbPath)
        }
    }
    @Published private(set) var recentDatabases: [String] = []
    private var vaultKeyfiles: [String: String] = UserDefaults.standard.dictionary(forKey: "keepass-vault-keyfiles") as? [String: String] ?? [:]

    @Published var databaseInfo: KeePassDatabaseInfo? = nil
    @Published var groups: [KeePassGroup] = []
    @Published var entries: [KeePassEntry] = []
    @Published var browserKeys: [KeePassBrowserKey] = []

    @Published var isUnlocked: Bool = false {
        didSet { syncPasskeyLayoutHeight() }
    }
    @Published var isBusy: Bool = false
    @Published var errorMessage: String? = nil
    @Published var statusMessage: String? = nil

    // Vault Onboarding & Extension Integration
    @Published var hasConfiguredVault: Bool = UserDefaults.standard.bool(forKey: "keepass-vault-configured") {
        didSet { UserDefaults.standard.set(hasConfiguredVault, forKey: "keepass-vault-configured") }
    }
    @Published var isRuntimeReady: Bool = false
    @Published var isInstallingRuntime: Bool = false
    @Published var runtimeStatusText: String = ""
    @Published var browserEnabled: Bool = UserDefaults.standard.object(forKey: "keepass-browser-enabled") as? Bool ?? true
    @Published var browserStatuses: [KeePassBrowserStatus] = []
    @Published var pendingAssociation: KeePassPendingAssociation? = nil
    @Published var pendingPasskey: KeePassPendingPasskeyRequest? = nil {
        didSet { syncPasskeyLayoutHeight() }
    }
    @Published var browserUnlockReason: String? = nil
    @Published var isAwaitingBrowserFollowup: Bool = false
    @Published var biometricFallbackRequested: Bool = false
    @Published private(set) var isAuthenticatingTouchID: Bool = false

    private var browserUnlockAction: String? = nil
    private var followupTimeoutTask: Task<Void, Never>? = nil
    private var biometricContext: LAContext? = nil

    var notchPasskeyCardHeight: CGFloat {
        if isUnlocked, let pk = pendingPasskey, !pk.isRegistration, pk.candidates.count > 1 {
            return max(190, min(252, CGFloat(92 + min(pk.candidates.count, 4) * 40)))
        }
        return 190
    }

    private func syncPasskeyLayoutHeight() {
        PasskeyLayout.height = notchPasskeyCardHeight
    }

    var detectedDefaultVaultPath: String? {
        nil
    }

    // Generator
    @Published var generatorConfig: KeePassGeneratorConfig = KeePassGeneratorConfig() {
        didSet { saveGeneratorConfig() }
    }
    @Published var generatedPassword: String = ""

    // Security & Biometrics
    @Published var autoLockMinutes: Int = UserDefaults.standard.object(forKey: "keepass-autolock-min") as? Int ?? 15 {
        didSet { UserDefaults.standard.set(autoLockMinutes, forKey: "keepass-autolock-min") }
    }
    @Published var clipboardClearSeconds: Int = UserDefaults.standard.object(forKey: "keepass-clip-sec") as? Int ?? 30 {
        didSet { UserDefaults.standard.set(clipboardClearSeconds, forKey: "keepass-clip-sec") }
    }
    @Published var unlockMode: KeePassUnlockMode = {
        if let raw = UserDefaults.standard.string(forKey: "keepass-unlock-mode"),
           let parsed = KeePassUnlockMode(rawValue: raw) {
            return parsed
        }
        return (UserDefaults.standard.object(forKey: "keepass-touchid-enabled") as? Bool == false) ? .fullPassword : .touchID
    }() {
        didSet {
            UserDefaults.standard.set(unlockMode.rawValue, forKey: "keepass-unlock-mode")
            let wantBio = (unlockMode == .touchID)
            if touchIDEnabled != wantBio {
                touchIDEnabled = wantBio
            }
            if unlockMode == .fullPassword && !dbPath.isEmpty {
                clearBiometricSecret(for: dbPath)
            }
        }
    }
    @Published var touchIDEnabled: Bool = {
        if let raw = UserDefaults.standard.string(forKey: "keepass-unlock-mode"),
           let parsed = KeePassUnlockMode(rawValue: raw) {
            return parsed == .touchID
        }
        return UserDefaults.standard.object(forKey: "keepass-touchid-enabled") as? Bool ?? true
    }() {
        didSet {
            UserDefaults.standard.set(touchIDEnabled, forKey: "keepass-touchid-enabled")
            let expected: KeePassUnlockMode = touchIDEnabled ? .touchID : .fullPassword
            if unlockMode != expected {
                unlockMode = expected
            }
        }
    }
    @Published private(set) var touchIDAvailable: Bool = false

    // Health / Audit & TOTP live ticker
    @Published var pwnedCounts: [String: Int] = [:]
    @Published var isCheckingHIBP: Bool = false
    @Published var sshLoadedKeys: String = ""
    @Published var totpTick: Date = Date()

    private var lastActivity = Date()
    private var autoLockTimer: Timer?
    private var totpTimer: Timer?
    private var isTotpTickerActive: Bool = false

    private init() {
        loadRecentDatabases()
        loadGeneratorConfig()
        checkBiometricAvailability()
        refreshBrowserStatuses()

        // Migrate silently only if user already picked a vault previously and it exists
        if !hasConfiguredVault && !dbPath.isEmpty && !FileManager.default.fileExists(atPath: dbPath) {
            dbPath = ""
        }

        KeePassDaemonBridge.shared.setEventHandler { [weak self] event in
            Task { @MainActor in
                self?.handleDaemonEvent(event)
            }
        }

        startBackgroundTimers()
        bootstrapRuntime()
    }

    // MARK: - Runtime Bootstrap & Browser Manifests

    func bootstrapRuntime() {
        Task.detached(priority: .utility) {
            let ready = KeePassDaemonBridge.verifyRuntimeImport()
            await MainActor.run {
                self.isRuntimeReady = ready
                if ready {
                    try? KeePassDaemonBridge.shared.ensureStarted()
                    self.syncBrowserEnabledToDaemon()
                    self.syncGeneratorConfigToDaemon()
                }
            }
        }
        autoRepairStaleBrowserManifests()
    }

    func installRuntimeIfNeeded() {
        guard !isInstallingRuntime else { return }
        isInstallingRuntime = true
        runtimeStatusText = tr("Préparation du coffre chiffré…")
        Task {
            let res = await Task.detached(priority: .utility) {
                KeePassDaemonBridge.installRuntime { msg in
                    Task { @MainActor [weak self] in
                        self?.runtimeStatusText = msg
                    }
                }
            }.value

            await MainActor.run {
                self.isInstallingRuntime = false
                switch res {
                case .success:
                    self.isRuntimeReady = true
                    self.runtimeStatusText = tr("Moteur de coffre prêt")
                    try? KeePassDaemonBridge.shared.ensureStarted()
                    self.syncBrowserEnabledToDaemon()
                    self.syncGeneratorConfigToDaemon()
                    self.regeneratePassword()
                    self.repairBrowserIntegration()
                case .failure(let err):
                    self.isRuntimeReady = false
                    self.errorMessage = err.localizedDescription
                    self.runtimeStatusText = tr("Échec installation")
                }
            }
        }
    }

    func refreshBrowserStatuses() {
        browserStatuses = KeePassDaemonBridge.inspectBrowsers()
    }

    func repairBrowserIntegration() {
        let count = KeePassDaemonBridge.installBrowserManifests(onlyInstalled: true)
        refreshBrowserStatuses()
        statusMessage = count > 0
            ? tr("✓ Extension configurée sur %1$@ navigateur(s)", count)
            : tr("Manifestes vérifiés")
    }

    func setBrowserIntegrationEnabled(_ enabled: Bool) {
        browserEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "keepass-browser-enabled")
        syncBrowserEnabledToDaemon()
    }

    private func syncBrowserEnabledToDaemon() {
        guard isRuntimeReady else { return }
        Task {
            _ = try? await KeePassDaemonBridge.shared.call(cmd: "set_browser_enabled", args: ["enabled": browserEnabled])
        }
    }

    private func syncGeneratorConfigToDaemon() {
        guard isRuntimeReady else { return }
        if let dict = encodeToDict(generatorConfig) {
            Task {
                _ = try? await KeePassDaemonBridge.shared.call(cmd: "set_generator_config", args: ["config": dict])
            }
        }
    }

    private func autoRepairStaleBrowserManifests() {
        // Ensure installed browsers (Chrome, Brave, Firefox…) point to Mark's mark-kpxc-proxy
        // so browser extensions always open Mark's Notch instead of external KeePassXC.app
        guard browserEnabled else { return }
        let needsSetup = KeePassDaemonBridge.inspectBrowsers().contains { $0.appInstalled && !$0.isConfigured }
        if needsSetup {
            _ = KeePassDaemonBridge.installBrowserManifests(onlyInstalled: true)
            refreshBrowserStatuses()
        }
    }

    // MARK: - Daemon Events (Browser Extension Callbacks)

    private func handleDaemonEvent(_ event: [String: Any]) {
        guard let kind = event["event"] as? String else { return }
        switch kind {
        case "associate_request":
            let req = KeePassPendingAssociation(
                requestId: (event["requestId"] as? String) ?? "",
                clientId: (event["clientId"] as? String) ?? "",
                idKey: (event["idKey"] as? String) ?? "",
                suggestedId: (event["suggestedId"] as? String) ?? "Nook-Browser"
            )
            clearFollowupWait()
            browserUnlockReason = nil
            browserUnlockAction = nil
            pendingAssociation = req
            NotificationCenter.default.post(name: .notchBrowserPrompt, object: IslandView.passkeyPrompt)
            NotificationCenter.default.post(name: .islandResize, object: nil)

        case "request_unlock":
            let action = (event["action"] as? String) ?? ""
            clearFollowupWait()
            browserUnlockAction = action
            biometricFallbackRequested = false
            switch action {
            case "passkeys-register":
                browserUnlockReason = tr("Créer une clé d’accès (Passkey)")
            case "passkeys-get":
                browserUnlockReason = tr("Connexion par clé d’accès (Passkey)")
            case "associate":
                browserUnlockReason = tr("Associer l’extension navigateur")
            case "set-login":
                browserUnlockReason = tr("Enregistrer un mot de passe")
            default:
                browserUnlockReason = tr("Déverrouiller pour le navigateur")
            }
            NotificationCenter.default.post(name: .notchBrowserPrompt, object: IslandView.passkeyPrompt)
            NotificationCenter.default.post(name: .islandResize, object: nil)
            if !isUnlocked && !isBusy && hasConfiguredVault && unlockMode == .touchID && touchIDAvailable && hasSavedBiometricSecret(for: dbPath) {
                unlockWithTouchID()
            }

        case "passkey_register_request", "passkey_get_request":
            let rawCandidates = (event["candidates"] as? [[String: Any]]) ?? []
            let candidates = rawCandidates.compactMap { item -> KeePassPasskeyCandidate? in
                guard let uuid = item["uuid"] as? String else { return nil }
                return KeePassPasskeyCandidate(
                    uuid: uuid,
                    username: (item["username"] as? String) ?? "",
                    title: (item["title"] as? String) ?? "Passkey",
                    credentialId: (item["credentialId"] as? String) ?? ""
                )
            }
            let req = KeePassPendingPasskeyRequest(
                requestId: (event["requestId"] as? String) ?? "",
                rpId: (event["rpId"] as? String) ?? "",
                rpName: (event["rpName"] as? String) ?? ((event["rpId"] as? String) ?? "Site"),
                username: (itemUsernameFallback(event["username"] as? String)),
                origin: (event["origin"] as? String) ?? "",
                isRegistration: (kind == "passkey_register_request"),
                candidates: candidates
            )
            clearFollowupWait()
            browserUnlockReason = nil
            browserUnlockAction = nil
            pendingPasskey = req
            NotificationCenter.default.post(name: .notchBrowserPrompt, object: IslandView.passkeyPrompt)
            NotificationCenter.default.post(name: .islandResize, object: nil)

        case "unlock_cancelled":
            clearFollowupWait()
            browserUnlockReason = nil
            browserUnlockAction = nil
            if pendingAssociation == nil && pendingPasskey == nil {
                NotificationCenter.default.post(name: .notchBrowserPromptEnd, object: nil)
            }

        case "associate_expired":
            if let reqId = event["requestId"] as? String, pendingAssociation?.requestId == reqId {
                pendingAssociation = nil
            }
            browserUnlockReason = nil
            if pendingAssociation == nil && pendingPasskey == nil {
                NotificationCenter.default.post(name: .notchBrowserPromptEnd, object: nil)
            }

        case "passkey_expired":
            if let reqId = event["requestId"] as? String, pendingPasskey?.requestId == reqId {
                pendingPasskey = nil
            }
            browserUnlockReason = nil
            if pendingAssociation == nil && pendingPasskey == nil {
                NotificationCenter.default.post(name: .notchBrowserPromptEnd, object: nil)
            }

        case "vault_updated":
            refreshSnapshot()

        case "vault_locked":
            clearUnlockedState()

        case "request_autotype":
            if let uuid = event["uuid"] as? String,
               let entry = entries.first(where: { $0.uuid == uuid }) {
                performAutoType(for: entry)
            }

        default:
            break
        }
    }

    private func itemUsernameFallback(_ s: String?) -> String {
        s ?? ""
    }

    private func clearFollowupWait() {
        followupTimeoutTask?.cancel()
        followupTimeoutTask = nil
        isAwaitingBrowserFollowup = false
    }

    func respondToAssociation(approved: Bool, customName: String? = nil) {
        guard let req = pendingAssociation else { return }
        clearFollowupWait()
        pendingAssociation = nil
        browserUnlockReason = nil
        browserUnlockAction = nil
        NotificationCenter.default.post(name: .notchBrowserPromptEnd, object: nil)
        let assigned = (customName ?? req.suggestedId).trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            _ = try? await KeePassDaemonBridge.shared.call(
                cmd: "respond_associate",
                args: [
                    "requestId": req.requestId,
                    "approved": approved,
                    "assignedId": assigned.isEmpty ? req.suggestedId : assigned,
                ]
            )
        }
    }

    func respondToPasskey(approved: Bool, selectedUuid: String? = nil) {
        guard let req = pendingPasskey else { return }
        clearFollowupWait()
        pendingPasskey = nil
        browserUnlockReason = nil
        browserUnlockAction = nil
        NotificationCenter.default.post(name: .notchBrowserPromptEnd, object: nil)
        let resolved = req.resolvedUuid(preferred: selectedUuid ?? "")
        Task {
            _ = try? await KeePassDaemonBridge.shared.call(
                cmd: "respond_passkey",
                args: [
                    "requestId": req.requestId,
                    "approved": approved,
                    "selectedUuid": resolved,
                ]
            )
        }
    }

    /// Cancels any active unlock / Passkey / browser association request cleanly without stalling the browser.
    func cancelBrowserPrompts() {
        let wasLockedRequest = !isUnlocked || browserUnlockReason != nil
        clearFollowupWait()
        browserUnlockReason = nil
        browserUnlockAction = nil
        biometricFallbackRequested = false
        if pendingPasskey != nil {
            respondToPasskey(approved: false)
        }
        if pendingAssociation != nil {
            respondToAssociation(approved: false)
        }
        if wasLockedRequest {
            Task {
                _ = try? await KeePassDaemonBridge.shared.call(cmd: "cancel_unlock", args: [:])
            }
        }
        NotificationCenter.default.post(name: .notchBrowserPromptEnd, object: nil)
    }

    func selectExistingDatabase(path: String, keyfile: String? = nil, mode: KeePassUnlockMode? = nil) {
        let resolvedKeyfile = keyfile ?? (vaultKeyfiles[path] ?? "")
        hasConfiguredVault = true
        dbPath = path
        addRecentDatabase(path)
        keyfilePath = resolvedKeyfile
        if let mode {
            unlockMode = mode
        }
        biometricFallbackRequested = false
        errorMessage = nil
    }

    func removeRecentDatabase(_ path: String) {
        clearBiometricSecret(for: path)
        vaultKeyfiles.removeValue(forKey: path)
        UserDefaults.standard.set(vaultKeyfiles, forKey: "keepass-vault-keyfiles")
        recentDatabases.removeAll { $0 == path }
        UserDefaults.standard.set(recentDatabases, forKey: "keepass-recent-dbs")
        if dbPath == path {
            if let next = recentDatabases.first {
                dbPath = next
                keyfilePath = vaultKeyfiles[next] ?? ""
            } else {
                dbPath = ""
                keyfilePath = ""
                hasConfiguredVault = false
            }
        }
        errorMessage = nil
    }

    func resetVaultSelection() {
        if isUnlocked {
            lock()
        }
        hasConfiguredVault = false
        errorMessage = nil
        statusMessage = nil
    }

    // MARK: - Vault Lifecycle (Unlock, Create, Lock, Credentials, Backup)

    func unlock(password: String, keyfile: String? = nil, saveForTouchID: Bool? = nil) {
        let targetPath = dbPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetPath.isEmpty else {
            errorMessage = tr("Sélectionnez un fichier .kdbx")
            return
        }
        guard FileManager.default.fileExists(atPath: targetPath) else {
            errorMessage = tr("Fichier introuvable : %1$@", targetPath)
            return
        }

        let effectiveKeyfile = (keyfile ?? keyfilePath).trimmingCharacters(in: .whitespacesAndNewlines)
        isBusy = true
        errorMessage = nil
        markActivity()

        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(
                    cmd: "unlock",
                    args: [
                        "path": targetPath,
                        "password": password,
                        "keyfile": effectiveKeyfile,
                    ]
                )
                self.hasConfiguredVault = true
                self.addRecentDatabase(targetPath)
                applySnapshot(resp)
                isUnlocked = true
                isBusy = false
                errorMessage = nil
                biometricFallbackRequested = false
                let pendingAction = browserUnlockAction
                browserUnlockReason = nil
                browserUnlockAction = nil
                statusMessage = tr("✓ Coffre déverrouillé")
                if pendingAssociation == nil && pendingPasskey == nil {
                    if let pendingAction, ["passkeys-get", "passkeys-register", "associate"].contains(pendingAction) {
                        // Backend resumes the blocked browser thread right after unlock: keep the card open seamlessly.
                        isAwaitingBrowserFollowup = true
                        followupTimeoutTask?.cancel()
                        followupTimeoutTask = Task { @MainActor [weak self] in
                            try? await Task.sleep(for: .seconds(1.6))
                            guard let self, !Task.isCancelled, self.isAwaitingBrowserFollowup else { return }
                            self.isAwaitingBrowserFollowup = false
                            self.followupTimeoutTask = nil
                            if self.pendingAssociation == nil && self.pendingPasskey == nil {
                                NotificationCenter.default.post(name: .notchBrowserPromptEnd, object: nil)
                            }
                        }
                    } else {
                        NotificationCenter.default.post(name: .notchBrowserPromptEnd, object: nil)
                    }
                }
                NotificationCenter.default.post(name: .islandResize, object: nil)
                regeneratePassword()
                if unlockMode == .touchID && ((saveForTouchID == true) || touchIDEnabled) {
                    saveBiometricSecret(password: password, keyfile: effectiveKeyfile, for: targetPath)
                } else if unlockMode == .fullPassword {
                    clearBiometricSecret(for: targetPath)
                }
            } catch {
                isBusy = false
                isUnlocked = false
                errorMessage = error.localizedDescription
            }
        }
    }

    func createDatabase(path: String, name: String, description: String, password: String, keyfile: String? = nil) {
        isBusy = true
        errorMessage = nil
        let kf = (keyfile ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(
                    cmd: "create_database",
                    args: [
                        "path": path,
                        "name": name,
                        "description": description,
                        "password": password,
                        "keyfile": kf,
                    ]
                )
                self.hasConfiguredVault = true
                self.dbPath = path
                self.addRecentDatabase(path)
                self.keyfilePath = kf
                applySnapshot(resp)
                isUnlocked = true
                isBusy = false
                browserUnlockReason = nil
                statusMessage = tr("✓ Nouveau coffre KDBX 4 créé")
                if unlockMode == .touchID {
                    saveBiometricSecret(password: password, keyfile: kf, for: path)
                }
                regeneratePassword()
            } catch {
                isBusy = false
                errorMessage = error.localizedDescription
            }
        }
    }

    func createKeyfile(at path: String) {
        Task {
            do {
                _ = try await KeePassDaemonBridge.shared.call(cmd: "create_keyfile", args: ["path": path])
                self.keyfilePath = path
                statusMessage = tr("✓ Fichier clé généré")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func lock() {
        Task {
            _ = try? await KeePassDaemonBridge.shared.call(cmd: "lock")
            clearUnlockedState()
        }
    }

    private func clearUnlockedState() {
        biometricContext?.invalidate()
        biometricContext = nil
        isAuthenticatingTouchID = false
        biometricFallbackRequested = false
        isUnlocked = false
        databaseInfo = nil
        groups = []
        entries = []
        browserKeys = []
        pwnedCounts = [:]
        statusMessage = tr("Coffre verrouillé")
    }

    func refreshSnapshot() {
        guard isUnlocked else { return }
        Task {
            if let resp = try? await KeePassDaemonBridge.shared.call(cmd: "snapshot") {
                applySnapshot(resp)
            }
        }
    }

    func changeDatabaseSettings(name: String, description: String, defaultUser: String, newPassword: String?, newKeyfile: String?) {
        markActivity()
        var args: [String: Any] = [
            "name": name,
            "description": description,
            "defaultUsername": defaultUser,
        ]
        if let newPassword { args["newPassword"] = newPassword }
        if let newKeyfile { args["newKeyfile"] = newKeyfile }

        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(cmd: "change_credentials", args: args)
                applySnapshot(resp)
                if let newKeyfile { self.keyfilePath = newKeyfile }
                if let newPassword, touchIDEnabled {
                    saveBiometricSecret(password: newPassword, keyfile: newKeyfile ?? keyfilePath, for: dbPath)
                }
                statusMessage = tr("✓ Paramètres du coffre sauvegardés")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func backupDatabase(to destPath: String) {
        Task {
            do {
                _ = try await KeePassDaemonBridge.shared.call(cmd: "backup", args: ["destPath": destPath])
                statusMessage = tr("✓ Sauvegarde enregistrée")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Touch ID Unlock (macOS LocalAuthentication)

    func checkBiometricAvailability() {
        let ctx = LAContext()
        var bioErr: NSError?
        if ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &bioErr) {
            touchIDAvailable = true
            return
        }
        var devErr: NSError?
        touchIDAvailable = ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &devErr)
    }

    private func biometricKey(for path: String) -> String {
        let hash = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return "kpxc-bio-\(hash.prefix(16))"
    }

    func hasSavedBiometricSecret(for path: String) -> Bool {
        guard !path.isEmpty else { return false }
        let keys = Set(UserDefaults.standard.stringArray(forKey: "keepass-bio-saved-keys") ?? [])
        return keys.contains(biometricKey(for: path))
    }

    private func saveBiometricSecret(password: String, keyfile: String, for path: String) {
        guard !path.isEmpty else { return }
        let k = biometricKey(for: path)
        let obj: [String: String] = ["password": password, "keyfile": keyfile]
        if let data = try? JSONSerialization.data(withJSONObject: obj),
           let str = String(data: data, encoding: .utf8) {
            Keychain.save(key: k, value: str)
            var keys = Set(UserDefaults.standard.stringArray(forKey: "keepass-bio-saved-keys") ?? [])
            keys.insert(k)
            UserDefaults.standard.set(Array(keys), forKey: "keepass-bio-saved-keys")
        }
    }

    func clearBiometricSecret(for path: String) {
        let k = biometricKey(for: path)
        Keychain.delete(key: k)
        var keys = Set(UserDefaults.standard.stringArray(forKey: "keepass-bio-saved-keys") ?? [])
        keys.remove(k)
        UserDefaults.standard.set(Array(keys), forKey: "keepass-bio-saved-keys")
    }

    func unlockWithTouchID() {
        guard !isAuthenticatingTouchID, !isBusy else { return }
        let targetPath = dbPath
        guard hasSavedBiometricSecret(for: targetPath) else {
            errorMessage = tr("Saisissez le mot de passe 1× pour activer Touch ID.")
            return
        }

        biometricContext?.invalidate()
        let ctx = LAContext()
        ctx.localizedCancelTitle = tr("Mot de passe")
        var checkErr: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &checkErr) else {
            biometricFallbackRequested = true
            errorMessage = checkErr?.localizedDescription ?? tr("Authentification macOS indisponible.")
            return
        }

        biometricFallbackRequested = false
        errorMessage = nil
        biometricContext = ctx
        isAuthenticatingTouchID = true

        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: tr("déverrouiller votre coffre Mots de passe")) { [weak self] success, evalErr in
            Task { @MainActor in
                guard let self else { return }
                self.isAuthenticatingTouchID = false
                self.biometricContext = nil

                if success {
                    guard let raw = Keychain.load(key: self.biometricKey(for: targetPath)),
                          let data = raw.data(using: .utf8),
                          let json = try? JSONSerialization.jsonObject(with: data) as? [String: String] else {
                        self.errorMessage = tr("Clé Touch ID expirée après mise à jour — saisissez votre mot de passe 1×.")
                        self.clearBiometricSecret(for: targetPath)
                        self.biometricFallbackRequested = true
                        return
                    }
                    self.unlock(password: json["password"] ?? "", keyfile: json["keyfile"] ?? "")
                } else if let nsErr = evalErr as NSError? {
                    let code = LAError.Code(rawValue: nsErr.code)
                    if code == .userFallback {
                        self.biometricFallbackRequested = true
                        self.errorMessage = nil
                    } else if code == .userCancel || code == .appCancel || code == .systemCancel {
                        self.errorMessage = nil
                    } else {
                        self.biometricFallbackRequested = true
                        self.errorMessage = nsErr.localizedDescription
                    }
                }
            }
        }
    }

    // MARK: - Groups CRUD

    func addGroup(name: String, parentUuid: String?) {
        markActivity()
        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(
                    cmd: "add_group",
                    args: ["name": name, "parentUuid": parentUuid ?? ""]
                )
                applySnapshot(resp)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func renameGroup(uuid: String, name: String) {
        markActivity()
        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(cmd: "rename_group", args: ["uuid": uuid, "name": name])
                applySnapshot(resp)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func deleteGroup(uuid: String, permanent: Bool = false) {
        markActivity()
        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(cmd: "delete_group", args: ["uuid": uuid, "permanent": permanent])
                applySnapshot(resp)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func emptyRecycleBin() {
        markActivity()
        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(cmd: "empty_recycle_bin")
                applySnapshot(resp)
                statusMessage = tr("✓ Corbeille vidée")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Entries CRUD, History, Attachments, Favicon

    func saveEntry(draft: KeePassEntryDraft, completion: (@MainActor (Bool) -> Void)? = nil) {
        markActivity()
        let tags = draft.tagsText
            .components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let customProps = draft.customProperties.map {
            ["key": $0.key, "value": $0.value, "isProtected": $0.isProtected] as [String: Any]
        }

        var args: [String: Any] = [
            "groupUuid": draft.groupUuid,
            "title": draft.title,
            "username": draft.username,
            "password": draft.password,
            "url": draft.url,
            "notes": draft.notes,
            "tags": tags,
            "otpUri": draft.otpUri,
            "expires": draft.expires,
            "expiryTime": ISO8601DateFormatter().string(from: draft.expiryDate),
            "autotypeEnabled": draft.autotypeEnabled,
            "autotypeSequence": draft.autotypeSequence,
            "customProperties": customProps,
        ]
        if let uuid = draft.uuid {
            args["uuid"] = uuid
        }

        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(cmd: "save_entry", args: args)
                applySnapshot(resp)
                statusMessage = tr("✓ Entrée enregistrée")
                completion?(true)
            } catch {
                errorMessage = error.localizedDescription
                completion?(false)
            }
        }
    }

    func duplicateEntry(uuid: String) {
        markActivity()
        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(cmd: "duplicate_entry", args: ["uuid": uuid])
                applySnapshot(resp)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func deleteEntry(uuid: String, permanent: Bool) {
        markActivity()
        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(cmd: "delete_entry", args: ["uuid": uuid, "permanent": permanent])
                applySnapshot(resp)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func restoreEntry(uuid: String, toGroup groupUuid: String? = nil) {
        markActivity()
        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(
                    cmd: "restore_entry",
                    args: ["uuid": uuid, "groupUuid": groupUuid ?? ""]
                )
                applySnapshot(resp)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func restoreHistory(entryUuid: String, index: Int) {
        markActivity()
        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(
                    cmd: "restore_history",
                    args: ["uuid": entryUuid, "index": index]
                )
                applySnapshot(resp)
                statusMessage = tr("✓ Version précédente restaurée")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func addAttachment(entryUuid: String, fileURL: URL) {
        markActivity()
        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(
                    cmd: "add_attachment",
                    args: ["uuid": entryUuid, "filePath": fileURL.path]
                )
                applySnapshot(resp)
                statusMessage = tr("✓ Fichier joint")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func exportAttachment(entryUuid: String, attachment: KeePassAttachment, to destURL: URL) {
        markActivity()
        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(
                    cmd: "get_attachment_base64",
                    args: ["uuid": entryUuid, "attachmentId": attachment.id]
                )
                if let b64 = resp["base64"] as? String, let data = Data(base64Encoded: b64) {
                    try data.write(to: destURL, options: .atomic)
                    statusMessage = tr("✓ Exporté : %1$@", attachment.filename)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func deleteAttachment(entryUuid: String, attachmentId: Int) {
        markActivity()
        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(
                    cmd: "delete_attachment",
                    args: ["uuid": entryUuid, "attachmentId": attachmentId]
                )
                applySnapshot(resp)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func fetchFavicon(for entry: KeePassEntry) {
        markActivity()
        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(
                    cmd: "fetch_favicon",
                    args: ["uuid": entry.uuid, "url": entry.url]
                )
                applySnapshot(resp)
                statusMessage = tr("✓ Icône du site importée")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func removeBrowserKey(id: String) {
        markActivity()
        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(cmd: "remove_browser_key", args: ["id": id])
                applySnapshot(resp)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Import / Export

    func exportCSV(to destURL: URL) {
        Task {
            do {
                _ = try await KeePassDaemonBridge.shared.call(cmd: "export_csv", args: ["destPath": destURL.path])
                statusMessage = tr("✓ Export CSV terminé")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func exportXML(to destURL: URL) {
        Task {
            do {
                _ = try await KeePassDaemonBridge.shared.call(cmd: "export_xml", args: ["destPath": destURL.path])
                statusMessage = tr("✓ Export XML terminé")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func importCSV(from srcURL: URL) {
        markActivity()
        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(cmd: "import_csv", args: ["srcPath": srcURL.path])
                applySnapshot(resp)
                let count = (resp["importedCount"] as? Int) ?? 0
                statusMessage = tr("✓ %1$@ entrée(s) importée(s) depuis CSV", count)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Generator

    func regeneratePassword() {
        let cfg = generatorConfig
        if isRuntimeReady, let dict = encodeToDict(cfg) {
            Task {
                _ = try? await KeePassDaemonBridge.shared.call(cmd: "set_generator_config", args: ["config": dict])
                if let resp = try? await KeePassDaemonBridge.shared.call(cmd: "generate_password", args: ["config": dict]),
                   let pw = resp["password"] as? String {
                    self.generatedPassword = pw
                    return
                }
                self.generatedPassword = Self.localFallbackGenerate(cfg)
            }
        } else {
            generatedPassword = Self.localFallbackGenerate(cfg)
        }
    }

    func generateQuickPassword() -> String {
        Self.localFallbackGenerate(generatorConfig)
    }

    private static func localFallbackGenerate(_ cfg: KeePassGeneratorConfig) -> String {
        if cfg.isPassphrase {
            let words = ["acier", "ambre", "atlas", "azur", "balise", "brique", "cactus", "calme", "canon", "cedre", "ciel", "cobalt", "comete", "corail", "delta", "diamant", "dragon", "dune", "eclipse", "emeraude", "faucon", "flamme", "fleuve", "foret", "galaxie", "glacier", "granit", "horizon", "jade", "lagon", "lanterne", "lune", "marine", "meteore", "mistral", "neige", "nuage", "oasis", "ocean", "olive", "opale", "orage", "orbite", "panther", "phare", "pierre", "pirate", "planete", "plume", "polaire", "quartz", "riviere", "roche", "rubis", "sable", "saphir", "saturne", "soleil", "sommet", "tigre", "topaze", "torrent", "tulipe", "vallee", "vent", "volcan", "zenith"]
            let picked = (0..<max(3, min(20, cfg.wordCount))).map { _ -> String in
                let w = words[Int.random(in: 0..<words.count)]
                return cfg.capitalize ? w.capitalized : w
            }
            return picked.joined(separator: cfg.separator)
        }

        let lower = "abcdefghijklmnopqrstuvwxyz"
        let upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        let digits = "0123456789"
        let specials = "!@#$%^&*()-_=+[]{};:,.<>?/"
        let lookalike = Set("Il1O0|`")
        let customExcl = Set(cfg.excludedChars)

        func filterPool(_ s: String) -> [Character] {
            s.filter { !customExcl.contains($0) && (!cfg.excludeLookAlike || !lookalike.contains($0)) }
        }

        var pools: [[Character]] = []
        if cfg.useLower { let p = filterPool(lower); if !p.isEmpty { pools.append(p) } }
        if cfg.useUpper { let p = filterPool(upper); if !p.isEmpty { pools.append(p) } }
        if cfg.useDigits { let p = filterPool(digits); if !p.isEmpty { pools.append(p) } }
        if cfg.useSpecial { let p = filterPool(specials); if !p.isEmpty { pools.append(p) } }
        if pools.isEmpty { pools.append(Array(lower + digits)) }

        let all = pools.flatMap { $0 }
        let len = max(4, min(128, cfg.length))
        var chars: [Character] = len >= pools.count ? pools.compactMap { $0.randomElement() } : []
        while chars.count < len, let ch = all.randomElement() {
            chars.append(ch)
        }
        return String(chars.shuffled())
    }

    // MARK: - Live RFC 6238 TOTP Computation in Swift (0-latency 1s updates)

    func liveTOTP(for entry: KeePassEntry, now: Date = Date()) -> (code: String, remaining: Int, period: Int)? {
        guard let raw = entry.otpUri?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }

        var secretStr = raw
        var digits = 6
        var period = 30
        var algo = "SHA1"

        if raw.lowercased().hasPrefix("otpauth://"), let comps = URLComponents(string: raw) {
            let q = comps.queryItems ?? []
            secretStr = q.first(where: { $0.name.lowercased() == "secret" })?.value ?? ""
            if let dStr = q.first(where: { $0.name.lowercased() == "digits" })?.value, let d = Int(dStr) {
                digits = max(6, min(8, d))
            }
            if let pStr = q.first(where: { $0.name.lowercased() == "period" })?.value, let p = Int(pStr), p > 0 {
                period = p
            }
            if let aStr = q.first(where: { $0.name.lowercased() == "algorithm" })?.value {
                algo = aStr.uppercased()
            }
        }

        guard let keyData = Self.base32Decode(secretStr), !keyData.isEmpty else { return nil }
        let unix = Int(now.timeIntervalSince1970)
        let counter = UInt64(unix / period).bigEndian
        let counterData = withUnsafeBytes(of: counter) { Data($0) }
        let key = SymmetricKey(data: keyData)

        let mac: [UInt8]
        switch algo {
        case "SHA256":
            mac = Array(HMAC<SHA256>.authenticationCode(for: counterData, using: key))
        case "SHA512":
            mac = Array(HMAC<SHA512>.authenticationCode(for: counterData, using: key))
        default:
            mac = Array(HMAC<Insecure.SHA1>.authenticationCode(for: counterData, using: key))
        }

        guard let lastByte = mac.last else { return nil }
        let offset = Int(lastByte & 0x0f)
        guard offset + 3 < mac.count else { return nil }

        let truncated = (UInt32(mac[offset] & 0x7f) << 24)
            | (UInt32(mac[offset + 1]) << 16)
            | (UInt32(mac[offset + 2]) << 8)
            | UInt32(mac[offset + 3])

        let mod = Int(pow(10.0, Double(digits)))
        let code = String(format: "%0\(digits)d", Int(truncated) % mod)
        let remaining = period - (unix % period)
        return (code, remaining, period)
    }

    private static func base32Decode(_ input: String) -> Data? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var lookup: [Character: UInt8] = [:]
        for (i, ch) in alphabet.enumerated() { lookup[ch] = UInt8(i) }

        let cleaned = input.uppercased().filter { $0 != "=" && !$0.isWhitespace && $0 != "-" }
        guard !cleaned.isEmpty else { return nil }

        var buffer: UInt32 = 0
        var bitsLeft = 0
        var output = Data()

        for ch in cleaned {
            guard let val = lookup[ch] else { return nil }
            buffer = (buffer << 5) | UInt32(val)
            bitsLeft += 5
            if bitsLeft >= 8 {
                bitsLeft -= 8
                output.append(UInt8((buffer >> bitsLeft) & 0xff))
            }
        }
        return output
    }

    // MARK: - Copy Helpers (Secure Concealed Auto-Clear Clipboard)

    func copySecret(_ value: String, label: String = tr("Mot de passe")) {
        markActivity()
        ClipboardManager.shared.copyConcealedSecret(value, autoClearAfter: TimeInterval(clipboardClearSeconds))
        statusMessage = tr("✓ %1$@ copié (effacé dans %2$@s)", label, clipboardClearSeconds)
    }

    func copyTOTP(for entry: KeePassEntry) {
        if let totp = liveTOTP(for: entry) {
            copySecret(totp.code, label: tr("Code 2FA (%1$@)", totp.code))
        }
    }

    // MARK: - macOS Auto-Type (CGEvent Keyboard Simulation)

    func performAutoType(for entry: KeePassEntry) {
        markActivity()
        let trusted = AXIsProcessTrustedWithOptions([
            "AXTrustedCheckOptionPrompt": true
        ] as CFDictionary)
        guard trusted else {
            errorMessage = tr("Autorisez l'Accessibilité dans Réglages Système pour Auto-Type.")
            return
        }

        let seq = (entry.autotypeSequence?.isEmpty == false)
            ? entry.autotypeSequence!
            : "{USERNAME}{TAB}{PASSWORD}{ENTER}"
        let totpCode = liveTOTP(for: entry)?.code ?? ""

        // Collapse Mark & reactivate last external app so target window receives focus
        NotificationCenter.default.post(name: .islandCollapse, object: nil)
        AppState.shared.lastExternalApp?.activate(options: [])

        let username = entry.username
        let password = entry.password
        let title = entry.title
        let url = entry.url

        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 0.25) {
            Self.executeAutoTypeSequence(
                seq,
                username: username,
                password: password,
                title: title,
                url: url,
                totp: totpCode
            )
        }
    }

    nonisolated private static func executeAutoTypeSequence(
        _ seq: String,
        username: String,
        password: String,
        title: String,
        url: String,
        totp: String
    ) {
        var i = seq.startIndex
        while i < seq.endIndex {
            if seq[i] == "{", let closeIdx = seq[i...].firstIndex(of: "}") {
                let token = String(seq[seq.index(after: i)..<closeIdx]).uppercased()
                i = seq.index(after: closeIdx)
                switch token {
                case "USERNAME": typeUnicodeString(username)
                case "PASSWORD": typeUnicodeString(password)
                case "TITLE":    typeUnicodeString(title)
                case "URL":      typeUnicodeString(url)
                case "TOTP":     typeUnicodeString(totp)
                case "TAB":      pressKey(CGKeyCode(kVK_Tab))
                case "ENTER", "RETURN": pressKey(CGKeyCode(kVK_Return))
                case "SPACE":    pressKey(CGKeyCode(kVK_Space))
                case "BACKSPACE", "BS": pressKey(CGKeyCode(kVK_Delete))
                case "ESC", "ESCAPE": pressKey(CGKeyCode(kVK_Escape))
                case "CLEARFIELD":
                    pressKey(CGKeyCode(kVK_ANSI_A), flags: .maskCommand)
                    pressKey(CGKeyCode(kVK_Delete))
                default:
                    if token.hasPrefix("DELAY ") {
                        let msStr = token.replacingOccurrences(of: "DELAY ", with: "").trimmingCharacters(in: .whitespaces)
                        if let ms = Int(msStr) {
                            Thread.sleep(forTimeInterval: min(5.0, Double(ms) / 1000.0))
                        }
                    }
                }
            } else {
                typeUnicodeString(String(seq[i]))
                i = seq.index(after: i)
            }
            Thread.sleep(forTimeInterval: 0.012)
        }
    }

    nonisolated private static func typeUnicodeString(_ str: String) {
        guard !str.isEmpty else { return }
        for scalar in str.unicodeScalars {
            if scalar == "\n" {
                pressKey(CGKeyCode(kVK_Return))
                continue
            }
            if scalar == "\t" {
                pressKey(CGKeyCode(kVK_Tab))
                continue
            }
            var chars = Array(String(scalar).utf16)
            guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else { continue }
            down.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: &chars)
            up.keyboardSetUnicodeString(stringLength: chars.count, unicodeString: &chars)
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.008)
        }
    }

    nonisolated private static func pressKey(_ keyCode: CGKeyCode, flags: CGEventFlags = []) {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false) else { return }
        if !flags.isEmpty {
            down.flags = flags
            up.flags = flags
        }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    // MARK: - Security Audit & HIBP k-Anonymity Check

    func computeHealthReport() -> KeePassHealthReport {
        let active = entries.filter { !$0.isTrashed }
        let weak = active.filter { !$0.password.isEmpty && $0.strength == .weak }
        let expired = active.filter { $0.isExpired }
        let noTotpCount = active.filter { ($0.otpUri ?? "").isEmpty }.count

        var byPassword: [String: [KeePassEntry]] = [:]
        for e in active where !e.password.isEmpty {
            byPassword[e.password, default: []].append(e)
        }
        let reused = byPassword.values.filter { $0.count > 1 }.sorted { $0.count > $1.count }

        return KeePassHealthReport(
            totalCount: active.count,
            weakEntries: weak,
            reusedGroups: reused,
            expiredEntries: expired,
            noTotpCount: noTotpCount,
            pwnedCounts: pwnedCounts
        )
    }

    func runHIBPAudit() {
        guard !isCheckingHIBP else { return }
        let active = entries.filter { !$0.isTrashed && !$0.password.isEmpty }
        isCheckingHIBP = true

        Task {
            // Compute SHA-1 prefixes cleanly and query k-anonymity range once per unique 5-char prefix
            var hashByUUID: [String: (prefix: String, suffix: String)] = [:]
            var prefixes: Set<String> = []

            for e in active {
                let digest = Insecure.SHA1.hash(data: Data(e.password.utf8))
                let hex = digest.map { String(format: "%02X", $0) }.joined()
                let prefix = String(hex.prefix(5))
                let suffix = String(hex.dropFirst(5))
                hashByUUID[e.uuid] = (prefix, suffix)
                prefixes.insert(prefix)
            }

            let prefixList = Array(prefixes)
            let rangeMap = await Task.detached(priority: .utility) { () -> [String: [String: Int]] in
                var results: [String: [String: Int]] = [:]
                for prefix in prefixList {
                    guard let url = URL(string: "https://api.pwnedpasswords.com/range/\(prefix)") else { continue }
                    var req = URLRequest(url: url, timeoutInterval: 8)
                    req.setValue("true", forHTTPHeaderField: "Add-Padding")
                    if let (data, resp) = try? await URLSession.shared.data(for: req),
                       let http = resp as? HTTPURLResponse, http.statusCode == 200,
                       let text = String(data: data, encoding: .utf8) {
                        var suffixes: [String: Int] = [:]
                        for line in text.components(separatedBy: .newlines) {
                            let parts = line.split(separator: ":")
                            if parts.count == 2, let count = Int(parts[1].trimmingCharacters(in: .whitespaces)) {
                                suffixes[String(parts[0]).uppercased()] = count
                            }
                        }
                        results[prefix] = suffixes
                    }
                }
                return results
            }.value

            var hits: [String: Int] = [:]
            for (uuid, pair) in hashByUUID {
                if let count = rangeMap[pair.prefix]?[pair.suffix], count > 0 {
                    hits[uuid] = count
                }
            }
            pwnedCounts = hits
            isCheckingHIBP = false
            statusMessage = hits.isEmpty
                ? tr("✓ Aucun mot de passe compromis (HIBP)")
                : tr("⚠ %1$@ mot(s) de passe compromis détecté(s)", hits.count)
        }
    }

    // MARK: - SSH Agent Integration (KeePassXC SSH Agent)

    func loadSSHKeyIntoAgent(entryUuid: String, attachment: KeePassAttachment, lifetimeSeconds: Int = 3600) {
        markActivity()
        Task {
            do {
                let resp = try await KeePassDaemonBridge.shared.call(
                    cmd: "get_attachment_base64",
                    args: ["uuid": entryUuid, "attachmentId": attachment.id]
                )
                guard let b64 = resp["base64"] as? String, let keyData = Data(base64Encoded: b64) else {
                    throw NSError(domain: "MarkKeePass", code: -30, userInfo: [NSLocalizedDescriptionKey: tr("Clé SSH illisible")])
                }
                let result = await Task.detached(priority: .utility) { () -> (Int32, String) in
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-add")
                    p.arguments = ["-t", "\(lifetimeSeconds)", "-"]
                    let inPipe = Pipe()
                    let outPipe = Pipe()
                    p.standardInput = inPipe
                    p.standardOutput = outPipe
                    p.standardError = outPipe
                    do {
                        try p.run()
                        inPipe.fileHandleForWriting.write(keyData)
                        try? inPipe.fileHandleForWriting.close()
                        let d = outPipe.fileHandleForReading.readDataToEndOfFile()
                        p.waitUntilExit()
                        return (p.terminationStatus, String(data: d, encoding: .utf8) ?? "")
                    } catch {
                        return (-1, error.localizedDescription)
                    }
                }.value

                if result.0 == 0 {
                    statusMessage = tr("✓ Clé SSH ajoutée à ssh-agent (%1$@m)", lifetimeSeconds / 60)
                    refreshSSHKeys()
                } else {
                    errorMessage = "ssh-add: \(result.1)"
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func refreshSSHKeys() {
        Task.detached(priority: .utility) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-add")
            p.arguments = ["-l"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            try? p.run()
            let d = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let txt = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            await MainActor.run {
                self.sshLoadedKeys = txt
            }
        }
    }

    func flushSSHAgent() {
        Task.detached(priority: .utility) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-add")
            p.arguments = ["-D"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
            await MainActor.run {
                self.statusMessage = tr("✓ Agent SSH vidé")
                self.refreshSSHKeys()
            }
        }
    }

    // MARK: - Private Snapshot Decoding & Timers

    func markActivity() {
        lastActivity = Date()
    }

    func setTotpTickerActive(_ active: Bool) {
        isTotpTickerActive = active
        totpTimer?.invalidate()
        totpTimer = nil
        guard active else { return }
        totpTick = Date()
        totpTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isUnlocked, self.isTotpTickerActive else { return }
                self.totpTick = Date()
            }
        }
        if let totpTimer {
            RunLoop.main.add(totpTimer, forMode: .common)
        }
    }

    private func startBackgroundTimers() {
        autoLockTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isUnlocked, self.autoLockMinutes > 0 else { return }
                if Date().timeIntervalSince(self.lastActivity) > Double(self.autoLockMinutes * 60) {
                    self.lock()
                }
            }
        }
    }

    private func applySnapshot(_ resp: [String: Any]) {
        let decoder = JSONDecoder()
        if let dbObj = resp["database"],
           let dbData = try? JSONSerialization.data(withJSONObject: dbObj),
           let decoded = try? decoder.decode(KeePassDatabaseInfo.self, from: dbData) {
            self.databaseInfo = decoded
        }
        if let grpObj = resp["groups"],
           let grpData = try? JSONSerialization.data(withJSONObject: grpObj),
           let decoded = try? decoder.decode([KeePassGroup].self, from: grpData) {
            self.groups = decoded
        }
        if let entObj = resp["entries"],
           let entData = try? JSONSerialization.data(withJSONObject: entObj),
           let decoded = try? decoder.decode([KeePassEntry].self, from: entData) {
            self.entries = decoded.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        if let bkObj = resp["browserKeys"],
           let bkData = try? JSONSerialization.data(withJSONObject: bkObj),
           let decoded = try? decoder.decode([KeePassBrowserKey].self, from: bkData) {
            self.browserKeys = decoded
        }
    }

    private func encodeToDict<T: Encodable>(_ val: T) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(val),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json
    }

    private func loadRecentDatabases() {
        var list = UserDefaults.standard.stringArray(forKey: "keepass-recent-dbs") ?? []
        if hasConfiguredVault && !dbPath.isEmpty && !list.contains(dbPath) {
            list.insert(dbPath, at: 0)
        }
        recentDatabases = list
    }

    private func addRecentDatabase(_ path: String) {
        guard !path.isEmpty else { return }
        guard hasConfiguredVault || !recentDatabases.isEmpty else { return }
        // Keep existing order stable when switching between already listed vaults
        if recentDatabases.contains(path) {
            return
        }
        var list = recentDatabases
        list.insert(path, at: 0)
        recentDatabases = Array(list.prefix(8))
        UserDefaults.standard.set(recentDatabases, forKey: "keepass-recent-dbs")
    }

    private func saveKeyfileMapping(_ keyfile: String, for path: String) {
        guard !path.isEmpty else { return }
        if keyfile.isEmpty {
            vaultKeyfiles.removeValue(forKey: path)
        } else {
            vaultKeyfiles[path] = keyfile
        }
        UserDefaults.standard.set(vaultKeyfiles, forKey: "keepass-vault-keyfiles")
    }

    private func loadGeneratorConfig() {
        if let data = UserDefaults.standard.data(forKey: "keepass-gen-config"),
           let cfg = try? JSONDecoder().decode(KeePassGeneratorConfig.self, from: data) {
            generatorConfig = cfg
        }
    }

    private func saveGeneratorConfig() {
        if let data = try? JSONEncoder().encode(generatorConfig) {
            UserDefaults.standard.set(data, forKey: "keepass-gen-config")
        }
        syncGeneratorConfigToDaemon()
    }
}
