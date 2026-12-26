#if !APPSTORE
import AppKit
import Foundation
import Security

// Updates from GitHub (GitHub build only: the App Store updates its own build).
//
// Nook asks GitHub for its releases a few times a day. GitHub sees the Mac's IP address, as for any
// web page; nothing else goes with the request (no account, no list of apps, nothing about the user).
// An update is installed only when it is signed with Nook's update key: Nook.zip must match
// Nook.zip.sig, made with the private key that stays in the developer's Keychain
// (scripts/update_key.swift). A zip changed on the way, or a release without a signature, is never
// installed. Then the app in the zip must be Nook (bundle id, the announced version) and its code
// signature intact.
//
// Automatic (the default): the new version is downloaded and checked in the background, then takes
// the place of this one when Nook quits; "Relancer" does it at once. Off: Nook only says
// "Nook X est disponible", and "Mettre à jour" installs it.

@MainActor
final class MacUpdater: ObservableObject {
    static let shared = MacUpdater()

    enum Phase: Equatable {
        case idle
        /// Kept for the card; Nook no longer asks before looking at GitHub.
        case asking
        case available(MacUpdate.Release)
        case downloading(MacUpdate.Release, fraction: Double)
        case verifying(MacUpdate.Release)
        /// Downloaded and checked: installed when Nook quits, or now with "Relancer".
        case ready(MacUpdate.Release)
        case installing(MacUpdate.Release)
        case relaunching(MacUpdate.Release)
        /// Nook can't replace itself here (not in Applications, not writable, no signature): GitHub it is.
        case manual(MacUpdate.Release)
        case failed(MacUpdate.Release, String)
    }

    enum CheckResult: Equatable { case none, checking, upToDate, unreachable }

    @Published private(set) var phase: Phase = .idle {
        didSet { if busy != oldValue.isBusy { refreshHint() } }
    }
    /// For "Check now" in Settings.
    @Published private(set) var lastCheck: CheckResult = .none
    /// The newest release found, kept even after "Later" (the menu bar and Settings offer it).
    @Published private(set) var latest: MacUpdate.Release? = nil {
        didSet { refreshHint() }
    }
    /// A newer Nook waits: Mark is blue and a click opens the update first. Off for a day after Later.
    @Published private(set) var hintActive = false
    /// Settings: download and install on their own (on by default).
    @Published var automatic: Bool = MacUpdater.automaticSetting {
        didSet {
            Self.automaticSetting = automatic
            if automatic, let release = latest, case .available = phase { prepareInBackground(release) }
        }
    }

