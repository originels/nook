#if !APPSTORE
import AppKit
import Combine
import SwiftUI

// MARK: - NookTouchBar
// The MacBook Pro's Touch Bar: Mark in the Control Strip, and behind him the pieces chosen in the Hub.
// A permission an AI asks for comes up by itself, with its two answers.
// The sliders, the row of open apps, the bar that stays and the wait for modal windows come from
// MTMR (https://github.com/Toxblh/MTMR), MIT License, Copyright (c) 2018 Anton Palgunov: see THIRD_PARTY.md.

/// What a piece of the bar is.
enum TouchBarWidget: String, Codable, CaseIterable, Identifiable {
    case mark, usage, track, controls, volume, brightness, apps, timer, battery, clock, capture, space

    var id: String { rawValue }
    var title: String {
        switch self {
        case .mark:       return tr("Mark (ouvre l’encoche)")
        case .usage:      return tr("Usage IA")
        case .track:      return tr("Titre de la musique")
        case .controls:   return tr("Boutons de la musique")
        case .volume:     return "Volume"
        case .brightness: return tr("Luminosité")
        case .apps:       return tr("Apps ouvertes")
        case .timer:      return tr("Minuteur")
        case .battery:    return tr("Batterie")
        case .clock:      return tr("Heure")
        case .capture:    return tr("Capture d’écran")
        case .space:      return tr("Espace vide")
        }
    }
    var symbol: String {
        switch self {
        case .mark:       return "cat.fill"
        case .usage:      return "gauge.with.dots.needle.67percent"
        case .track:      return "music.note"
        case .controls:   return "playpause.fill"
        case .volume:     return "speaker.wave.2.fill"
        case .brightness: return "sun.max.fill"
        case .apps:       return "square.grid.3x1.below.line.grid.1x2"
        case .timer:      return "timer"
        case .battery:    return "battery.75percent"
        case .clock:      return "clock"
        case .capture:    return "camera.viewfinder"
        case .space:      return "arrow.left.and.right"
        }
    }
}

/// One piece: something Nook draws, or a button that opens a page, an app, a site or a Shortcut.
struct TouchBarPiece: Codable, Identifiable, Hashable {
    var id = UUID()
    /// A name rather than a type, so that one removed later never loses the others.
    var widgetName: String?
    var action: FloatingButton?

    init(_ widget: TouchBarWidget) { widgetName = widget.rawValue }
    init(_ action: FloatingButton) { self.action = action }

    var widget: TouchBarWidget? { widgetName.flatMap(TouchBarWidget.init) }
    var title: String { widget?.title ?? action?.title ?? "?" }
    var symbol: String { widget?.symbol ?? action?.symbol ?? "questionmark" }
}

@MainActor
final class NookTouchBar: NSObject, ObservableObject, NSTouchBarDelegate {
    static let shared = NookTouchBar()

