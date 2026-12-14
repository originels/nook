#if !APPSTORE
import Foundation
import AppKit
import Combine

// MARK: - Music Controller

/// Observes Apple Music state via distributed notifications and provides playback controls.
/// Singleton, @MainActor, GitHub build only.
@MainActor
final class MusicController: ObservableObject {
    static let shared = MusicController()

    @Published var trackTitle: String?
    @Published var artist: String?
    @Published var album: String?
    @Published private(set) var artwork: NSImage?

    private var notifTokens: [Any] = []
    private var cancellables = Set<AnyCancellable>()
    private let queue = DispatchQueue(label: "io.github.originels.nook.music")
    private var artworkCache: [String: NSImage] = [:]
    private var artworkLoadingKey: String?
    private var ignorePlayStateUntil: Date = .distantPast

    private var isPillActive: Bool {
        AppState.shared.activeIntegrations.contains("integration_music")
    }

    private init() {
        // playerInfo fires whenever Music state changes (play/pause/track change).
        // Extract Sendable String? values before crossing into @MainActor.
        let tok1 = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] notif in
            let info        = notif.userInfo
            let playerState = info?["Player State"] as? String
            let name        = info?["Name"]          as? String
            let artist      = info?["Artist"]        as? String
            let album       = info?["Album"]         as? String
            Task { @MainActor [weak self] in
                self?.handlePlayerInfo(playerState: playerState, name: name, artist: artist, album: album)
            }
        }
        notifTokens.append(tok1)

        // Track Music launch — read current state only if granted
        let tok2 = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notif in
            let bundleId = (notif.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication)?.bundleIdentifier
            guard bundleId == "com.apple.Music" else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard UserDefaults.standard.bool(forKey: "coucou.musicAutomationGranted") else { return }
                self.fetchAndApply()
            }
        }
        notifTokens.append(tok2)

        // Clear state when Music quits
        let tok3 = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notif in
            let bundleId = (notif.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication)?.bundleIdentifier
            guard bundleId == "com.apple.Music" else { return }
            Task { @MainActor [weak self] in self?.clearState() }
        }
        notifTokens.append(tok3)

        if isMusicRunning(), UserDefaults.standard.bool(forKey: "coucou.musicAutomationGranted") {
            fetchAndApply()
        }
    }

    // MARK: - Private helpers

    private func isMusicRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == "com.apple.Music" }
    }

    // MARK: - Metadata cleaners

    private static func shortTitle(_ raw: String) -> String {
        guard !raw.isEmpty else { return raw }
        var s = raw
        // Cut at first " - "
        if let r = s.range(of: " - ") {
            s = String(s[..<r.lowerBound])
        }
        // Strip trailing (...) or [...] groups repeatedly
        var changed = true
        while changed {
            changed = false
            let t = s.trimmingCharacters(in: .whitespaces)
            guard let last = t.last, (last == ")" || last == "]") else { break }
            let open: Character = last == ")" ? "(" : "["
            if let idx = t.lastIndex(of: open) {
                let candidate = String(t[..<idx]).trimmingCharacters(in: .whitespaces)
                if !candidate.isEmpty { s = candidate; changed = true }
            } else { break }
        }
        let result = s.trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? raw : result
    }

    private static func shortArtist(_ raw: String) -> String {
        guard !raw.isEmpty else { return raw }
        let lower = raw.lowercased()
        for tag in [" feat.", " ft."] {
            if let r = lower.range(of: tag) {
                let result = String(raw[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                return result.isEmpty ? raw : result
            }
        }
        return raw
    }

    private func handlePlayerInfo(playerState: String?, name: String?, artist inputArtist: String?, album inputAlbum: String?) {
        if playerState == "Stopped" {
            clearState()
            return
        }

        let playing = playerState == "Playing"
        let wasPlaying = AppState.shared.musicPlaying

        let cleanTitle = name.map { Self.shortTitle($0) }.flatMap { $0.isEmpty ? nil : $0 }
        let cleanArtist = inputArtist.map { Self.shortArtist($0) }.flatMap { $0.isEmpty ? nil : $0 }

        if cleanTitle != trackTitle || cleanArtist != artist || inputAlbum != album {
            artwork = nil
        }

        trackTitle = cleanTitle
        artist     = cleanArtist
        album      = inputAlbum

        AppState.shared.musicPlaying = playing
        syncTaskName()

        if let cleanTitle {
            loadArtworkIfNeeded(title: cleanTitle, artist: cleanArtist ?? "", album: inputAlbum ?? "")
        }

        // Reveal only on transition from not-playing → playing
        if playing && !wasPlaying {
            NotificationCenter.default.post(name: .musicReveal, object: nil)
        }
    }

    private func fetchAndApply() {
        Task {
            let result = await runAppleScript("""
                tell application id "com.apple.Music"
                    set ps to player state as string
                    if ps is "stopped" then return {ps, "", "", ""}
                    try
                        set tr to current track
                        set n to name of tr
                    on error
                        return {ps, "", "", ""}
                    end try
                    set ar to ""
                    set al to ""
                    try
                        set ar to artist of tr
                    end try
                    try
                        set al to album of tr
                    end try
                    return {ps, n, ar, al}
                end tell
            """)
            guard case .success(let values) = result, values.count >= 4 else { return }
            let playing    = values[0] == "playing"
            let wasPlaying = AppState.shared.musicPlaying
            trackTitle = values[1].isEmpty ? nil : Self.shortTitle(values[1])
            artist     = values[2].isEmpty ? nil : Self.shortArtist(values[2])
            album      = values[3].isEmpty ? nil : values[3]
            if Date() >= ignorePlayStateUntil {
                AppState.shared.musicPlaying = playing
            }
            syncTaskName()
            if let trackTitle {
                loadArtworkIfNeeded(title: trackTitle, artist: artist ?? "", album: album ?? "")
            } else {
                artwork = nil
            }
            if playing && !wasPlaying {
                NotificationCenter.default.post(name: .musicReveal, object: nil)
            }
        }
    }

    private func clearState() {
        trackTitle = nil; artist = nil; album = nil; artwork = nil
        AppState.shared.musicPlaying = false
        syncTaskName()
    }

    private func loadArtworkIfNeeded(title: String, artist: String, album: String) {
        let key = "\(title)|\(artist)|\(album)"
        if let cached = artworkCache[key] {
            artwork = cached
            return
        }
        guard artworkLoadingKey != key else { return }
        artworkLoadingKey = key

        let query = [title, artist].filter { !$0.isEmpty }.joined(separator: " ")
        guard !query.isEmpty else { return }

        Task {
            defer {
                if self.artworkLoadingKey == key { self.artworkLoadingKey = nil }
            }
            // 1. Try local Apple Music artwork bytes if Automation is already granted
            if UserDefaults.standard.bool(forKey: "coucou.musicAutomationGranted"),
               let localImg = await self.fetchAppleMusicLocalArtwork() {
                self.artworkCache[key] = localImg
                if self.trackTitle == title { self.artwork = localImg }
                return
            }
            // 2. Fallback: public iTunes Search API artwork
            if let remoteImg = await Self.fetchITunesArtwork(query: query) {
                if self.artworkCache.count > 24 { self.artworkCache.removeAll() }
                self.artworkCache[key] = remoteImg
                if self.trackTitle == title { self.artwork = remoteImg }
            }
        }
    }

    private func fetchAppleMusicLocalArtwork() async -> NSImage? {
        await withCheckedContinuation { cont in
            queue.async {
                let src = #"tell application id "com.apple.Music" to return raw data of artwork 1 of current track"#
                guard let script = NSAppleScript(source: src) else {
                    cont.resume(returning: nil)
                    return
                }
                var err: NSDictionary?
                let desc = script.executeAndReturnError(&err)
                guard err == nil else {
                    cont.resume(returning: nil)
                    return
                }
                let data = desc.data
                cont.resume(returning: data.isEmpty ? nil : NSImage(data: data))
            }
        }
    }

    nonisolated private static func fetchITunesArtwork(query: String) async -> NSImage? {
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [
            URLQueryItem(name: "term", value: query),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "1"),
        ]
        guard let url = comps.url,
              let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let rawArt = results.first?["artworkUrl100"] as? String else { return nil }
        let hiRes = rawArt.replacingOccurrences(of: "100x100bb", with: "300x300bb")
        guard let artURL = URL(string: hiRes),
              artURL.scheme == "https",
              let host = artURL.host?.lowercased(),
              host.hasSuffix(".mzstatic.com") else { return nil }
        guard let (imgData, imgResp) = try? await URLSession.shared.data(from: artURL),
              (imgResp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return NSImage(data: imgData)
    }

    private func syncTaskName() {
        guard let idx = AppState.shared.tasks.firstIndex(where: { $0.id == "integration_music" }) else { return }
        let title = trackTitle ?? ""
        AppState.shared.tasks[idx].name = title.isEmpty
            ? (PillCatalog.definition(for: "integration_music")?.name ?? "Apple Music")
            : title
    }

    // MARK: - Playback controls

    func getVolume() async -> Int? {
        guard isMusicRunning() else { return nil }
        let result = await runAppleScript(#"tell application id "com.apple.Music" to return sound volume"#)
        if case .success(let vals) = result, let str = vals.first, let v = Int(str) { return v }
        return nil
    }

    func playPause() {
        guard isMusicRunning() else { return }
        let nextPlaying = !AppState.shared.musicPlaying
        ignorePlayStateUntil = Date().addingTimeInterval(1.1)
        AppState.shared.musicPlaying = nextPlaying
        if AppState.shared.musicAutomationDenied {
            NotchMediaCenter.postSystemMediaKey(16) // NX_KEYTYPE_PLAY
            return
        }
        Task {
            let res = await runAppleScript(#"tell application id "com.apple.Music" to playpause"#)
            if case .denied = res {
                NotchMediaCenter.postSystemMediaKey(16)
            }
        }
    }

    func play() {
        guard isMusicRunning() else { return }
        Task { await runAppleScript(#"tell application id "com.apple.Music" to play"#) }
    }

    func pause() {
        guard isMusicRunning() else { return }
        Task { await runAppleScript(#"tell application id "com.apple.Music" to pause"#) }
    }

    func setVolume(_ pct: Int) {
        let clamped = max(0, min(100, pct))
        Task { await runAppleScript(#"tell application id "com.apple.Music" to set sound volume to \#(clamped)"#) }
    }

    func nextTrack() {
        guard isMusicRunning() else { return }
        Task { await runAppleScript(#"tell application id "com.apple.Music" to next track"#) }
    }

    func previousTrack() {
        guard isMusicRunning() else { return }
        Task { await runAppleScript(#"tell application id "com.apple.Music" to back track"#) }
    }

    func adjustVolume(by delta: Int) {
        Task {
            let result = await runAppleScript(
                #"tell application id "com.apple.Music" to set sound volume to (sound volume + \#(delta))"#
            )
            _ = result
        }
    }

    func playArtist(_ name: String) async -> Bool {
        let escaped = name
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let result = await runAppleScript("""
            tell application id "com.apple.Music"
                try
                    set tr to (first track of library playlist 1 whose artist contains "\(escaped)")
                    play tr
                    return "ok"
                on error
                    return "notfound"
                end try
            end tell
        """)
        if case .success(let vals) = result, vals.first == "ok" { return true }
        return false
    }

    func playSearch(_ query: String) async -> Bool {
        let escaped = query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let result = await runAppleScript("""
            tell application id "com.apple.Music"
                try
                    set tr to (first track of library playlist 1 whose name contains "\(escaped)" or artist contains "\(escaped)")
                    play tr
                    return "ok"
                on error
                    return "notfound"
                end try
            end tell
        """)
        if case .success(let vals) = result, vals.first == "ok" { return true }
        return false
    }

    func playPlaylist(_ name: String) async -> Bool {
        let escaped = name
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let result = await runAppleScript(#"tell application id "com.apple.Music" to play playlist "\#(escaped)""#)
        if case .success(_) = result { return true }
        return false
    }

    func openMusic() {
        // openApplication also brings a running Music forward; activate() is ignored on macOS 14+ (see openSpotify).
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Music.app"),
                                           configuration: .init(), completionHandler: nil)
    }

    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - AppleScript runner

    enum ScriptResult { case success([String]), denied, error }

    @discardableResult
    private func runAppleScript(_ source: String) async -> ScriptResult {
        await withCheckedContinuation { cont in
            queue.async {
                let script = NSAppleScript(source: source)!
                var errDict: NSDictionary?
                let desc = script.executeAndReturnError(&errDict)
                if let errDict {
                    let code = (errDict[NSAppleScript.errorNumber] as? Int) ?? 0
                    if code == -1743 {
                        Task { @MainActor in
                            AppState.shared.musicAutomationDenied = true
                            UserDefaults.standard.set(false, forKey: "coucou.musicAutomationGranted")
                        }
                        cont.resume(returning: .denied)
                    } else {
                        cont.resume(returning: .error)
                    }
                    return
                }
                Task { @MainActor in
                    UserDefaults.standard.set(true, forKey: "coucou.musicAutomationGranted")
                    AppState.shared.musicAutomationDenied = false
                }
                // Extract values on this queue before resuming (avoids NSAppleEventDescriptor Sendable issues)
                var values: [String] = []
                let count = desc.numberOfItems
                if count > 0 {
                    for i in 1...count {
                        values.append(desc.atIndex(i)?.stringValue ?? "")
                    }
                } else {
                    values = [desc.stringValue ?? ""]
                }
                cont.resume(returning: .success(values))
            }
        }
    }
}
#endif
