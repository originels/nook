import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Étagère: files dropped on the notch wait there, to be dragged somewhere else later (another
// folder, a mail, a chat). Nothing is copied or moved: the shelf keeps the files' paths, and a
// file that was deleted or moved meanwhile leaves the shelf by itself.

struct ShelfItem: Codable, Equatable, Identifiable, Hashable {
    var path: String
    var added: Date
    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
    var name: String { url.lastPathComponent }
}

@MainActor
final class ShelfStore: ObservableObject {
    static let shared = ShelfStore()

    @Published private(set) var items: [ShelfItem] = [] {
        didSet { if items != oldValue { save() } }
    }
    /// Open the notch on the shelf when files are dragged over it.
    @Published var opensOnDrag: Bool = UserDefaults.standard.object(forKey: "nook.shelf.opensOnDrag") as? Bool ?? true {
        didSet { UserDefaults.standard.set(opensOnDrag, forKey: "nook.shelf.opensOnDrag") }
    }

    private static let key = "nook.shelf.v1"
    static let limit = 50

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([ShelfItem].self, from: data) {
            items = saved
        }
        prune()
    }

    /// Whether the shelf takes files dropped on the notch.
    var isActive: Bool { PluginRegistry.shared.isInstalled("shelf") }

    func add(_ urls: [URL]) {
        let now = Date()
        for url in urls where url.isFileURL {
            let path = url.standardizedFileURL.path
            items.removeAll { $0.path == path }
            items.insert(ShelfItem(path: path, added: now), at: 0)
        }
        if items.count > Self.limit { items = Array(items.prefix(Self.limit)) }
    }

    func remove(_ item: ShelfItem) { items.removeAll { $0.id == item.id } }

    func clear() { items.removeAll() }

    /// Files that are no longer where they were leave the shelf.
    func prune() {
        let fm = FileManager.default
        let kept = items.filter { fm.fileExists(atPath: $0.path) }
        if kept.count != items.count { items = kept }
    }

    func open(_ item: ShelfItem) { NSWorkspace.shared.open(item.url) }

    func reveal(_ items: [ShelfItem]) { NSWorkspace.shared.activateFileViewerSelecting(items.map(\.url)) }

    func icon(_ item: ShelfItem) -> NSImage { NSWorkspace.shared.icon(forFile: item.path) }

    var totalSize: Int64 {
        items.reduce(0) { sum, item in
            sum + Int64((try? item.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    /// Files dropped on the notch: on the shelf, and the notch shows it.
    func take(_ urls: [URL], state: AppState) {
        add(urls)
        state.fileDragOver = false
        state.lastActivity = .now
        SoundEngine.shared.play("send")
        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) { state.view = .shelf }
    }
}
