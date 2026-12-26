import AppKit
import Combine
import Carbon
import CryptoKit
import Foundation
import LocalAuthentication
import SwiftUI

enum ClipboardItemKind: String, Codable, CaseIterable {
    case text
    case image
    case file
    case link
    case color

    var label: String {
        switch self {
        case .text:  return "Texte"
        case .image: return tr("Images")
        case .file:  return tr("Fichiers")
        case .link:  return tr("Liens")
        case .color: return tr("Couleurs")
        }
    }

    var icon: String {
        switch self {
        case .text:  return "doc.text"
        case .image: return "photo"
        case .file:  return "folder"
        case .link:  return "link"
        case .color: return "paintpalette"
        }
    }
}

struct ClipboardItem: Identifiable, Codable, Equatable {
    let id: UUID
    let kind: ClipboardItemKind
    let text: String?
    let imageFilename: String?
    let imageWidth: Int?
    let imageHeight: Int?
    let imageHash: String?
    let filePaths: [String]?
    let sourceAppName: String?
    var timestamp: Date
    var isPinned: Bool

    init(
        id: UUID = UUID(),
        kind: ClipboardItemKind,
        text: String? = nil,
        imageFilename: String? = nil,
        imageWidth: Int? = nil,
        imageHeight: Int? = nil,
        imageHash: String? = nil,
        filePaths: [String]? = nil,
        sourceAppName: String? = nil,
        timestamp: Date = Date(),
        isPinned: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.imageFilename = imageFilename
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.imageHash = imageHash
        self.filePaths = filePaths
        self.sourceAppName = sourceAppName
        self.timestamp = timestamp
        self.isPinned = isPinned
    }

    var displaySummary: String {
        switch kind {
        case .text, .link, .color:
            return text ?? ""
        case .image:
            if let w = imageWidth, let h = imageHeight {
                return "Image \(w)×\(h) px"
            }
            return tr("Image copiée")
        case .file:
            guard let paths = filePaths, !paths.isEmpty else { return tr("Fichier") }
            if paths.count == 1 {
                return URL(fileURLWithPath: paths[0]).lastPathComponent
            }
            let first = URL(fileURLWithPath: paths[0]).lastPathComponent
            return "\(first) (+\(paths.count - 1))"
        }
    }

    var plainTextRepresentation: String? {
        switch kind {
        case .text, .link, .color:
            return text
        case .file:
            return filePaths?.joined(separator: "\n")
        case .image:
            return nil
        }
    }
}

@MainActor
final class ClipboardManager: ObservableObject {
    static let shared = ClipboardManager()

    @Published private(set) var history: [ClipboardItem] = []

