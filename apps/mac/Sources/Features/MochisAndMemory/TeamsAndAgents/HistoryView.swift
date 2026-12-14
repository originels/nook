import SwiftUI

struct HistoryView: View {
    @StateObject private var history = HistoryPoller.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(tr("Historique IA"))
                    .font(.system(size: 14, weight: .bold))
                Spacer()
                Button(action: { history.loadHistory() }) {
                    Image(systemName: "arrow.clockwise")
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)

            ScrollView {
                VStack(spacing: 8) {
                    if history.conversations.isEmpty {
                        Text(tr("Aucune conversation trouvée."))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .padding()
                    } else {
                        ForEach(history.conversations) { conv in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(conv.name)
                                        .font(.system(size: 13, weight: .medium))
                                    Text("\(conv.aiName) • \(timeAgo(from: conv.date))")
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Button(tr("Ouvrir")) {
                                    let url = URL(fileURLWithPath: conv.path)
                                    NSWorkspace.shared.activateFileViewerSelecting([url])
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.white.opacity(0.1))
                                .cornerRadius(4)
                            }
                            .padding(8)
                            .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
                            .cornerRadius(8)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .frame(maxHeight: 250)
        }
    }

    private func timeAgo(from date: Date) -> String {
        let diff = Int(Date().timeIntervalSince(date))
        if diff < 60 { return tr("à l'instant") }
        if diff < 3600 { return "\(diff / 60)m" }
        if diff < 86400 { return "\(diff / 3600)h" }
        return tr("%1$@j", diff / 86400)
    }
}
