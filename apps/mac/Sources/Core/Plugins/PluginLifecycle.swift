import Combine
import Foundation

/// Stops what a plugin had running the moment it is removed (or a feature turned off), and
/// wakes it when it comes back, so nothing waits for a relaunch.
@MainActor
final class PluginLifecycle {
    static let shared = PluginLifecycle()

    private var watch: AnyCancellable?
    private var last: PluginRegistry.Stored

    private init() {
        last = PluginRegistry.shared.stored
    }

    func start() {
        guard watch == nil else { return }
        watch = PluginRegistry.shared.$stored
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] now in self?.changed(to: now) }
        WeatherStore.shared.restartTimer()
        ProfileStore.shared.restart()
    }

    private func changed(to now: PluginRegistry.Stored) {
        let before = Set(last.installed), after = Set(now.installed)
        last = now
        for id in before.subtracting(after) { removed(id) }
        for id in after.subtracting(before) { added(id) }
        // Features turned on or off: the managers that read them refresh.
        StockWatch.shared.restartTimer()
        WeatherStore.shared.restartTimer()
        ProfileStore.shared.restart()
        NotchCalendarManager.shared.refreshEvents()
    }

    private func removed(_ id: String) {
        switch id {
        case "replay":
            if ReplayBufferManager.shared.isRecording { ReplayBufferManager.shared.stopBuffer() }
        case "record":
            if ReplayBufferManager.shared.isDirectRecording { ReplayBufferManager.shared.stopDirectRecording() }
        case "camera":
            NotchCameraManager.shared.stopSession()
        case "audio":
            AudioManager.shared.releaseTapsForPlugin()
        case "menubar":
            MenuBarManager.shared.stop()
        case "touchbar":
            NookTouchBar.shared.stop()
        case "pass":
            if KeePassManager.shared.isUnlocked { KeePassManager.shared.lock() }
        default:
            break
        }
    }

    private func added(_ id: String) {
        #if !APPSTORE
        // A version on GitHub that brings files this Mac doesn't have yet: fetch it.
        let store = PluginStore.shared
        if let e = store.index?.entry(id), e.archive != nil, store.files(id) == nil, store.fits(e) {
            Task { await store.install(id) }
        }
        #endif
        switch id {
        case "ai":
            Task { await AIUsageManager.shared.refreshNow() }
        case "stocks":
            StockWatch.shared.refresh()
        case "menubar":
            MenuBarManager.shared.start()
        case "touchbar":
            NookTouchBar.shared.start()
        default:
            break
        }
    }
}
