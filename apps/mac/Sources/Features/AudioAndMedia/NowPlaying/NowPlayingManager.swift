import AppKit
import Combine
import Foundation

@MainActor
final class NowPlayingManager: ObservableObject {
    static let shared = NowPlayingManager()

    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var trackTitle: String = ""
    @Published private(set) var sourceName: String = ""
    @Published private(set) var hasRecentTrack: Bool = false

    private var timer: Timer?
    private var soundWatch: AnyCancellable?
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
        // A sound starts or stops somewhere: no need to wait for the timer.
        soundWatch = AudioManager.shared.$activeApps
            .map { Set($0.lazy.filter(\.isRunningAudio).map(\.pid)) }
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
    }

    func togglePlayPauseOptimistic() {
        ignoreAudioPollUntil = Date().addingTimeInterval(2.5)
        isPlaying.toggle()
        if isPlaying {
            lastAudioSeenAt = Date()
        }
    }

    func refresh() {
        // Without the Musique plugin there is nothing to show: skip the work.
        guard PluginRegistry.shared.isInstalled("music") else {
            if isPlaying || hasRecentTrack || !trackTitle.isEmpty {
                isPlaying = false
                hasRecentTrack = false
                trackTitle = ""
                sourceName = ""
            }
            return
        }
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
                    await self?.applyPlaying(title: tr("Lecture en cours"), source: "Deezer")
                    return
                }
                if lower.contains("soundcloud") {
                    await self?.applyPlaying(title: tr("Lecture en cours"), source: "SoundCloud")
                    return
                }
            }

            // 2. A browser that plays: the tab in front, then the other tabs, else the browser itself
            let names = audioApps.map { $0.name.lowercased() }
            for browser in Self.browsers where runningBundleIDs.contains(browser.bundle)
                && (audioBundleIDs.contains(where: { $0.hasPrefix(browser.bundle) }) || names.contains(where: { $0.contains(browser.name.lowercased()) })) {
                let titles = Self.tabTitles(of: browser)
                // The video already shown goes on, even when another tab comes in front.
                let known = titles.lazy.compactMap(Self.media(inTitle:))
                if let same = known.first(where: { $0.title == priorTrack }) ?? known.first {
                    await self?.applyPlaying(title: same.title, source: same.source)
                } else {
                    await self?.applyPlaying(title: tr("Lecture en cours"), source: browser.name)
                }
                return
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

    private struct Browser: Sendable {
        let bundle: String
        let name: String
        var frontTab = "active tab"
        var tabName = "title"
    }

    nonisolated private static let browsers = [
        Browser(bundle: "com.google.Chrome", name: "Google Chrome"),
        Browser(bundle: "company.thebrowser.Browser", name: "Arc"),
        Browser(bundle: "com.brave.Browser", name: "Brave Browser"),
        Browser(bundle: "com.microsoft.edgemac", name: "Microsoft Edge"),
        Browser(bundle: "com.apple.Safari", name: "Safari", frontTab: "current tab", tabName: "name")
    ]

    /// The tabs in front first. Without the right to ask the browser, the titles of its windows.
    nonisolated private static func tabTitles(of browser: Browser) -> [String] {
        let script = """
        set out to {}
        tell application "\(browser.name)"
            repeat with w in windows
                try
                    set end of out to \(browser.tabName) of \(browser.frontTab) of w
                end try
            end repeat
            repeat with w in windows
                try
                    set out to out & (\(browser.tabName) of tabs of w)
                end try
            end repeat
        end tell
        set AppleScript's text item delimiters to linefeed
        return out as text
        """
        if let answer = runOSAScript(script) { return answer.components(separatedBy: "\n") }
        guard AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: browser.bundle).first else { return [] }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 1)
        var windows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &windows) == .success else { return [] }
        return (windows as? [AXUIElement] ?? []).compactMap { window in
            var title: CFTypeRef?
            AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
            return title as? String
        }
    }

    /// "(3) Song - YouTube - Audio playing - Google Chrome" gives "Song", "YouTube".
    nonisolated static func media(inTitle tab: String) -> (title: String, source: String)? {
        let sites: [(mark: String, source: String)] = [
            (" - YouTube Music", "YouTube Music"), (" - YouTube", "YouTube"), (" - Deezer", "Deezer"),
            (" | Listen online for free on SoundCloud", "SoundCloud"), (" | SoundCloud", "SoundCloud"),
            (" - Spotify", "Spotify Web"), (" | Spotify", "Spotify Web"), (" - Apple Music", "Apple Music"),
            (" | Netflix", "Netflix"), (" - Twitch", "Twitch")
        ]
        for site in sites {
            guard let end = tab.range(of: site.mark, options: .caseInsensitive) else { continue }
            let title = tab[..<end.lowerBound]
                .replacingOccurrences(of: #"^\(\d+\+?\)\s*"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { return (title, site.source) }
        }
        return nil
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
