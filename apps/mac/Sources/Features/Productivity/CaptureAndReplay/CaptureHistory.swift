#if !APPSTORE
import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Every screenshot Coucou took — ⌘⇧S (a part of the screen) and ⌘⇧2 (the whole screen), and the
/// annotated ones — kept 30 days on the Mac, in Coucou's folder, and shown in Memory → Screenshots.
/// They never leave the Mac unless you paste one somewhere or ask Claude about it.
@MainActor
final class CaptureHistory: ObservableObject {
    static let shared = CaptureHistory()
    /// How long a screenshot stays.
    static let keepDays = 30
    private static let folderKey = "mark.capture.screenshotsDirectory"

    /// Default ~/Library/Application Support/Coucou/Captures
    static var defaultFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Coucou/Captures", isDirectory: true)
    }

    /// Active folder for all screenshots (QuickScreenshot, ScreenCapture, ScreenshotOverlay).
    static var folder: URL {
        let custom = UserDefaults.standard.string(forKey: folderKey) ?? ""
        return MarkFolderPicker.resolvedDirectory(customPath: custom, defaultURL: defaultFolder)
    }

    enum Kind { case zone, screen, annotated }

    struct Item: Identifiable, Hashable {
        let url: URL
        let date: Date
        let kind: Kind
        var id: URL { url }
    }

    @Published private(set) var items: [Item] = []
    @Published var customFolderPath: String = {
        UserDefaults.standard.string(forKey: folderKey) ?? ""
    }() {
        didSet {
            UserDefaults.standard.set(customFolderPath, forKey: Self.folderKey)
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            reload()
        }
    }

    var isCustomFolder: Bool { !customFolderPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var displayFolderPath: String { MarkFolderPicker.friendlyPath(for: Self.folder) }

    private init() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        bringOldOnes()
        reload()
    }

    func chooseFolder() {
        if let path = MarkFolderPicker.chooseDirectory(current: Self.folder, message: tr("Choisissez le dossier où enregistrer vos captures d’écran (Screen).")) {
            customFolderPath = path
        }
    }

    func resetFolder() {
        customFolderPath = ""
    }

    /// The new file name of a capture, in the history's folder.
    static func file(_ prefix: String, at date: Date = Date()) -> URL {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return folder.appendingPathComponent("\(prefix) \(f.string(from: date)).png")
    }

    /// A capture was saved: the old ones go, the page shows it.
    func added(keeping: Set<URL> = []) {
        prune(keeping: keeping)
        reload()
    }

    func reload() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.creationDateKey],
                                                 options: [.skipsHiddenFiles])) ?? []
        items = files.filter { $0.pathExtension.lowercased() == "png" }.map { url in
            let name = url.deletingPathExtension().lastPathComponent
            let kind: Kind = (name.hasSuffix(" annotated") || name.hasPrefix("Annotation ") || name.hasPrefix("Nook-Capture-") || name.hasPrefix("Mark-Capture-"))
                ? .annotated
                : (name.hasPrefix("Screenshot ") ? .screen : .zone)
            let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return Item(url: url, date: date, kind: kind)
        }.sorted { $0.date > $1.date }
    }

    /// Older than 30 days in the default internal folder: to the Trash.
    /// Never auto-deletes files inside a user-chosen custom folder.
    private func prune(keeping: Set<URL>) {
        guard !isCustomFolder else { return }
        let limit = Date().addingTimeInterval(-Double(Self.keepDays) * 86_400)
        for item in items where item.date < limit && !keeping.contains(item.url) {
            try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
        }
    }

    /// The captures earlier versions kept in the temporary folder come along once.
    private func bringOldOnes() {
        let fm = FileManager.default
        let old = fm.temporaryDirectory.appendingPathComponent("CoucouCaptures", isDirectory: true)
        guard let files = try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil) else { return }
        for f in files where f.pathExtension.lowercased() == "png" {
            let to = Self.folder.appendingPathComponent(f.lastPathComponent)
            if !fm.fileExists(atPath: to.path) { try? fm.moveItem(at: f, to: to) }
        }
    }

    // MARK: - What you can do with one

    func open(_ item: Item) { NSWorkspace.shared.open(item.url) }

    func reveal(_ item: Item) { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }

    func revealFolder() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Self.folder)
    }

    /// On the clipboard, as an image and as a file: ⌘V pastes it in a chat, a mail or a folder.
    func copy(_ item: Item) {
        guard let png = try? Data(contentsOf: item.url) else { return }
        let board = NSPasteboard.general
        board.clearContents()
        let entry = NSPasteboardItem()
        entry.setData(png, forType: .png)
        if let tiff = NSImage(data: png)?.tiffRepresentation { entry.setData(tiff, forType: .tiff) }
        entry.setString(item.url.absoluteString, forType: .fileURL)
        board.writeObjects([entry])
    }

    /// To the Trash, where it can still be put back.
    func delete(_ item: Item) {
        try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
        reload()
    }

    // MARK: - Thumbnails

    private let thumbs = NSCache<NSURL, NSImage>()

    /// A decoded picture, handed from the background back to the page (it isn't changed after).
    private struct Decoded: @unchecked Sendable { let image: CGImage }

    /// A small copy of the picture (made once, off the main thread).
    func thumbnail(_ url: URL) async -> NSImage? {
        if let cached = thumbs.object(forKey: url as NSURL) { return cached }
        let made = await Task.detached(priority: .utility) { () -> Decoded? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceThumbnailMaxPixelSize: 640,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                  ] as CFDictionary) else { return nil }
            return Decoded(image: cg)
        }.value
        guard let cg = made?.image else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        thumbs.setObject(image, forKey: url as NSURL)
        return image
    }
}

// MARK: - Memory → Screenshots

#endif
