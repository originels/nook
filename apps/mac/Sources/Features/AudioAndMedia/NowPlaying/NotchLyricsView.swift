import Foundation
import SwiftUI

struct NotchLyricLine: Identifiable, Equatable {
    let id: Int
    let time: Double?
    let text: String
}

@MainActor
final class NotchLyricsManager: ObservableObject {
    static let shared = NotchLyricsManager()

    @Published var isEnabledForCurrentTrack: Bool = false
    @Published private(set) var lines: [NotchLyricLine] = []
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var notFound: Bool = false

    private var currentTrackKey: String = ""
    private var fetchTask: Task<Void, Never>?

    private init() {}

    func syncTrack(title: String, artist: String) {
        let key = "\(title)|\(artist)"
        guard key != currentTrackKey else { return }
        currentTrackKey = key
        isEnabledForCurrentTrack = false
        lines = []
        notFound = false
        isLoading = false
        fetchTask?.cancel()
        fetchTask = nil
    }

    /// Looks for the words of the track on screen, so that the button knows whether there are any.
    func prepare(title: String, artist: String) {
        syncTrack(title: title, artist: artist)
        if lines.isEmpty && !isLoading && !notFound { fetchLyrics(title: title, artist: artist) }
    }

    func toggle(title: String, artist: String) {
        syncTrack(title: title, artist: artist)
        isEnabledForCurrentTrack.toggle()
        if isEnabledForCurrentTrack && lines.isEmpty && !isLoading {
            fetchLyrics(title: title, artist: artist)
        }
    }

    private func fetchLyrics(title: String, artist: String) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            notFound = true
            return
        }
        let expectedKey = "\(title)|\(artist)"
        isLoading = true
        notFound = false

        fetchTask?.cancel()
        fetchTask = Task { [weak self] in
            guard let self else { return }
            var comps = URLComponents(string: "https://lrclib.net/api/get")
            comps?.queryItems = [
                URLQueryItem(name: "track_name", value: cleanTitle),
                URLQueryItem(name: "artist_name", value: artist.trimmingCharacters(in: .whitespacesAndNewlines))
            ]
            guard let url = comps?.url else {
                await MainActor.run {
                    self.isLoading = false
                    self.notFound = true
                }
                return
            }

            do {
                var req = URLRequest(url: url, timeoutInterval: 8)
                req.setValue("Nook/1.0 (https://originels.github.io/nook)", forHTTPHeaderField: "User-Agent")
                let (data, resp) = try await URLSession.shared.data(for: req)
                guard !Task.isCancelled else { return }
                guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                      let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    await MainActor.run {
                        guard self.currentTrackKey == expectedKey else { return }
                        self.isLoading = false
                        self.notFound = true
                    }
                    return
                }

                let synced = json["syncedLyrics"] as? String ?? ""
                let plain = json["plainLyrics"] as? String ?? ""
                let parsed = Self.parseLRC(synced.isEmpty ? plain : synced, isSynced: !synced.isEmpty)

                await MainActor.run {
                    guard self.currentTrackKey == expectedKey else { return }
                    self.lines = parsed
                    self.isLoading = false
                    self.notFound = parsed.isEmpty
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.currentTrackKey == expectedKey else { return }
                    self.isLoading = false
                    // No answer (no network…): asked again the next time the notch opens.
                    self.currentTrackKey = ""
                }
            }
        }
    }

    private static func parseLRC(_ raw: String, isSynced: Bool) -> [NotchLyricLine] {
        let rawLines = raw.components(separatedBy: .newlines)
        var result: [NotchLyricLine] = []
        let regex = try? NSRegularExpression(pattern: #"^\[(\d+):(\d+(?:\.\d+)?)\]\s*(.*)$"#)

        for (idx, line) in rawLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if isSynced, let regex,
               let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let minRange = Range(match.range(at: 1), in: trimmed),
               let secRange = Range(match.range(at: 2), in: trimmed),
               let txtRange = Range(match.range(at: 3), in: trimmed),
               let mins = Double(trimmed[minRange]),
               let secs = Double(trimmed[secRange]) {
                let text = String(trimmed[txtRange]).trimmingCharacters(in: .whitespaces)
                if !text.isEmpty {
                    result.append(NotchLyricLine(id: idx, time: mins * 60 + secs, text: text))
                }
            } else if !isSynced {
                result.append(NotchLyricLine(id: idx, time: nil, text: trimmed))
            }
        }
        return result
    }
}

/// The lyrics beside the player: the line being sung in white, the others faded, no frame.
/// The button of the player opens and closes them; a click on a line jumps to it.
struct NotchLyricsCard: View {
    let media: NotchMediaState
    /// In the cover's place: room for one line, or two when it wraps.
    var compact = false
    @ObservedObject private var lyrics = NotchLyricsManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if lyrics.isLoading {
                message(tr("Recherche des paroles…"))
            } else if lyrics.notFound || lyrics.lines.isEmpty {
                message(tr("Pas de paroles pour ce titre"))
            } else if lyrics.lines.contains(where: { $0.time != nil }) {
                TimelineView(.animation(minimumInterval: 0.25, paused: !media.isPlaying)) { ctx in
                    list(activeID: activeLineID(at: media.position(ctx.date)))
                }
            } else {
                list(activeID: nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 6)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundColor(Color(hex: "#6B7079"))
            .multilineTextAlignment(.center)
    }

    private func list(activeID: Int?) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: compact ? 12 : 7) {
                    ForEach(lyrics.lines) { line in
                        let isActive = line.id == activeID
                        Text(line.text)
                            .font(.system(size: compact ? 12 : 13, weight: isActive || activeID == nil ? .semibold : .medium))
                            .foregroundColor(.white.opacity(isActive ? 1 : activeID == nil ? 0.75 : 0.32))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if let time = line.time, media.canSeek { media.onSeek?(time) }
                            }
                            .id(line.id)
                    }
                }
                // Room for the first and the last line to reach the middle.
                .padding(.vertical, activeID == nil ? 8 : 44)
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: compact ? 0.06 : 0.26),
                                         .init(color: .black, location: compact ? 0.94 : 0.74), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .onAppear {
                if let activeID { proxy.scrollTo(activeID, anchor: .center) }
            }
            .onChange(of: activeID) { _, newID in
                guard let newID else { return }
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.4)) { proxy.scrollTo(newID, anchor: .center) }
            }
        }
    }

    private func activeLineID(at elapsed: Double) -> Int? {
        var current: Int? = lyrics.lines.first?.id
        for line in lyrics.lines {
            guard let t = line.time else { continue }
            if t <= elapsed + 0.25 {
                current = line.id
            } else {
                break
            }
        }
        return current
    }
}
