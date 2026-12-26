import AppKit
import Combine
import Foundation
import SwiftUI

/// Single source of truth for media playback across the Closed Notch (`MusicLiveActivity`)
/// and Expanded Home (`MusicPlayerView`).
struct NotchMediaState {
    let isPlaying: Bool
    let hasTrack: Bool
    let title: String
    let subtitle: String
    let artist: String
    let sourceName: String
    let bundleIdentifier: String?
    let accent: Color
    let artwork: NSImage?
    let artworkAverageColor: Color?
    let duration: Double
    let canSeek: Bool
    let position: (Date) -> Double
    let onPlayPause: () -> Void
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onSeek: ((Double) -> Void)?
    let supportsShuffleRepeat: Bool
    let shuffling: Bool
    let repeating: Bool
    let onToggleShuffle: (() -> Void)?
    let onToggleRepeat: (() -> Void)?
    let onOpenApp: () -> Void
    /// Shown in place of a cover that is not known.
    var symbol = "music.note"

    var effectiveTint: Color {
        artworkAverageColor ?? accent
    }
}

private enum StickyMediaSource {
    case spotify
    case appleMusic
    case yandex
    case browser
}

@MainActor
final class NotchMediaCenter: ObservableObject {
    static let shared = NotchMediaCenter()

    @Published private(set) var revision: Int = 0
    @Published private(set) var sneakPeekActive: Bool = false

    /// Another track plays: said each time, even when the previous one is still announced.
    let trackChanges = PassthroughSubject<Void, Never>()

    private var cancellables = Set<AnyCancellable>()
    private var lastTrackKey: String = ""
    private var sneakWork: DispatchWorkItem?
    private var avgColorCache: [ObjectIdentifier: Color] = [:]
    private var lastPlayingSource: StickyMediaSource?

    private init() {
        NowPlayingManager.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.noteMediaChange() }
            .store(in: &cancellables)

