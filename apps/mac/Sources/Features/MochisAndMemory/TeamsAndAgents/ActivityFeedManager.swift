import Foundation
import SwiftUI

enum ActivitySource: String, Codable, CaseIterable {
    case terminal
    case ssh
    case github
    case agent
    case system

    var label: String {
        switch self {
        case .terminal: return "Terminal"
        case .ssh:      return "SSH"
        case .github:   return "GitHub"
        case .agent:    return "Agents"
        case .system:   return tr("Système")
        }
    }
}

struct ActivityEvent: Identifiable, Codable, Equatable {
    let id: UUID
    let source: ActivitySource
    let title: String
    let message: String
    let icon: String
    let colorHex: String
    let timestamp: Date
    var isUnread: Bool

    init(
        id: UUID = UUID(),
        source: ActivitySource,
        title: String,
        message: String,
        icon: String,
        colorHex: String,
        timestamp: Date = Date(),
        isUnread: Bool = true
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.message = message
        self.icon = icon
        self.colorHex = colorHex
        self.timestamp = timestamp
        self.isUnread = isUnread
    }
}

@MainActor
final class ActivityFeedManager: ObservableObject {
    static let shared = ActivityFeedManager()

    @Published private(set) var events: [ActivityEvent] = []
    @Published private(set) var unreadCount: Int = 0

    private let maxEvents = 120
    private var fileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nook", isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support.appendingPathComponent("activity_feed.json")
    }

    private init() {
        load()
    }

    func record(
        source: ActivitySource,
        title: String,
        message: String,
        icon: String = "bell.fill",
        colorHex: String = "#FFFFFF",
        markUnread: Bool = true
    ) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let item = ActivityEvent(
            source: source,
            title: title,
            message: trimmed,
            icon: icon,
            colorHex: colorHex,
            timestamp: Date(),
            isUnread: markUnread
        )
        events.insert(item, at: 0)
        if events.count > maxEvents {
            events.removeLast(events.count - maxEvents)
        }
        recountUnread()
        save()
    }

    func markAllRead() {
        var changed = false
        for idx in events.indices where events[idx].isUnread {
            events[idx].isUnread = false
            changed = true
        }
        if changed {
            recountUnread()
            save()
        }
    }

    func remove(id: UUID) {
        events.removeAll { $0.id == id }
        recountUnread()
        save()
    }

    func clear() {
        events.removeAll()
        recountUnread()
        save()
    }

    private func recountUnread() {
        unreadCount = events.reduce(0) { $0 + ($1.isUnread ? 1 : 0) }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([ActivityEvent].self, from: data) else { return }
        events = decoded
        recountUnread()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(events) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