    // Not secrets: UserDefaults.
    static var automaticSetting: Bool {
        get { UserDefaults.standard.object(forKey: "nook.update.automatic") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "nook.update.automatic") }
    }
    /// Kept for older settings screens: Nook always looks at GitHub now.
    static var consent: Bool? { true }

    private var lastCheckDate: Date? {
        get { UserDefaults.standard.object(forKey: "updateLastCheck") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "updateLastCheck") }
    }
    private var snoozedVersion: String? {
        get { UserDefaults.standard.string(forKey: "updateSnoozedVersion") }
        set { UserDefaults.standard.set(newValue, forKey: "updateSnoozedVersion") }
    }
    private var snoozedAt: Date? {
        get { UserDefaults.standard.object(forKey: "updateSnoozedAt") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "updateSnoozedAt") }
    }
    private var laterVersion: String? {
        get { UserDefaults.standard.string(forKey: "updateLaterVersion") }
        set { UserDefaults.standard.set(newValue, forKey: "updateLaterVersion") }
    }
    private var laterAt: Date? {
        get { UserDefaults.standard.object(forKey: "updateLaterAt") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "updateLaterAt") }
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var busy: Bool { phase.isBusy }

    /// The checked new app, waiting next to this one until Nook quits.
    private var staged: (release: MacUpdate.Release, app: URL)?

    private func refreshHint() {
        let on = !busy && MacUpdate.showsHint(latest, current: Self.currentVersion, consent: true,
                                              laterVersion: laterVersion, laterAt: laterAt, now: Date())
        if hintActive != on { hintActive = on }
    }

    /// The island opens on the update while Mark is blue (a click, a hover, the keyboard).
    func prepareCard() {
        guard let release = latest, !busy else { return }
        switch phase {
        case .available, .ready, .manual: return
        default: phase = staged?.release == release ? .ready(release) : .available(release)
        }
    }

    private var timer: Timer?
    private var downloadTask: URLSessionDownloadTask?

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 900
        return URLSession(configuration: config, delegate: UpdateGitHubOnly(), delegateQueue: nil)
    }()

    // MARK: - Schedule

    /// At launch: a first look 30 s in, then every hour (a GitHub call only every 6 h).
    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.tick(launch: true) }
        timer?.invalidate()
        let t = Timer(timeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in MacUpdater.shared.tick() }
        }
        t.tolerance = 300
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick(launch: Bool = false) {
        refreshHint()   // a day after Later, Mark turns blue again
        if launch || MacUpdate.shouldCheck(last: lastCheckDate, now: Date()) { Task { await check(manual: false) } }
        else { announceIfFree() }
    }

    private var islandFree: Bool {
        let s = AppState.shared
        return s.pendingApproval == nil && s.pendingQuestion == nil && !(s.mode == .expanded && s.view != .update)
    }

    /// The old question card: any answer just closes it.
    func answer(_ yes: Bool) {
        phase = .idle
        NotificationCenter.default.post(name: .islandCollapse, object: nil)
    }

    // MARK: - Check

    func check(manual: Bool) async {
        guard !busy, lastCheck != .checking else { return }
        lastCheck = .checking
        var req = URLRequest(url: MacUpdate.releasesURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: req)
            lastCheckDate = Date()
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { lastCheck = .unreachable; return }
            guard let release = MacUpdate.latest(data), MacUpdate.isNewer(release.version, than: Self.currentVersion) else {
                latest = nil
                lastCheck = .upToDate
                if case .available = phase { phase = .idle }
                return
            }
            latest = release
            lastCheck = .none
            appendAppLog("nb.log", "[Update] \(release.version) is out (running \(Self.currentVersion))")
            if staged?.release == release {
                if manual { show(release) }
            } else if automatic, canInstall(release) {
                prepareInBackground(release, thenShow: manual)
            } else if manual {
                show(release)
            } else {
                announceIfFree()
            }
        } catch {
            lastCheck = .unreachable
        }
    }

    /// Mark says it once a day at most for a version, until it is installed; in between, the
    /// menu bar and Settings keep offering it.
    private func announceIfFree() {
        guard let release = latest, !busy, islandFree,
              MacUpdate.shouldAnnounce(release, current: Self.currentVersion, snoozedVersion: snoozedVersion,
                                       snoozedAt: snoozedAt, now: Date()) else { return }
        snoozedVersion = release.version
        snoozedAt = Date()
        show(release)
        NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.surprised)
        SoundEngine.shared.play("peek")
    }

    /// Opens the card on this release (menu bar, Settings, the timer).
    func show(_ release: MacUpdate.Release? = nil) {
        guard let release = release ?? latest else { return }
        if !busy { phase = staged?.release == release ? .ready(release) : .available(release) }
        NotificationCenter.default.post(name: .hookExpand, object: IslandView.update)
    }

    func later() {
        if let r = latest {
            snoozedVersion = r.version
            snoozedAt = Date()
            laterVersion = r.version
            laterAt = Date()
            refreshHint()
        }
        if !busy { phase = .idle }
        NotificationCenter.default.post(name: .islandCollapse, object: nil)
    }

    func openReleasePage() {
        let url = (phase.release ?? latest)?.pageURL
            ?? URL(string: "https://github.com/\(MacUpdate.owner)/\(MacUpdate.repo)/releases/latest")!
        NSWorkspace.shared.open(url)
    }

    func dismiss() {
        if !busy {
            if let s = staged { phase = .ready(s.release) } else { phase = latest.map { Phase.available($0) } ?? .idle }
        }
        NotificationCenter.default.post(name: .islandCollapse, object: nil)
    }

    // MARK: - Install

    /// Nook may replace itself: a signed release, an app in Applications that it can write.
    private func canInstall(_ release: MacUpdate.Release) -> Bool {
        let bundle = Bundle.main.bundleURL
        let fm = FileManager.default
        return release.signatureURL != nil
            && MacUpdate.canReplace(bundlePath: bundle.path, home: NSHomeDirectory())
            && fm.isWritableFile(atPath: bundle.deletingLastPathComponent().path)
            && fm.isWritableFile(atPath: bundle.path)
    }

    /// "Mettre à jour" (automatic off): download, check, install and restart now.
    func install() {
        guard let release = phase.release ?? latest else { return }
        if staged?.release == release { relaunchNow(); return }
        guard canInstall(release) else { phase = .manual(release); return }
        phase = .downloading(release, fraction: 0)
        Task {
            if await prepare(release) { relaunchNow() }
        }
    }

    /// Automatic: download and check without a word; the card says so once it is ready.
    private func prepareInBackground(_ release: MacUpdate.Release, thenShow: Bool = false) {
        guard !busy, canInstall(release) else { return }
        phase = .downloading(release, fraction: 0)
        Task {
            guard await prepare(release) else { return }
            if thenShow { show(release) } else { announceIfFree() }
        }
    }

    /// Downloads, checks the signature and the app, and keeps it next to this one. True when ready.
    private func prepare(_ release: MacUpdate.Release) async -> Bool {
        let bundle = Bundle.main.bundleURL
        do {
            discardStaged()
            guard let sigURL = release.signatureURL else { throw UpdateFailure(tr("Cette version n’est pas signée : Nook ne l’installe pas.")) }

            // 1. The signature, then the zip, from GitHub only.
            let (sigData, sigResponse) = try await session.data(from: sigURL)
            guard (sigResponse as? HTTPURLResponse)?.statusCode == 200, let signature = String(data: sigData, encoding: .utf8) else {
                throw UpdateFailure(String(localized: "update.error.download"))
            }
            let zip = try await download(release.zipURL, release: release)

            // 2. Signed with Nook's key, unzipped next to the app (same volume), then the app itself checked.
            phase = .verifying(release)
            let newApp = try await Task.detached { () throws -> URL in
                try Self.unpackAndVerify(zip: zip, signature: signature, next: bundle, version: release.version)
            }.value
            staged = (release, newApp)
            phase = .ready(release)
            appendAppLog("nb.log", "[Update] \(release.version) downloaded and checked; installs when Nook quits")
            return true
        } catch let failure as UpdateFailure {
            phase = .failed(release, failure.message)
            appendAppLog("nb.log", "[Update] refused: \(failure.message)")
        } catch {
            phase = .failed(release, String(localized: "update.error.download"))
            appendAppLog("nb.log", "[Update] failed: \(error.localizedDescription)")
        }
        return false
    }

    /// "Relancer": the checked version takes this one's place, and Nook opens again.
    func relaunchNow() {
        guard let s = staged else { return }
        phase = .installing(s.release)
        guard swapIn() else { return }
        phase = .relaunching(s.release)
        relaunch(Bundle.main.bundleURL, release: s.release)
    }

    /// Nook quits: a checked version waiting takes this one's place, for the next launch.
    func installOnQuit() {
        guard staged != nil else { return }
        _ = swapIn()
    }

    private func swapIn() -> Bool {
        guard let s = staged else { return false }
        let bundle = Bundle.main.bundleURL
        do {
            _ = try FileManager.default.replaceItemAt(bundle, withItemAt: s.app, backupItemName: nil,
                                                      options: [.usingNewMetadataOnly])
            try? FileManager.default.removeItem(at: s.app.deletingLastPathComponent())
            staged = nil
            appendAppLog("nb.log", "[Update] installed \(s.release.version)")
            return true
        } catch {
            phase = .failed(s.release, String(localized: "update.error.restart"))
            appendAppLog("nb.log", "[Update] could not install \(s.release.version): \(error.localizedDescription)")
            return false
        }
    }

    private func discardStaged() {
        if let s = staged { try? FileManager.default.removeItem(at: s.app.deletingLastPathComponent()) }
        staged = nil
    }

    private func download(_ url: URL, release: MacUpdate.Release) async throws -> URL {
        let progress = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, let task = self.downloadTask, case .downloading = self.phase else { continue }
                self.phase = .downloading(release, fraction: task.progress.fractionCompleted)
            }
        }
        defer { progress.cancel(); downloadTask = nil }
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
            let task = session.downloadTask(with: url) { tmp, response, error in
                if let error { cont.resume(throwing: error); return }
                guard let tmp, (response as? HTTPURLResponse)?.statusCode == 200 else {
                    cont.resume(throwing: UpdateFailure(String(localized: "update.error.download"))); return
                }
                // The temporary file goes away when this returns: keep it.
                let kept = FileManager.default.temporaryDirectory
                    .appendingPathComponent("nook-update-\(UUID().uuidString).zip")
                do { try FileManager.default.moveItem(at: tmp, to: kept); cont.resume(returning: kept) }
                catch { cont.resume(throwing: error) }
            }
            downloadTask = task
            task.resume()
        }
    }

    /// Checks the zip against the signature, unzips it with macOS's own ditto and checks the app.
    nonisolated private static func unpackAndVerify(zip: URL, signature: String, next bundle: URL, version: String) throws -> URL {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: zip) }

        // Signed with Nook's update key, byte for byte: a file changed on the way stops here.
        guard let data = try? Data(contentsOf: zip, options: .mappedIfSafe),
              MacUpdate.isSigned(data, signature: signature) else {
            throw UpdateFailure(tr("La signature ne correspond pas : la mise à jour a été refusée."))
        }

        let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: bundle, create: true)
        func fail(_ key: String.LocalizationValue) -> UpdateFailure {
            try? fm.removeItem(at: staging)
            return UpdateFailure(String(localized: key))
        }
        guard run("/usr/bin/ditto", ["-x", "-k", zip.path, staging.path]) else { throw fail("update.error.unzip") }
        guard let app = (try? fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil))?
            .first(where: { $0.pathExtension == "app" }) else { throw fail("update.error.unzip") }

        // The announced Nook, not another app or another version.
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
              MacUpdate.matches(infoPlist: info, version: version) else { throw fail("update.error.not-coucou") }

        // Its code signature intact, every architecture and nested binary.
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess else { throw fail("update.error.signature") }

        removexattr(app.path, "com.apple.quarantine", 0)
        return app
    }

    nonisolated private static func run(_ tool: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    /// A small shell waits for this Nook to quit, then opens the new one.
    private func relaunch(_ bundle: URL, release: MacUpdate.Release) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", bundle.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            // Already installed: the next launch is the new version.
            phase = .failed(release, String(localized: "update.error.restart"))
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { NSApp.terminate(nil) }
    }
}

extension MacUpdater.Phase {
    var isBusy: Bool {
        switch self {
        case .downloading, .verifying, .installing, .relaunching: return true
        default: return false
        }
    }

    var release: MacUpdate.Release? {
        switch self {
        case .available(let r), .downloading(let r, _), .verifying(let r), .ready(let r), .installing(let r),
             .relaunching(let r), .manual(let r), .failed(let r, _): return r
        case .idle, .asking: return nil
        }
    }
}

private struct UpdateFailure: Error, Sendable {
    let message: String
    init(_ m: String) { message = m }
}

/// The download follows GitHub's redirect to its asset storage, and nothing else.
private final class UpdateGitHubOnly: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(MacUpdate.allowedHost(request.url?.host) ? request : nil)
    }
}
#endif
