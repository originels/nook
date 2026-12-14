import AppKit
import SwiftUI

struct ActivityFeedView: View {
    @ObservedObject private var feed = ActivityFeedManager.shared
    @State private var selectedSource: ActivitySource? = nil
    @State private var searchText: String = ""

    private var filteredEvents: [ActivityEvent] {
        feed.events.filter { event in
            if let selectedSource, event.source != selectedSource {
                return false
            }
            if !searchText.isEmpty {
                let q = searchText.lowercased()
                return event.title.lowercased().contains(q)
                    || event.message.lowercased().contains(q)
            }
            return true
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(tr("Activité"))
                    .font(.system(size: 14, weight: .bold))

                if feed.unreadCount > 0 {
                    Text("\(feed.unreadCount)")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.25))
                        .clipShape(Capsule())
                }

                Spacer()

                if feed.unreadCount > 0 {
                    Button(tr("Tout lu")) {
                        feed.markAllRead()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                }

                Button(action: { feed.clear() }) {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help(tr("Vider le flux"))
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)

            HStack(spacing: 6) {
                TextField(tr("Filtrer les événements…"), text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        FilterChip(label: tr("Tout"), active: selectedSource == nil) {
                            selectedSource = nil
                        }
                        ForEach([ActivitySource.terminal, .agent, .system], id: \.self) { src in
                            FilterChip(label: src.label, active: selectedSource == src) {
                                selectedSource = (selectedSource == src) ? nil : src
                            }
                        }
                    }
                }
                .frame(maxWidth: 260)
            }
            .padding(.horizontal, 14)

            ScrollView {
                LazyVStack(spacing: 6) {
                    if filteredEvents.isEmpty {
                        Text(tr("Aucun événement enregistré."))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .padding(.vertical, 24)
                    } else {
                        ForEach(filteredEvents) { event in
                            HStack(alignment: .top, spacing: 10) {
                                Circle()
                                    .fill(Color(hex: event.colorHex).opacity(0.22))
                                    .frame(width: 24, height: 24)
                                    .overlay(
                                        Image(systemName: event.icon)
                                            .font(.system(size: 11))
                                            .foregroundColor(Color(hex: event.colorHex))
                                    )

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(event.title)
                                            .font(.system(size: 11, weight: .semibold))
                                        if event.isUnread {
                                            Circle()
                                                .fill(Color.accentColor)
                                                .frame(width: 5, height: 5)
                                        }
                                        Spacer()
                                        Text(relativeTime(event.timestamp))
                                            .font(.system(size: 10))
                                            .foregroundColor(.secondary)
                                    }

                                    Text(event.message)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(.white.opacity(0.85))
                                        .lineLimit(2)
                                        .textSelection(.enabled)
                                }

                                Button(action: {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(event.message, forType: .string)
                                }) {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 10))
                                        .foregroundColor(.secondary)
                                        .padding(4)
                                }
                                .buttonStyle(.plain)
                                .help(tr("Copier"))
                            }
                            .padding(8)
                            .background(Color.white.opacity(event.isUnread ? 0.08 : 0.04))
                            .cornerRadius(8)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            feed.markAllRead()
        }
    }

    private func relativeTime(_ date: Date) -> String {
        let diff = Int(Date().timeIntervalSince(date))
        if diff < 60 { return "maintenant" }
        if diff < 3600 { return "\(diff / 60)m" }
        if diff < 86400 { return "\(diff / 3600)h" }
        return tr("%1$@j", diff / 86400)
    }
}

private struct FilterChip: View {
    let label: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(active ? Color.white.opacity(0.2) : Color.white.opacity(0.06))
                .foregroundColor(active ? .white : .secondary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