    // MARK: - Lock & Touch ID / Mac Password protection
    @Published var lockEnabled: Bool = UserDefaults.standard.object(forKey: ClipboardManager.lockEnabledKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(lockEnabled, forKey: Self.lockEnabledKey)
            authError = nil
            if lockEnabled {
                isUnlocked = false
            } else {
                lastActivity = Date()
            }
        }
    }
    @Published private(set) var isUnlocked: Bool = false
    @Published private(set) var isAuthenticating: Bool = false
    @Published private(set) var authError: String? = nil
    @Published private(set) var biometricAvailable: Bool = false
    @Published private(set) var deviceAuthAvailable: Bool = true
    @Published private(set) var sharedAutoLockMinutes: Int = UserDefaults.standard.object(forKey: ClipboardManager.keepassAutoLockKey) as? Int ?? 15

    var isLocked: Bool { lockEnabled && !isUnlocked && !Self.demo }
    /// Filming the README: made-up items, the real history is neither read nor written.
    private static let demo = UserDefaults.standard.bool(forKey: "nook.demo")
    var autoLockLabel: String { sharedAutoLockMinutes > 0 ? "\(sharedAutoLockMinutes) min" : tr("Jamais") }

    private var timer: Timer?
    private var pluginWatch: AnyCancellable?

    /// Starts or stops watching the pasteboard with the Presse-papier plugin.
    /// Removed: no timer at all, nothing is captured.
    private func followPlugin() {
        let installed = PluginRegistry.shared.isInstalled("clip")
        if installed, timer == nil {
            checkPasteboard(forceInitial: true)
            timer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.checkPasteboard()
                }
            }
            if let timer {
                RunLoop.main.add(timer, forMode: .common)
            }
        } else if !installed {
            timer?.invalidate()
            timer = nil
        }
    }
    private var autoLockTimer: Timer?
    private var defaultsObserver: NSObjectProtocol?
    private var authContext: LAContext?
    private var lastActivity: Date = .distantPast
    private var lastCount: Int = 0
    private var clearSecretWork: DispatchWorkItem?
    private let maxUnpinnedItems = 150
    private let thumbnailCache = NSCache<NSString, NSImage>()

    private static let lockEnabledKey = "mark.clipboard.lockEnabled"
    private static let keepassAutoLockKey = "keepass-autolock-min"
    private static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    private static let autoGeneratedType = NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType")

    private var baseDir: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nook/clipboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support
    }

    private var imagesDir: URL {
        let dir = baseDir.appendingPathComponent("images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var historyFileURL: URL {
        baseDir.appendingPathComponent("history.json")
    }

    private init() {
        if Self.demo {
            let now = Date()
            history = [
                ClipboardItem(kind: .text, text: "git commit -m \"Say hello from the notch\"", sourceAppName: "Terminal", timestamp: now.addingTimeInterval(-40)),
                ClipboardItem(kind: .link, text: "https://originels.github.io/nook", sourceAppName: "Safari", timestamp: now.addingTimeInterval(-180)),
                ClipboardItem(kind: .color, text: "#F5A623", sourceAppName: "Figma", timestamp: now.addingTimeInterval(-420)),
                ClipboardItem(kind: .text, text: "Meeting moved to 3 pm, see you there!", sourceAppName: "Notes", timestamp: now.addingTimeInterval(-900), isPinned: true),
                ClipboardItem(kind: .text, text: "struct Greeting: View { var body: some View { Text(\"Hello\") } }", sourceAppName: "Xcode", timestamp: now.addingTimeInterval(-1500)),
            ]
            return
        }
        loadHistory()
        refreshAuthAvailability()
        // The Presse-papier plugin: watch the pasteboard only while it is installed.
        followPlugin()
        pluginWatch = PluginRegistry.shared.$stored
            .map { $0.installed.contains("clip") }
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.followPlugin() }
        startAutoLockTimer()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let minutes = UserDefaults.standard.object(forKey: Self.keepassAutoLockKey) as? Int ?? 15
                if self.sharedAutoLockMinutes != minutes {
                    self.sharedAutoLockMinutes = minutes
                }
            }
        }
    }

    // MARK: - Lock / Touch ID / Mac Password Unlock

    func refreshAuthAvailability() {
        let ctx = LAContext()
        var bioErr: NSError?
        biometricAvailable = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &bioErr)
        var devErr: NSError?
        deviceAuthAvailable = ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &devErr)
    }

    func markActivity() {
        guard lockEnabled, isUnlocked else { return }
        lastActivity = Date()
    }

    func setAutoLockMinutes(_ minutes: Int) {
        UserDefaults.standard.set(minutes, forKey: Self.keepassAutoLockKey)
        sharedAutoLockMinutes = minutes
        KeePassManager.shared.autoLockMinutes = minutes
    }

    func unlockWithSystemAuth() {
        guard lockEnabled, !isUnlocked, !isAuthenticating else { return }
        refreshAuthAvailability()

        let ctx = LAContext()
        ctx.localizedCancelTitle = tr("Annuler")
        ctx.localizedFallbackTitle = tr("Mot de passe du Mac")

        var checkErr: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &checkErr) else {
            authError = checkErr?.localizedDescription ?? tr("Authentification macOS indisponible.")
            return
        }

        authContext = ctx
        authError = nil
        isAuthenticating = true

        ctx.evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: tr("déverrouiller l’historique du presse-papier")
        ) { [weak self] success, evalErr in
            Task { @MainActor in
                guard let self else { return }
                self.isAuthenticating = false
                self.authContext = nil
                if success {
                    self.isUnlocked = true
                    self.lastActivity = Date()
                    self.authError = nil
                } else if let nsErr = evalErr as NSError? {
                    let code = LAError.Code(rawValue: nsErr.code)
                    if code == .userCancel || code == .appCancel || code == .systemCancel {
                        self.authError = nil
                    } else {
                        self.authError = nsErr.localizedDescription
                    }
                }
            }
        }
    }

    #if !APPSTORE
    func unlockWithFace() {
        guard lockEnabled, !isUnlocked else { return }
        FaceUnlockManager.shared.verify { [weak self] ok in
            guard let self, ok else { return }
            self.isUnlocked = true
            self.lastActivity = Date()
            self.authError = nil
        }
    }
    #endif

    func lock() {
        authContext?.invalidate()
        authContext = nil
        isAuthenticating = false
        isUnlocked = false
        authError = nil
    }

    private func startAutoLockTimer() {
        autoLockTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.lockEnabled, self.isUnlocked, self.sharedAutoLockMinutes > 0 else { return }
                if Date().timeIntervalSince(self.lastActivity) > Double(self.sharedAutoLockMinutes * 60) {
                    self.lock()
                }
            }
        }
        if let autoLockTimer {
            RunLoop.main.add(autoLockTimer, forMode: .common)
        }
    }

    // MARK: - Pasteboard polling

    private func checkPasteboard(forceInitial: Bool = false) {
        let board = NSPasteboard.general
        guard forceInitial || board.changeCount != lastCount else { return }
        lastCount = board.changeCount

        // Never capture concealed, transient, or password-manager entries
        let types = Set(board.types ?? [])
        if types.contains(Self.concealedType)
            || types.contains(Self.transientType)
            || types.contains(Self.autoGeneratedType) {
            return
        }

        let sourceApp = NSWorkspace.shared.frontmostApplication?.localizedName

        // Files and images are a feature of the plugin that can be turned off.
        let keepsFilesAndImages = PluginRegistry.shared.isOn("clip", "images")

        // 1. Check copied files/folders first (Finder copies include icon TIFF + filename string)
        if keepsFilesAndImages, let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            let paths = urls.map { $0.path }
            let item = ClipboardItem(
                kind: .file,
                filePaths: paths,
                sourceAppName: sourceApp
            )
            insertOrPromote(item)
            return
        }

        // 2. Check image data (.png / .tiff / NSImage)
        if keepsFilesAndImages, let imgData = extractImagePNGData(from: board) {
            let hash = sha256Hex(imgData.pngData)
            if let existingIdx = history.firstIndex(where: { $0.kind == .image && $0.imageHash == hash }) {
                promoteExisting(at: existingIdx)
                return
            }

            let id = UUID()
            let filename = "\(id.uuidString).png"
            let destURL = imagesDir.appendingPathComponent(filename)
            do {
                try imgData.pngData.write(to: destURL, options: .atomic)
                let item = ClipboardItem(
                    id: id,
                    kind: .image,
                    imageFilename: filename,
                    imageWidth: imgData.width,
                    imageHeight: imgData.height,
                    imageHash: hash,
                    sourceAppName: sourceApp
                )
                insertOrPromote(item)
            } catch {
                // Ignore disk write failure
            }
            return
        }

        // 3. Check string (text / link / hex color)
        if let rawText = board.string(forType: .string) {
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }

            let kind = classifyText(trimmed)
            let storedText = (kind == .link || kind == .color) ? trimmed : rawText
            let item = ClipboardItem(
                kind: kind,
                text: storedText,
                sourceAppName: sourceApp
            )
            insertOrPromote(item)
        }
    }

    // MARK: - Classification & Helpers

    private func classifyText(_ trimmed: String) -> ClipboardItemKind {
        // Hex color (#RGB, #RRGGBB, #RRGGBBAA)
        if trimmed.range(of: "^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$", options: .regularExpression) != nil {
            return .color
        }
        // Single-line HTTP(S) URL
        if !trimmed.contains(where: \.isNewline),
           let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           url.host != nil {
            return .link
        }
        return .text
    }

    private func extractImagePNGData(from board: NSPasteboard) -> (pngData: Data, width: Int, height: Int)? {
        if let png = board.data(forType: .png),
           let rep = NSBitmapImageRep(data: png),
           rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return (png, rep.pixelsWide, rep.pixelsHigh)
        }
        if let tiff = board.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           rep.pixelsWide > 0, rep.pixelsHigh > 0,
           let png = rep.representation(using: .png, properties: [:]) {
            return (png, rep.pixelsWide, rep.pixelsHigh)
        }
        if let img = NSImage(pasteboard: board),
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           rep.pixelsWide > 0, rep.pixelsHigh > 0,
           let png = rep.representation(using: .png, properties: [:]) {
            return (png, rep.pixelsWide, rep.pixelsHigh)
        }
        return nil
    }

    private func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - History management

    private func insertOrPromote(_ item: ClipboardItem) {
        if let idx = history.firstIndex(where: { isDuplicate($0, item) }) {
            promoteExisting(at: idx, sourceAppName: item.sourceAppName)
            return
        }
        history.insert(item, at: 0)
        trimAndSort()
        saveHistory()
    }

    private func promoteExisting(at index: Int, sourceAppName: String? = nil) {
        var existing = history.remove(at: index)
        existing.timestamp = Date()
        history.insert(existing, at: 0)
        trimAndSort()
        saveHistory()
    }

    private func isDuplicate(_ a: ClipboardItem, _ b: ClipboardItem) -> Bool {
        guard a.kind == b.kind else { return false }
        switch a.kind {
        case .text, .link, .color:
            return a.text == b.text
        case .file:
            return a.filePaths == b.filePaths
        case .image:
            return a.imageHash != nil && a.imageHash == b.imageHash
        }
    }

    private func trimAndSort() {
        let pinned = history.filter(\.isPinned)
        var unpinned = history.filter { !$0.isPinned }
        if unpinned.count > maxUnpinnedItems {
            let removed = unpinned.suffix(from: maxUnpinnedItems)
            for item in removed {
                removeImageFile(for: item)
            }
            unpinned = Array(unpinned.prefix(maxUnpinnedItems))
        }
        history = pinned + unpinned
    }

    func togglePin(id: UUID) {
        guard !isLocked else { return }
        markActivity()
        guard let idx = history.firstIndex(where: { $0.id == id }) else { return }
        history[idx].isPinned.toggle()
        // Keep pinned items grouped at the top
        let pinned = history.filter(\.isPinned).sorted { $0.timestamp > $1.timestamp }
        let unpinned = history.filter { !$0.isPinned }.sorted { $0.timestamp > $1.timestamp }
        history = pinned + unpinned
        saveHistory()
    }

    func remove(id: UUID) {
        guard !isLocked else { return }
        markActivity()
        if let idx = history.firstIndex(where: { $0.id == id }) {
            removeImageFile(for: history[idx])
            history.remove(at: idx)
            saveHistory()
        }
    }

    func clear(includePinned: Bool = false) {
        guard !isLocked else { return }
        markActivity()
        if includePinned {
            for item in history { removeImageFile(for: item) }
            history.removeAll()
        } else {
            for item in history where !item.isPinned { removeImageFile(for: item) }
            history.removeAll { !$0.isPinned }
        }
        saveHistory()
    }

    // MARK: - Image access

    func imageURL(for item: ClipboardItem) -> URL? {
        guard let filename = item.imageFilename else { return nil }
        let url = imagesDir.appendingPathComponent(filename)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func image(for item: ClipboardItem) -> NSImage? {
        guard let filename = item.imageFilename else { return nil }
        if let cached = thumbnailCache.object(forKey: filename as NSString) {
            return cached
        }
        guard let url = imageURL(for: item),
              let img = NSImage(contentsOf: url) else { return nil }
        thumbnailCache.setObject(img, forKey: filename as NSString)
        return img
    }

    private func removeImageFile(for item: ClipboardItem) {
        guard let filename = item.imageFilename else { return }
        thumbnailCache.removeObject(forKey: filename as NSString)
        try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(filename))
    }

    // MARK: - Copy / Paste / Secrets

    func copyToPasteboard(_ item: ClipboardItem, plainText: Bool = false) {
        guard !isLocked else { return }
        markActivity()
        let board = NSPasteboard.general
        board.clearContents()

        switch item.kind {
        case .text, .link, .color:
            if let text = item.text {
                board.setString(text, forType: .string)
            }
        case .file:
            if plainText {
                if let text = item.plainTextRepresentation {
                    board.setString(text, forType: .string)
                }
            } else if let paths = item.filePaths {
                let urls = paths.map { URL(fileURLWithPath: $0) as NSURL }
                board.writeObjects(urls)
            }
        case .image:
            if let img = image(for: item) {
                if let url = imageURL(for: item), let pngData = try? Data(contentsOf: url) {
                    board.declareTypes([.png, .tiff], owner: nil)
                    board.setData(pngData, forType: .png)
                    if let tiff = img.tiffRepresentation {
                        board.setData(tiff, forType: .tiff)
                    }
                } else {
                    board.writeObjects([img])
                }
            }
        }

        lastCount = board.changeCount
    }

    func copyToPasteboard(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
        lastCount = board.changeCount
    }

    /// Copies a secret (e.g. KeePass password) without recording it in history and auto-clears it.
    func copyConcealedSecret(_ secret: String, autoClearAfter seconds: TimeInterval = 30) {
        clearSecretWork?.cancel()
        let board = NSPasteboard.general
        board.clearContents()
        board.declareTypes([.string, Self.concealedType, Self.transientType], owner: nil)
        board.setString(secret, forType: .string)
        board.setData(Data(), forType: Self.concealedType)
        board.setData(Data(), forType: Self.transientType)

        let secretChangeCount = board.changeCount
        lastCount = secretChangeCount

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let b = NSPasteboard.general
                if b.changeCount == secretChangeCount {
                    b.clearContents()
                    self.lastCount = b.changeCount
                }
            }
        }
        clearSecretWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Copies the item, returns focus to the previous external app, and simulates Cmd+V.
    func pasteDirectly(_ item: ClipboardItem, plainText: Bool = false) {
        guard !isLocked else { return }
        markActivity()
        copyToPasteboard(item, plainText: plainText)

        let targetApp = AppState.shared.lastExternalApp
        if AppState.shared.mode == .expanded && !AppState.shared.isPinned {
            NotificationCenter.default.post(name: .islandCollapse, object: nil)
        }

        targetApp?.activate()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            Self.simulateCmdV()
        }
    }

    nonisolated private static func simulateCmdV() {
        guard AXIsProcessTrusted() else { return }
        guard let src = CGEventSource(stateID: .hidSystemState) else { return }
        let vKeyCode: CGKeyCode = CGKeyCode(kVK_ANSI_V)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: vKeyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: vKeyCode, keyDown: false) else {
            return
        }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    // MARK: - Persistence

    private func loadHistory() {
        guard let data = try? Data(contentsOf: historyFileURL),
              let decoded = try? JSONDecoder().decode([ClipboardItem].self, from: data) else {
            return
        }
        // Filter out image items whose file no longer exists
        history = decoded.filter { item in
            if item.kind == .image {
                return imageURL(for: item) != nil
            }
            return true
        }
    }

    private func saveHistory() {
        guard !Self.demo else { return }
        guard let data = try? JSONEncoder().encode(history) else { return }
        try? data.write(to: historyFileURL, options: .atomic)
    }
}
