import AppKit
import FrostCore
import Observation

/// The menu bar helper: Frost's own code (github.com/frostbar/frost, MIT, © 2026 Kyle Zhang), without its windows.
/// Nook starts it and shows its settings in the Hub; it quits with Nook, and the icons come back.
@main
enum Main {
    @MainActor static func main() {
        signal(SIGPIPE, SIG_IGN)
        let delegate = MenuBarApp()
        NSApplication.shared.delegate = delegate
        withExtendedLifetime(delegate) { NSApplication.shared.run() }
    }
}

@MainActor
final class MenuBarApp: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var frostBar: FrostBarController?
    private var editor: LayoutEditorModel?
    private var isHubKey = false
    private var lastReport: MenuBarReport?
    private var reportTask: Task<Void, Never>?
    /// The pictures already turned into PNG.
    private var pictures: [CGWindowID: (image: CGImage, png: Data)] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard RunningOS.isMenuBarSupported else { return NSApp.terminate(nil) }
        let model = AppModel(backend: RunningOS.backend)
        let editor = LayoutEditorModel(model: model)
        (self.model, self.editor) = (model, editor)
        editor.setTabSelected(true)
        model.showSettings = { HubLink.shared.send(.openHub) }
        model.turnOff = { HubLink.shared.send(.turnOff) }
        model.isLayoutEditorWindowKey = { [unowned self] in isHubKey }
        model.yieldLayoutEditor = { [unowned editor] in editor.setWindowVisible(false) }
        HubLink.shared.listen({ [weak self] in self?.handle($0) }, ended: { NSApp.terminate(nil) })
        NotificationCenter.default.addObserver(forName: UserPresenceMonitor.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if model.presence.isAway { editor.setWindowVisible(false) } }
        }
        #if DEBUG
        // To check the line with Nook without touching the menu bar.
        if ProcessInfo.processInfo.environment["NOOK_MENUBAR_DRY"] == "1" { return report() }
        #endif
        let frostBar = FrostBarController(app: model)
        self.frostBar = frostBar
        model.toggleFrostBar = { [unowned frostBar] in frostBar.toggle(showAlwaysHidden: $0) }
        // A click forward closes the panel first and then waits for the mover: placement must yield to it too.
        model.newItems.isPaused = { [unowned frostBar] in frostBar.isOpen || frostBar.pendingActivation != nil }
        model.start()
        frostBar.warmUp()
        report()
    }

    private func handle(_ command: MenuBarCommand) {
        guard let model, let editor else { return }
        switch command {
        case .edit(let isVisible, let isKey):
            isHubKey = isVisible && isKey
            // The bar is only opened out while the page is really in use: left behind another window, it stays as
            // it is until a click on the snowflake takes it back.
            if !isVisible { editor.setWindowVisible(false) } else if isKey { editor.setWindowVisible(true) }
        case .move(let id, let section, let index):
            guard let section = MenuBarSection(rawValue: section) else { return }
            Task { await editor.drop(id, into: section, at: index) }
        case .settings(let new):
            let old = model.preferences
            if let mode = Preferences.DisplayMode(rawValue: new.mode), mode != old.displayMode { old.displayMode = mode }
            if new.autoRehide != old.autoRehide { old.autoRehide = new.autoRehide }
            if new.delay != old.autoRehideDelay { old.autoRehideDelay = min(60, max(5, new.delay)) }
            if new.smartRehide != old.smartRehide { old.smartRehide = new.smartRehide }
            if new.keepSections != old.keepItemSections { old.keepItemSections = new.keepSections }
        case .allowAccessibility: editor.grantAccessibility()
        case .allowScreenRecording: editor.grantScreenRecording()
        }
    }

    // MARK: What the page shows

    private func report() {
        guard let model, let editor else { return }
        let report = withObservationTracking { makeReport(model, editor) } onChange: { [weak self] in
            Task { @MainActor in self?.reportSoon() }
        }
        guard report != lastReport else { return }
        lastReport = report
        HubLink.shared.send(.report(report))
    }

    /// Several changes in a row make one report.
    private func reportSoon() {
        guard reportTask == nil else { return }
        reportTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            self?.reportTask = nil
            self?.report()
        }
    }

    private func makeReport(_ model: AppModel, _ editor: LayoutEditorModel) -> MenuBarReport {
        let state = editor.state, preferences = model.preferences
        var report = MenuBarReport()
        report.phase = switch state.phase {
        case .needsPermission: "permission"
        case .loading: "loading"
        case .noWindows, .controlsMissing: "failed"
        case .ready: "ready"
        }
        report.accessibility = model.permissions.accessibility
        report.screenRecording = model.permissions.screenRecording
        report.needsRelaunch = model.permissions.screenRecordingNeedsRelaunch
        report.error = state.errorMessage
        report.settings = MenuBarSettings(mode: preferences.displayMode.rawValue, autoRehide: preferences.autoRehide,
                                          delay: preferences.autoRehideDelay, smartRehide: preferences.smartRehide,
                                          keepSections: preferences.keepItemSections)
        let templates = model.capturer.templates
        for section in [MenuBarSection.visible, .hidden, .alwaysHidden] {
            for item in state.layout[section, default: []] {
                let template = templates[item.windowID]
                report.icons.append(MenuBarIcon(
                    id: item.windowID, name: state.names[item.windowID] ?? item.displayName, bundle: item.bundleID,
                    section: section.rawValue, isMovable: item.isMovable, isMoving: state.pending.contains(item.windowID),
                    image: (template ?? state.images[item.windowID]).flatMap { png($0, id: item.windowID) },
                    isTemplate: template != nil))
            }
        }
        return report
    }

    private func png(_ image: CGImage, id: CGWindowID) -> Data? {
        if let known = pictures[id], known.image === image { return known.png }
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return nil }
        pictures[id] = (image, data)
        return data
    }

    // MARK: Quitting

    /// Never in the middle of a move, nor with an icon away from its place (see Frost's `AppDelegate`): what is in
    /// flight ends first, for at most `grace`.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, let frostBar else { return .terminateNow }
        model.mover.beginShutdown()
        guard model.mover.isBusy || frostBar.hasPendingWork else { return .terminateNow }
        Task { @MainActor in
            let preparation = Task { @MainActor in
                await frostBar.prepareForTermination()
                self.isPrepared = true
            }
            let clock = ContinuousClock(), deadline = clock.now + Self.grace
            while !(isPrepared && !model.mover.isBusy), clock.now < deadline {
                try? await Task.sleep(for: .milliseconds(20))
            }
            // Never between a mouse-down of ours and its mouse-up.
            let last = clock.now + .seconds(1)
            while SyntheticEventGate.isPosting, clock.now < last { try? await Task.sleep(for: .milliseconds(10)) }
            preparation.cancel()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private var isPrepared = false
    private static let grace: Duration = .seconds(6)

    func applicationWillTerminate(_ notification: Notification) {
        model?.capturer.flushDiskCache(synchronously: true)
    }
}