        #if !APPSTORE
        SpotifyController.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.noteMediaChange() }
            .store(in: &cancellables)

        MusicController.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.noteMediaChange() }
            .store(in: &cancellables)

        YandexMusicController.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.noteMediaChange() }
            .store(in: &cancellables)
        #endif

        // The Musique plugin added or removed, or Spotify turned off: redraw.
        PluginRegistry.shared.$stored
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                NowPlayingManager.shared.refresh()
                self?.noteMediaChange()
            }
            .store(in: &cancellables)

        AppState.shared.$musicPlaying
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.noteMediaChange() }
            .store(in: &cancellables)
    }

    func refreshAll() {
        #if !APPSTORE
        if SpotifyController.shared.isRunning {
            SpotifyController.shared.refresh()
        }
        #endif
        NowPlayingManager.shared.refresh()
    }

    /// Sends native macOS hardware media keys (`NX_KEYTYPE_PLAY = 16`, `NEXT = 17`, `PREV = 18`)
    /// so browser media (YouTube, Deezer, SoundCloud) or restricted apps always pause/play cleanly.
    static func postSystemMediaKey(_ key: Int32) {
        func send(isDown: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: isDown ? 0xa00 : 0xb00)
            let data1 = Int((key << 16) | (isDown ? 0xa00 : 0xb00))
            guard let ev = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            )?.cgEvent else { return }
            ev.post(tap: .cghidEventTap)
        }
        send(isDown: true)
        send(isDown: false)
    }

    var currentState: NotchMediaState {
        // The Musique plugin: removed, nothing plays in the notch, closed or open.
        let plugins = PluginRegistry.shared
        guard plugins.isInstalled("music") else { return emptyState() }
        let resolvedSource = pickActiveSource()
        switch resolvedSource {
        case .spotify:
            if plugins.isOn("music", "spotify"), let state = spotifyState() { return state }
        case .yandex:
            if let state = yandexState() { return state }
        case .appleMusic:
            if let state = appleMusicState() { return state }
        case .browser:
            if let state = browserState() { return state }
        case nil:
            break
        }
        return emptyState()
    }

    /// What the closed notch shows: a video or a song of the browser is left out, only the cat stays.
    var closedState: NotchMediaState {
        pickActiveSource() == .browser ? emptyState() : currentState
    }

    private func pickActiveSource() -> StickyMediaSource? {
        let nowPlaying = NowPlayingManager.shared

        #if !APPSTORE
        let spotify = SpotifyController.shared
        let music = MusicController.shared
        let yandex = YandexMusicController.shared
        let amPlaying = AppState.shared.musicPlaying && !(music.trackTitle ?? "").isEmpty

        if spotify.isPlaying && spotify.track != nil {
            lastPlayingSource = .spotify
            return .spotify
        }
        if yandex.isPlaying && yandex.track != nil {
            lastPlayingSource = .yandex
            return .yandex
        }
        if amPlaying {
            lastPlayingSource = .appleMusic
            return .appleMusic
        }
        if nowPlaying.isPlaying {
            lastPlayingSource = .browser
            return .browser
        }

        // All paused: keep whichever source was most recently active so Play/Pause never jumps players!
        switch lastPlayingSource {
        case .spotify where spotify.track != nil:
            return .spotify
        case .yandex where yandex.track != nil:
            return .yandex
        case .appleMusic where !(music.trackTitle ?? "").isEmpty:
            return .appleMusic
        case .browser where nowPlaying.hasRecentTrack:
            return .browser
        default:
            if spotify.track != nil { return .spotify }
            if !(music.trackTitle ?? "").isEmpty { return .appleMusic }
            if yandex.track != nil { return .yandex }
            if nowPlaying.hasRecentTrack { return .browser }
            return nil
        }
        #else
        if nowPlaying.isPlaying || nowPlaying.hasRecentTrack {
            return .browser
        }
        return nil
        #endif
    }

    private func spotifyState() -> NotchMediaState? {
        #if !APPSTORE
        let spotify = SpotifyController.shared
        guard let spTrack = spotify.track else { return nil }
        return NotchMediaState(
            isPlaying: spotify.isPlaying,
            hasTrack: true,
            title: spTrack.isAd ? tr("Publicité") : spTrack.title,
            subtitle: [spTrack.artist, spTrack.album].filter { !$0.isEmpty }.joined(separator: " · "),
            artist: spTrack.artist,
            sourceName: "Spotify",
            bundleIdentifier: SpotifyController.bundleId,
            accent: Color(hex: "#1DB954"),
            artwork: spotify.artwork,
            artworkAverageColor: averageColor(for: spotify.artwork),
            duration: spTrack.duration,
            canSeek: !spTrack.isAd && spTrack.duration > 0,
            position: { date in spotify.position(at: date) },
            onPlayPause: { spotify.playPause() },
            onPrevious: { spotify.previousTrack() },
            onNext: { spotify.nextTrack() },
            onSeek: { sec in spotify.seek(to: sec) },
            supportsShuffleRepeat: true,
            shuffling: spotify.shuffling,
            repeating: spotify.repeating,
            onToggleShuffle: { spotify.setShuffling(!spotify.shuffling) },
            onToggleRepeat: { spotify.setRepeating(!spotify.repeating) },
            onOpenApp: { spotify.openSpotify() }
        )
        #else
        return nil
        #endif
    }

    private func yandexState() -> NotchMediaState? {
        #if !APPSTORE
        let yandex = YandexMusicController.shared
        guard let ymTrack = yandex.track else { return nil }
        return NotchMediaState(
            isPlaying: yandex.isPlaying,
            hasTrack: true,
            title: ymTrack.title,
            subtitle: ymTrack.artist,
            artist: ymTrack.artist,
            sourceName: "Yandex Music",
            bundleIdentifier: "ru.yandex.desktop.music",
            accent: Color(hex: "#FFEE00"),
            artwork: yandex.artwork,
            artworkAverageColor: averageColor(for: yandex.artwork),
            duration: ymTrack.duration,
            canSeek: ymTrack.duration > 0,
            position: { date in yandex.position(at: date) },
            onPlayPause: { yandex.playPause() },
            onPrevious: { yandex.previousTrack() },
            onNext: { yandex.nextTrack() },
            onSeek: { sec in yandex.seek(to: sec) },
            supportsShuffleRepeat: false,
            shuffling: false,
            repeating: false,
            onToggleShuffle: nil,
            onToggleRepeat: nil,
            onOpenApp: { yandex.openYandexMusic() }
        )
        #else
        return nil
        #endif
    }

    private func appleMusicState() -> NotchMediaState? {
        #if !APPSTORE
        let music = MusicController.shared
        guard let amTitle = music.trackTitle, !amTitle.isEmpty else { return nil }
        return NotchMediaState(
            isPlaying: AppState.shared.musicPlaying,
            hasTrack: true,
            title: amTitle,
            subtitle: [music.artist, music.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
            artist: music.artist ?? "",
            sourceName: "Apple Music",
            bundleIdentifier: "com.apple.Music",
            accent: Color(hex: "#FA2D48"),
            artwork: music.artwork,
            artworkAverageColor: averageColor(for: music.artwork),
            duration: 0,
            canSeek: false,
            position: { _ in 0 },
            onPlayPause: { music.playPause() },
            onPrevious: { music.previousTrack() },
            onNext: { music.nextTrack() },
            onSeek: nil,
            supportsShuffleRepeat: false,
            shuffling: false,
            repeating: false,
            onToggleShuffle: nil,
            onToggleRepeat: nil,
            onOpenApp: { music.openMusic() }
        )
        #else
        return nil
        #endif
    }

    private func browserState() -> NotchMediaState? {
        let nowPlaying = NowPlayingManager.shared
        guard nowPlaying.isPlaying || nowPlaying.hasRecentTrack else { return nil }
        let colorHex: String = nowPlaying.sourceName.contains("Spotify") ? "#1DB954"
            : (nowPlaying.sourceName.contains("YouTube") || nowPlaying.sourceName.contains("Music") ? "#FA2D48" : "#38BDF8")
        return NotchMediaState(
            isPlaying: nowPlaying.isPlaying,
            hasTrack: true,
            title: nowPlaying.trackTitle,
            subtitle: nowPlaying.sourceName,
            artist: "",
            sourceName: nowPlaying.sourceName,
            bundleIdentifier: nil,
            accent: Color(hex: colorHex),
            artwork: nil,
            artworkAverageColor: nil,
            duration: 0,
            canSeek: false,
            position: { _ in 0 },
            onPlayPause: {
                nowPlaying.togglePlayPauseOptimistic()
                Self.postSystemMediaKey(16) // NX_KEYTYPE_PLAY
            },
            onPrevious: {
                Self.postSystemMediaKey(18) // NX_KEYTYPE_PREVIOUS
            },
            onNext: {
                Self.postSystemMediaKey(17) // NX_KEYTYPE_NEXT
            },
            onSeek: nil,
            supportsShuffleRepeat: false,
            shuffling: false,
            repeating: false,
            onToggleShuffle: nil,
            onToggleRepeat: nil,
            onOpenApp: {},
            symbol: ["YouTube", "Netflix", "Twitch"].contains(nowPlaying.sourceName) ? "play.rectangle.fill"
                : (nowPlaying.sourceName.contains("Music") || ["Deezer", "SoundCloud", "Spotify Web"].contains(nowPlaying.sourceName)) ? "music.note" : "globe"
        )
    }

    private func emptyState() -> NotchMediaState {
        NotchMediaState(
            isPlaying: false,
            hasTrack: false,
            title: tr("Aucune lecture en cours"),
            subtitle: tr("Spotify, Apple Music ou navigateur"),
            artist: "",
            sourceName: tr("Média"),
            bundleIdentifier: nil,
            accent: Color(hex: "#38BDF8"),
            artwork: nil,
            artworkAverageColor: nil,
            duration: 0,
            canSeek: false,
            position: { _ in 0 },
            onPlayPause: {},
            onPrevious: {},
            onNext: {},
            onSeek: nil,
            supportsShuffleRepeat: false,
            shuffling: false,
            repeating: false,
            onToggleShuffle: nil,
            onToggleRepeat: nil,
            onOpenApp: {}
        )
    }

    private func noteMediaChange() {
        revision &+= 1
        let st = currentState
        let key = st.hasTrack ? "\(st.sourceName)|\(st.title)|\(st.artist)" : ""
        if !key.isEmpty && key != lastTrackKey {
            let hadPrevious = !lastTrackKey.isEmpty
            lastTrackKey = key
            if st.isPlaying && hadPrevious && closedState.hasTrack {
                triggerSneakPeek()
            }
        } else if key.isEmpty {
            lastTrackKey = ""
            sneakWork?.cancel()
            sneakPeekActive = false
        }
    }

    private func triggerSneakPeek() {
        sneakWork?.cancel()
        trackChanges.send()
        withAnimation(.smooth(duration: 0.25)) {
            sneakPeekActive = true
        }
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.smooth(duration: 0.25)) {
                self?.sneakPeekActive = false
            }
        }
        sneakWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8, execute: work)
    }

    private func averageColor(for image: NSImage?) -> Color? {
        guard let image else { return nil }
        let key = ObjectIdentifier(image)
        if let cached = avgColorCache[key] { return cached }
        guard let computed = Self.extractVividAverageColor(from: image) else { return nil }
        if avgColorCache.count > 24 { avgColorCache.removeAll() }
        avgColorCache[key] = computed
        return computed
    }

    private static func extractVividAverageColor(from image: NSImage) -> Color? {
        let size = 16
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: size,
            pixelsHigh: size,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: size * 4,
            bitsPerPixel: 32
        ) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.bitmapData else { return nil }
        var rSum = 0.0, gSum = 0.0, bSum = 0.0
        let total = size * size
        for i in 0..<total {
            let off = i * 4
            rSum += Double(data[off])
            gSum += Double(data[off + 1])
            bSum += Double(data[off + 2])
        }
        var r = rSum / Double(total) / 255.0
        var g = gSum / Double(total) / 255.0
        var b = bSum / Double(total) / 255.0

        let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b
        if lum < 0.45 && lum > 0.01 {
            let factor = min(3.2, 0.52 / lum)
            r = min(1.0, r * factor)
            g = min(1.0, g * factor)
            b = min(1.0, b * factor)
        } else if lum <= 0.01 {
            r = 0.72; g = 0.75; b = 0.80
        }
        return Color(red: r, green: g, blue: b)
    }
}