    /// The MacBook Pros that have one and run macOS 15 or later.
    static let isAvailable: Bool = {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return false }
        var model = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return models.contains(String(cString: model))
    }()
    nonisolated static let models: Set<String> = [
        "MacBookPro15,1", "MacBookPro15,2", "MacBookPro15,3", "MacBookPro15,4",
        "MacBookPro16,1", "MacBookPro16,2", "MacBookPro16,3", "MacBookPro16,4", "MacBookPro17,1", "Mac14,7",
    ]

    // MARK: Choices

    private struct Saved: Codable {
        var isOn = true, stays = false, keepsControlStrip = true, wasOffered = false
        var pieces = NookTouchBar.usual
    }
    nonisolated static let usual: [TouchBarPiece] = [.init(.mark), .init(.usage), .init(.space), .init(.track), .init(.controls), .init(.volume)]
    private static let key = "nook.touchBar.v1"

    @Published private var saved: Saved {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.key) }
    }
    var isOn: Bool {
        get { saved.isOn }
        set { saved.isOn = newValue; newValue ? start() : stop() }
    }
    /// The bar is there all the time, instead of behind Mark.
    var stays: Bool {
        get { saved.stays }
        set { saved.stays = newValue; newValue ? present() : close() }
    }
    /// The Mac's own buttons stay at the right.
    var keepsControlStrip: Bool {
        get { saved.keepsControlStrip }
        set { saved.keepsControlStrip = newValue; if shown?.isVisible == true { present() } }
    }
    var pieces: [TouchBarPiece] {
        get { saved.pieces }
        set { saved.pieces = newValue; refresh() }
    }
    /// The Hub offers once to arrange it.
    var isOffered: Bool { Self.isAvailable && !saved.wasOffered }
    func offerSeen() { if !saved.wasOffered { saved.wasOffered = true; refresh() } }
    func reset() { saved.pieces = Self.usual; refresh() }

    private override init() {
        saved = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        super.init()
    }

    /// What the pieces can take, in points: the bar without Esc, and without the Control Strip.
    var room: CGFloat { keepsControlStrip ? 685 : 1004 }

    // MARK: On the bar

    private var tray: NSCustomTouchBarItem?
    private var shown: NSTouchBar?
    /// It came up for a permission: it goes away with it.
    private var cameAlone = false
    private var watches = Set<AnyCancellable>()
    private var hiding: NSKeyValueObservation?

    func start() {
        guard Self.isAvailable, isOn, tray == nil, PluginRegistry.shared.isInstalled("touchbar"), let system = SystemTouchBar.shared else { return }
        let item = NSCustomTouchBarItem(identifier: .nookMark)
        let button = NSButton(image: Self.markIcon, target: self, action: #selector(open))
        button.setAccessibilityLabel("Nook")
        item.view = button
        tray = item
        system.add(item)

        AppState.shared.$pendingApproval.map { $0?.id }.removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] id in MainActor.assumeIsolated { self?.approvalChanged(id) } }
            .store(in: &watches)
        let apps = NSWorkspace.shared.notificationCenter
        let news: [AnyPublisher<Void, Never>] = [
            NotchMediaCenter.shared.$revision.map { _ in }.eraseToAnyPublisher(),
            AIUsageManager.shared.$snapshots.map { _ in }.eraseToAnyPublisher(),
            AudioManager.shared.objectWillChange.map { _ in }.eraseToAnyPublisher(),
            NotchBatteryMonitor.shared.objectWillChange.map { _ in }.eraseToAnyPublisher(),
            apps.publisher(for: NSWorkspace.didLaunchApplicationNotification).map { _ in }.eraseToAnyPublisher(),
            apps.publisher(for: NSWorkspace.didTerminateApplicationNotification).map { _ in }.eraseToAnyPublisher(),
            apps.publisher(for: NSWorkspace.didActivateApplicationNotification).map { _ in }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(news)
            .throttle(for: .seconds(0.5), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
            .store(in: &watches)
        if stays { present() }
    }

    func stop() {
        guard let item = tray else { return }
        watches.removeAll()
        close()
        SystemTouchBar.shared?.remove(item)
        tray = nil
    }

    @objc private func open() {
        cameAlone = false
        present()
    }

    private func present() {
        guard tray != nil else { return }
        // Replacing the bar while a modal window runs makes AppKit crash (found by MTMR): wait for its end.
        guard NSApp.modalWindow == nil else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.present() }
            return
        }
        close()
        let bar = makeBar()
        shown = bar
        SystemTouchBar.shared?.present(bar, from: .nookMark, wide: !keepsControlStrip)
        // Closed with its cross: its views go too, Mark would go on moving for nobody.
        hiding = bar.observe(\.isVisible) { [weak self] bar, _ in
            DispatchQueue.main.async {
                guard let self, self.shown === bar, !bar.isVisible, !self.stays, AppState.shared.pendingApproval == nil else { return }
                self.close()
            }
        }
    }

    private func close() {
        hiding = nil
        if let shown { SystemTouchBar.shared?.dismiss(shown) }
        shown = nil
    }

    private func approvalChanged(_ id: UUID?) {
        if id != nil {
            // Made again for each one. The bar the user had opened stays theirs once the question is answered.
            if shown?.isVisible != true { cameAlone = !stays }
            present()
        } else if cameAlone {
            cameAlone = false
            close()
        } else {
            refresh()
        }
    }

    /// The buttons are made again only when there are others to show.
    private func refresh() {
        guard let shown, shown.isVisible else { return }
        let wanted = identifiers
        if shown.defaultItemIdentifiers != wanted { shown.defaultItemIdentifiers = wanted }
        for id in wanted {
            guard let view = shown.item(forIdentifier: id)?.view else { continue }
            fill(view)
        }
    }

    // MARK: What it shows

    func makeBar() -> NSTouchBar {
        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = identifiers
        return bar
    }

    private var identifiers: [NSTouchBarItem.Identifier] {
        if AppState.shared.pendingApproval != nil { return [.nookAsk, .flexibleSpace, .nookDeny, .nookAllow] }
        // Before it is arranged, the offer takes the place of the music and the volume: there is no room for both.
        let pieces = isOffered ? pieces.filter { [.mark, .usage, .space].contains($0.widget) } : pieces
        return pieces.filter(hasContent).map { $0.widget == .space ? .flexibleSpace : .init("nook.piece.\($0.id.uuidString)") }
            + (isOffered ? [.nookArrange] : [])
    }

    private func piece(_ id: NSTouchBarItem.Identifier) -> TouchBarPiece? {
        guard id.rawValue.hasPrefix("nook.piece.") else { return nil }
        return pieces.first { id.rawValue.hasSuffix($0.id.uuidString) }
    }

    /// Nothing rather than an empty button or a wrong number.
    private func hasContent(_ piece: TouchBarPiece) -> Bool {
        switch piece.widget {
        case .usage:             return quota != nil
        case .track, .controls:  return NotchMediaCenter.shared.currentState.hasTrack
        case .volume:            return AudioManager.shared.defaultOutputDevice != nil
        case .brightness:        return ScreenBrightness.level != nil
        case .battery:           return NotchBatteryMonitor.shared.hasBattery
        case nil:                return piece.action != nil
        default:                 return true
        }
    }

    /// The usage the closed notch follows; nothing when it is not known.
    var quota: AIProviderSnapshot? {
        let usage = AIUsageManager.shared
        return [usage.compactActiveSnapshot, usage.snapshots[.claude]].compactMap { $0 }.first(where: \.isQuotaKnown)
    }

    nonisolated func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        MainActor.assumeIsolated {
            let item = NSCustomTouchBarItem(identifier: identifier)
            if let piece = piece(identifier) {
                item.view = view(for: piece)
                item.customizationLabel = piece.title
                return item
            }
            let asking = AppState.shared.pendingApproval, plan = asking?.tool == "ExitPlanMode"
            switch identifier {
            case .nookArrange:
                item.view = key(#selector(arrange), tr("Personnaliser")) { TouchBarPill(text: tr("Personnaliser"), symbol: "slider.horizontal.3") }
            case .nookAsk:
                guard let asking else { return nil }
                item.view = key(#selector(openNotch), tr("Ouvrir l’encoche")) { TouchBarAsk(asking: asking) }
            case .nookDeny, .nookAllow:
                let allows = identifier == .nookAllow
                let title = allows ? (plan ? tr("Valider chaque étape") : tr("Accepter")) : (plan ? tr("Modifier") : tr("Refuser"))
                let button = key(allows ? #selector(allow) : #selector(deny), title) { TouchBarAnswer(title: title, primary: allows) }
                // The answer is for the request read here, never the next one that took its place.
                button.identifier = asking.map { .init($0.id.uuidString) }
                item.view = button
            default: return nil
            }
            return item
        }
    }

    private func key<Face: View>(_ action: Selector, _ label: String, @ViewBuilder _ face: () -> Face) -> TouchBarKey {
        TouchBarKey(label, target: self, action: action, face: AnyView(face()))
    }

    /// A piece, drawn with the notch's own views. The Hub's preview uses it too.
    func view(for piece: TouchBarPiece) -> NSView {
        let view: NSView
        switch piece.widget {
        case .mark:     view = key(#selector(openNotch), tr("Ouvrir l’encoche")) { MarkMochiAvatar(size: 28, viewOverride: .overview).frame(width: 40) }
        case .usage:    view = key(#selector(openUsage), tr("Usage IA")) { TouchBarUsage() }
        case .track:    view = key(#selector(openPlayer), tr("Ouvrir la musique")) { TouchBarTrack() }
        case .timer:    view = key(#selector(pressTimer), tr("Minuteur")) { TouchBarTimer() }
        case .capture:  view = key(#selector(capture), piece.title) { TouchBarChip(symbol: piece.symbol) }
        case .battery:  view = TouchBarFace(AnyView(TouchBarBattery()))
        case .clock:    view = TouchBarFace(AnyView(TouchBarTime()))
        case .controls:
            let row = NSStackView(views: [
                key(#selector(previous), tr("Précédent")) { TouchBarTransport(symbol: "backward.fill", size: 14) },
                key(#selector(playPause), tr("Lecture ou pause")) { TouchBarTransport(symbol: nil, size: 19) },
                key(#selector(next), tr("Suivant")) { TouchBarTransport(symbol: "forward.fill", size: 14) },
            ])
            row.spacing = 0
            view = row
        case .volume:     view = TouchBarLevel(.volume, target: self, action: #selector(setVolume))
        case .brightness: view = TouchBarLevel(.brightness, target: self, action: #selector(setBrightness))
        case .apps:       view = TouchBarApps()
        case .space:      view = NSView()
        case nil:
            let button = key(#selector(pressPiece), piece.title) { TouchBarAction(piece: piece) }
            button.identifier = .init(piece.id.uuidString)
            view = button
        }
        fill(view)
        return view
    }

    /// What SwiftUI does not keep up to date by itself.
    private func fill(_ view: NSView) {
        switch view {
        case let level as TouchBarLevel: level.reload()
        case let apps as TouchBarApps:   apps.reload()
        default: break
        }
    }

    private static var markIcon: NSImage {
        NSImage(named: "MenuBarIcon") ?? NSImage(systemSymbolName: "cat.fill", accessibilityDescription: nil) ?? NSImage()
    }

    private var isPlan: Bool { AppState.shared.pendingApproval?.tool == "ExitPlanMode" }

    // MARK: What its buttons do

    @objc private func openNotch() { NotificationCenter.default.post(name: .nookOpenNotch, object: nil) }
    @objc private func openUsage() { FlowHubController.shared.show(.markChatAI) }
    @objc private func arrange() { FlowHubController.shared.show(.touchBar) }
    @objc private func openPlayer() { NotchMediaCenter.shared.currentState.onOpenApp() }
    @objc private func previous() { NotchMediaCenter.shared.currentState.onPrevious() }
    @objc private func playPause() { NotchMediaCenter.shared.currentState.onPlayPause() }
    @objc private func next() { NotchMediaCenter.shared.currentState.onNext() }
    @objc private func capture() { ScreenshotOverlayManager.shared.startCapture() }
    @objc private func setVolume(_ sender: NSSlider) {
        if let out = AudioManager.shared.defaultOutputDevice { AudioManager.shared.setDeviceVolume(out, volume: sender.floatValue) }
    }
    @objc private func setBrightness(_ sender: NSSlider) { ScreenBrightness.level = sender.floatValue }
    @objc private func pressTimer() {
        let clock = NotchClock.shared
        if clock.ringing != nil { clock.stopRinging() } else if clock.timerEnd != nil { clock.pauseTimer() } else { clock.startTimer() }
    }
    @objc private func pressPiece(_ sender: NSButton) {
        guard let action = pieces.first(where: { $0.id.uuidString == sender.identifier?.rawValue })?.action else { return }
        if action.kind == .page {
            NotificationCenter.default.post(name: .nookOpenNotch, object: IslandView(rawValue: action.value))
        } else {
            FloatingButtons.shared.press(action, state: .shared)
        }
    }
    @objc private func deny(_ sender: NSButton) { answer(isPlan ? "plan_change" : "deny", sender) }
    @objc private func allow(_ sender: NSButton) { answer(isPlan ? "plan_default" : "allow", sender) }

    private func answer(_ decision: String, _ sender: NSButton) {
        guard let id = sender.identifier.flatMap({ UUID(uuidString: $0.rawValue) }),
              id == AppState.shared.pendingApproval?.id else { return }
        HookServer.shared.sendApprovalDecision(decision, for: id)
    }
}

private extension NSTouchBarItem.Identifier {
    static let nookMark = Self("io.github.originels.nook.mark")
    static let nookAsk = Self("io.github.originels.nook.ask")
    static let nookDeny = Self("io.github.originels.nook.deny")
    static let nookAllow = Self("io.github.originels.nook.allow")
    static let nookArrange = Self("io.github.originels.nook.arrange")
}

extension Notification.Name {
    /// Opens the notch, on the IslandView given as the object if there is one.
    static let nookOpenNotch = Notification.Name("nook.openNotch")
}

// MARK: - macOS's side

/// The Control Strip has no public way in: macOS's own is looked up, and nothing happens without it.
@MainActor
private final class SystemTouchBar {
    static let shared = SystemTouchBar()

    private let setPresence: @convention(c) (CFString, Bool) -> Void
    private let addTray = NSSelectorFromString("addSystemTrayItem:")
    private let removeTray = NSSelectorFromString("removeSystemTrayItem:")
    private let presentBar = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
    /// Covers the Control Strip too.
    private let presentWide = NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
    private let dismissBar = NSSelectorFromString("dismissSystemModalTouchBar:")

    private init?() {
        guard let library = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_NOW),
              let presence = dlsym(library, "DFRElementSetControlStripPresenceForIdentifier") else { return nil }
        setPresence = unsafeBitCast(presence, to: (@convention(c) (CFString, Bool) -> Void).self)
        guard NSTouchBarItem.responds(to: addTray), NSTouchBarItem.responds(to: removeTray),
              NSTouchBar.responds(to: presentBar), NSTouchBar.responds(to: dismissBar) else { return nil }
        if let closeBox = dlsym(library, "DFRSystemModalShowsCloseBoxWhenFrontMost") {
            unsafeBitCast(closeBox, to: (@convention(c) (Bool) -> Void).self)(true)
        }
    }

    func add(_ item: NSTouchBarItem) {
        _ = (NSTouchBarItem.self as AnyObject).perform(addTray, with: item)
        setPresence(item.identifier.rawValue as CFString, true)
    }

    func remove(_ item: NSTouchBarItem) {
        setPresence(item.identifier.rawValue as CFString, false)
        _ = (NSTouchBarItem.self as AnyObject).perform(removeTray, with: item)
    }

    func present(_ bar: NSTouchBar, from id: NSTouchBarItem.Identifier, wide: Bool) {
        if wide, let method = class_getClassMethod(NSTouchBar.self, presentWide) {
            typealias Present = @convention(c) (AnyObject, Selector, NSTouchBar, Int64, NSString) -> Void
            unsafeBitCast(method_getImplementation(method), to: Present.self)(NSTouchBar.self, presentWide, bar, 1, id.rawValue as NSString)
            return
        }
        _ = (NSTouchBar.self as AnyObject).perform(presentBar, with: bar, with: id.rawValue as NSString)
    }

    func dismiss(_ bar: NSTouchBar) {
        _ = (NSTouchBar.self as AnyObject).perform(dismissBar, with: bar)
    }
}
#endif
