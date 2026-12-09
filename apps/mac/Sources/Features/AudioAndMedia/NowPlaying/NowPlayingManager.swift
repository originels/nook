import AppKit
import Foundation

@MainActor
final class NowPlayingManager: ObservableObject {
    static let shared = NowPlayingManager()

    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var trackTitle: String = ""
    @Published private(set) var sourceName: String = ""
    @Published private(set) var hasRecentTrack: Bool = false

    private var timer: Timer?
    private var isRefreshing: Bool = false
    private var lastAudioSeenAt: Date = .distantPast
    private var ignoreAudioPollUntil: Date = .distantPast

    private init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
        if let timer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func togglePlayPauseOptimistic() {
        ignoreAudioPollUntil = Date().addingTimeInterval(2.5)
        isPlaying.toggle()
        if isPlaying {
            lastAudioSeenAt = Date()
        }
    }

    func refresh() {
        guard !isRefreshing else { return }
        if Date() < ignoreAudioPollUntil { return }
        isRefreshing = true

        let runningBundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let audioApps = AudioManager.shared.activeApps.filter(\.isRunningAudio)
        let audioBundleIDs = Set(audioApps.compactMap(\.bundleID))
        let priorTrack = trackTitle
        let priorSource = sourceName
        let priorHadTrack = hasRecentTrack
        let lastSeen = lastAudioSeenAt

        Task.detached(priority: .utility) { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.isRefreshing = false
                }
            }

            // 1. Desktop web-player wrappers (Deezer / SoundCloud)
            for app in audioApps {
                let lower = app.name.lowercased()
                if lower.contains("deezer") {
                    await self?.applyPlaying(title: "Lecture en cours", source: "Deezer")
                    return
                }
                if lower.contains("soundcloud") {
                    await self?.applyPlaying(title: "Lecture en cours", source: "SoundCloud")
                    return
                }
            }

            // 2. Active browser media tabs (YouTube, Deezer, SoundCloud, Spotify Web, Apple Music Web)
            let audioAppNames = audioApps.map { $0.name.lowercased() }
            let browsers: [(bundle: String, helperPrefix: String, nameMatch: String, script: String)] = [
                ("com.google.Chrome", "com.google.Chrome", "chrome", "tell application \"Google Chrome\" to return title of active tab of front window"),
                ("company.thebrowser.Browser", "company.thebrowser.Browser", "arc", "tell application \"Arc\" to return title of active tab of front window"),
                ("com.brave.Browser", "com.brave.Browser", "brave", "tell application \"Brave Browser\" to return title of active tab of front window"),
                ("com.apple.Safari", "com.apple.Safari", "safari", "tell application \"Safari\" to return name of front document")
            ]
            for b in browsers where runningBundleIDs.contains(b.bundle)
                && (audioBundleIDs.contains(where: { $0.hasPrefix(b.helperPrefix) || $0.contains("WebKit") })
                    || audioAppNames.contains(where: { $0.contains(b.nameMatch) || $0.contains("webkit") })) {
                if let title = Self.runOSAScript(b.script) {
                    let lower = title.lowercased()
                    if lower.contains("youtube music") || lower.hasSuffix(" - youtube") || lower.contains("youtube") {
                        let clean = title
                            .replacingOccurrences(of: " - YouTube Music", with: "")
                            .replacingOccurrences(of: " - YouTube", with: "")
                        await self?.applyPlaying(title: clean.isEmpty ? "YouTube" : clean, source: "YouTube")
                        return
                    }
                    if lower.contains("deezer") {
                        await self?.applyPlaying(title: title.replacingOccurrences(of: " - Deezer", with: ""), source: "Deezer")
                        return
                    }
                    if lower.contains("soundcloud") {
                        await self?.applyPlaying(title: title.replacingOccurrences(of: " | Listen online for free on SoundCloud", with: ""), source: "SoundCloud")
                        return
                    }
                    if lower.contains("spotify") {
                        await self?.applyPlaying(title: title.replacingOccurrences(of: " - Spotify", with: ""), source: "Spotify Web")
                        return
                    }
                    if lower.contains("apple music") {
                        await self?.applyPlaying(title: title.replacingOccurrences(of: " - Apple Music", with: ""), source: "Apple Music")
                        return
                    }
                }
            }

            // 3. Keep paused browser track gracefully for 90s instead of destroying the UI card on pause
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isPlaying = false
                if priorHadTrack && !priorTrack.isEmpty && Date().timeIntervalSince(lastSeen) < 90 {
                    self.hasRecentTrack = true
                    self.trackTitle = priorTrack
                    self.sourceName = priorSource
                } else {
                    self.hasRecentTrack = false
                    self.trackTitle = ""
                    self.sourceName = ""
                }
            }
        }
    }

    private func applyPlaying(title: String, source: String) {
        isPlaying = true
        trackTitle = title
        sourceName = source
        hasRecentTrack = true
        lastAudioSeenAt = Date()
    }

    nonisolated private static func runOSAScript(_ source: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", source]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            return nil
        }
        let deadline = Date().addingTimeInterval(2.0)
        while p.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.03)
        }
        if p.isRunning {
            p.terminate()
            return nil
        }
        guard p.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let out = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (out?.isEmpty == false) ? out : nil
    }
}
