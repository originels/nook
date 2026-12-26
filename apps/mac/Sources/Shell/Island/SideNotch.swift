import AppKit
import Combine
import SwiftUI

// MARK: - SideNotch
// The volume, the brightness and the other short messages come out of the screen's edge, like a
// second notch, instead of a small bubble under the first one. Set in the Hub ("Organiser l'encoche").

@MainActor
final class SideNotch: ObservableObject {
    static let shared = SideNotch()

    enum Height: String, CaseIterable, Identifiable {
        case top, middle, bottom
        var id: String { rawValue }
        var title: String { self == .top ? tr("Haut") : self == .middle ? tr("Milieu") : tr("Bas") }
    }

    @Published var isOn = defaults.object(forKey: "nook.side.on") as? Bool ?? true { didSet { Self.defaults.set(isOn, forKey: "nook.side.on") } }
    @Published var onRight = defaults.object(forKey: "nook.side.right") as? Bool ?? true {
        didSet { Self.defaults.set(onRight, forKey: "nook.side.right"); example() }
    }
    @Published var height = Height(rawValue: defaults.string(forKey: "nook.side.height") ?? "") ?? .middle {
        didSet { Self.defaults.set(height.rawValue, forKey: "nook.side.height"); example() }
    }
    /// The volume's bar upright, or lying down.
    @Published var upright = defaults.object(forKey: "nook.side.upright") as? Bool ?? true {
        didSet { Self.defaults.set(upright, forKey: "nook.side.upright"); example() }
    }
    /// The volume and the brightness inside the closed notch, in place of the usage, while they change.
    @Published var inNotch = defaults.object(forKey: "nook.side.inNotch") as? Bool ?? false {
        didSet { Self.defaults.set(inNotch, forKey: "nook.side.inNotch") }
    }
    /// The level the closed notch shows right now (only with `inNotch`).
    @Published fileprivate(set) var notchLevel: AudioHUDPayload?
    private var notchHiding: Task<Void, Never>?

    /// Where the volume and the brightness show: the screen's edge, the notch, or under it.
    enum Place: String, CaseIterable, Identifiable {
        case edge, notch, below
        var id: String { rawValue }
        var title: String {
            switch self {
            case .edge:  return tr("Bord de l’écran")
            case .notch: return tr("Dans l’encoche")
            case .below: return tr("Sous l’encoche")
            }
        }
    }

    var place: Place {
        get { inNotch ? .notch : (isOn ? .edge : .below) }
        set {
            inNotch = newValue == .notch
            isOn = newValue == .edge
            if newValue != .below { example() }
        }
    }

    /// Nook's own notch can be on that edge: the messages then come from the other one.
    var isRight: Bool {
        guard IslandPlacement.current == .edge, IslandPlacement.spot.isSide else { return onRight }
        return IslandPlacement.spot.edge == .left
    }
    @Published fileprivate(set) var message: AudioHUDPayload?
    @Published fileprivate(set) var isOut = false

    private static let defaults = UserDefaults.standard
    private var panel: NSPanel?
    private var hiding: Task<Void, Never>?
    private var watches: Set<AnyCancellable> = []

    func start() {
        guard watches.isEmpty else { return }
        AudioManager.shared.$hudPayload.compactMap { $0 }.sink { [weak self] in self?.show($0) }.store(in: &watches)
        let media = NotchMediaCenter.shared
        media.trackChanges.receive(on: DispatchQueue.main).sink { [weak self] in
            let track = media.currentState
            guard track.hasTrack else { return }
            self?.show(AudioHUDPayload(iconName: "music.note", title: track.title, subtitle: track.artist, level: 0, isMuted: false,
                                       isTrack: true, timestamp: .now), for: 2.8)
        }.store(in: &watches)
        let battery = NotchBatteryMonitor.shared
        // Closed, the notch shows its own red battery.
        battery.$lowBatteryAlertVisible.removeDuplicates().filter { $0 && AppState.shared.mode == .expanded }.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.say(icon: "battery.25", tr("Batterie faible"), "\(battery.level) %", for: 4)
        }.store(in: &watches)
        ScreenBrightness.watch { [weak self] level in
            self?.show(AudioHUDPayload(iconName: level < 0.5 ? "sun.min.fill" : "sun.max.fill", title: tr("Luminosité"), subtitle: "",
                                       level: level, isMuted: false, hasLevel: true, timestamp: .now))
        }
    }

    func example() {
        let out = AudioManager.shared.defaultOutputDevice
        show(AudioHUDPayload(iconName: "speaker.wave.2.fill", title: out?.name ?? "Volume", subtitle: "", level: out?.volume ?? 0.5,
                             isMuted: out?.isMuted ?? false, hasLevel: true, timestamp: .now))
    }

    private func say(icon: String, _ title: String, _ detail: String, for seconds: Double) {
        show(AudioHUDPayload(iconName: icon, title: title, subtitle: detail, level: 0, isMuted: false, timestamp: .now), for: seconds)
    }

    func show(_ new: AudioHUDPayload, for seconds: Double? = nil) {
        if inNotch, new.hasLevel, AppState.shared.mode != .expanded {
            notchLevel = new
            notchHiding?.cancel()
            notchHiding = Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds ?? 1.6))
                guard !Task.isCancelled else { return }
                self?.notchLevel = nil
            }
            return
        }
        guard isOn else { return }
        // An AI's preview stays its five seconds: only the volume and the brightness come before it.
        if isOut, let message, message.isAgent, !new.isAgent, !new.hasLevel { return }
        message = new
        let panel = panel ?? makePanel()
        self.panel = panel
        let screen = IslandWindowController.islandScreen().frame, size = SideNotchView.room
        let y: CGFloat = switch height {
        case .top:    screen.maxY - screen.height * 0.2
        case .middle: screen.midY
        case .bottom: screen.minY + screen.height * 0.2
        }
        panel.setFrame(NSRect(x: isRight ? screen.maxX - size.width : screen.minX, y: y - size.height / 2,
                              width: size.width, height: size.height), display: false)
        panel.ignoresMouseEvents = !new.isAgent
        panel.orderFrontRegardless()
        // Out on the next turn, once the view is on screen: it slides instead of appearing.
        DispatchQueue.main.async { self.isOut = true }
        hiding?.cancel()
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds ?? (new.hasLevel ? 1.6 : 2.4)))
            guard !Task.isCancelled else { return }
            self?.isOut = false
            self?.panel?.ignoresMouseEvents = true
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.panel?.orderOut(nil)
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: SideNotchView(side: self).preferredColorScheme(.dark).liveLanguage())
        return panel
    }
}

struct SideNotchView: View {
    @ObservedObject var side: SideNotch

    /// The window, a little larger than the shape for its shadow.
    static let room = CGSize(width: 300, height: 220)

    var body: some View {
        ZStack(alignment: side.isRight ? .trailing : .leading) {
            Color.clear
            if let message = side.message {
                SideNotchContent(message: message, onRight: side.isRight, upright: side.upright)
                    .onTapGesture {
                        guard message.isAgent else { return }
                        AgentAlerts.shared.openApp()
                        side.isOut = false
                    }
                    // Only the slide is animated: the shape never grows or shrinks on its way.
                    .animation(.spring(response: 0.4, dampingFraction: 0.86)) {
                        $0.offset(x: side.isOut ? 0 : (side.isRight ? 1 : -1) * Self.room.width)
                    }
            }
        }
        .ignoresSafeArea()
    }
}

struct SideNotchContent: View {
    let message: AudioHUDPayload
    let onRight: Bool
    var upright = true
    @ObservedObject private var media = NotchMediaCenter.shared

    private var level: CGFloat { message.isMuted || !message.level.isFinite ? 0 : min(1, max(0, CGFloat(message.level))) }

    var body: some View {
        Group { if !message.hasLevel { text } else if upright { bar } else { lyingBar } }
            .foregroundColor(.white)
            .padding(.vertical, SideNotchShape.flare)
            .background(SideNotchShape(onRight: onRight).fill(.black).shadow(color: .black.opacity(0.4), radius: 8))
    }

    /// The volume or the brightness: a bar that goes up and down, without a word.
    private var bar: some View {
        VStack(spacing: 10) {
            Capsule().fill(Color.white.opacity(0.18))
                .overlay(alignment: .bottom) {
                    GeometryReader { room in
                        Rectangle().fill(Color.white)
                            .frame(height: room.size.height * level)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
                .clipShape(Capsule())
                .frame(width: 8, height: 120)
                .animation(.spring(response: 0.28, dampingFraction: 0.8), value: level)
            Image(systemName: message.iconName)
                .font(.system(size: 13, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 22, height: 16)
        }
        .padding(.vertical, 16)
        .frame(width: 42)
        .accessibilityElement()
        .accessibilityLabel(message.title)
        .accessibilityValue("\(Int((level * 100).rounded())) %")
    }

    private var lyingBar: some View {
        HStack(spacing: 10) {
            Image(systemName: message.iconName)
                .font(.system(size: 13, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 22, height: 16)
            Capsule().fill(Color.white.opacity(0.18))
                .overlay(alignment: .leading) {
                    GeometryReader { room in Rectangle().fill(Color.white).frame(width: room.size.width * level) }
                }
                .clipShape(Capsule())
                .frame(width: 120, height: 8)
                .animation(.spring(response: 0.28, dampingFraction: 0.8), value: level)
        }
        .padding(.horizontal, 16)
        .frame(height: 42)
        .accessibilityElement()
        .accessibilityLabel(message.title)
        .accessibilityValue("\(Int((level * 100).rounded())) %")
    }

    /// The cover comes a moment after the title: it is read from the player, not from the message.
    private var cover: some View {
        let track = media.currentState
        return ZStack {
            Color.white.opacity(0.1)
            if track.title == message.title, let image = track.artwork {
                Image(nsImage: image).resizable().scaledToFill().frame(width: 38, height: 38).transition(.opacity)
            } else {
                Image(systemName: "music.note").font(.system(size: 15, weight: .semibold))
            }
        }
        .frame(width: 38, height: 38)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .animation(.easeOut(duration: 0.2), value: track.artwork == nil)
    }

    private var text: some View {
        HStack(spacing: 12) {
            if message.isTrack {
                cover
            } else if let provider = message.provider {
                AIProviderLogoView(provider: provider, size: 20).frame(width: 24)
            } else {
                Image(systemName: message.iconName)
                    .font(.system(size: 17, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 24)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(message.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                if !message.subtitle.isEmpty {
                    Text(message.subtitle).font(.system(size: 11)).foregroundColor(.white.opacity(0.6)).lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(width: 190, alignment: .leading)
        }
        .padding(.leading, onRight ? 18 : 14)
        .padding(.trailing, onRight ? 14 : 18)
        .frame(height: 52)
    }
}

/// The notch's own shape, turned so that it hangs from the left or the right edge.
struct SideNotchShape: Shape {
    static let flare: CGFloat = 8
    let onRight: Bool

    func path(in rect: CGRect) -> Path {
        let notch = NookNotchShape(topCornerRadius: Self.flare, bottomCornerRadius: 18)
            .path(in: CGRect(x: 0, y: 0, width: rect.height, height: rect.width))
        // (x along the edge, y away from it) → (away from the edge, along it)
        let turn = onRight
            ? CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: rect.maxX, ty: rect.minY)
            : CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: rect.minX, ty: rect.minY)
        return notch.applying(turn)
    }
}

// MARK: - Brightness

/// macOS tells when the brightness of the Mac's own screen changes (a private call: nothing happens
/// if it is no longer there).
@MainActor
enum ScreenBrightness {
    private typealias Read = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Register = @convention(c) (CGDirectDisplayID, CGDirectDisplayID, CFNotificationCallback) -> Int32
    private static var read: Read?
    private static var changed: ((Float) -> Void)?
    private static var display: CGDirectDisplayID = 0
    /// The level when the current change began, and when that was.
    private static var from: (level: Float, at: Date)?
    private static var last: Float = 0

    private typealias Write = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let panel: (id: CGDirectDisplayID, read: Read, write: Write)? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let read = dlsym(library, "DisplayServicesGetBrightness"),
              let write = dlsym(library, "DisplayServicesSetBrightness") else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: 8), count: UInt32 = 0
        CGGetActiveDisplayList(8, &ids, &count)
        guard let own = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }) else { return nil }
        return (own, unsafeBitCast(read, to: Read.self), unsafeBitCast(write, to: Write.self))
    }()

    /// The brightness of the Mac's own screen, 0…1; nil when it cannot be read.
    static var level: Float? {
        get {
            var value: Float = 0
            guard let panel, panel.read(panel.id, &value) == 0 else { return nil }
            return value
        }
        set { if let newValue, let panel { _ = panel.write(panel.id, min(1, max(0, newValue))) } }
    }

    static func watch(_ onChange: @escaping (Float) -> Void) {
        guard changed == nil, let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let read = dlsym(library, "DisplayServicesGetBrightness"),
              let register = dlsym(library, "DisplayServicesRegisterForBrightnessChangeNotifications") else { return }
        var ids = [CGDirectDisplayID](repeating: 0, count: 8), count: UInt32 = 0
        CGGetActiveDisplayList(8, &ids, &count)
        guard let own = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }) else { return }
        (display, changed) = (own, onChange)
        self.read = unsafeBitCast(read, to: Read.self)
        _ = self.read?(own, &last)
        _ = unsafeBitCast(register, to: Register.self)(own, own) { _, _, _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { ScreenBrightness.moved() } }
        }
    }

    /// The light sensor changes it slowly, little by little: only a quick change is shown, the keys' or the slider's.
    private static func moved() {
        var level: Float = 0
        guard let read, read(display, &level) == 0 else { return }
        let now = Date()
        let start = from.flatMap { now.timeIntervalSince($0.at) < 0.6 ? $0 : nil } ?? (level: last, at: now)
        (from, last) = (start, level)
        if abs(level - start.level) >= 0.04 {
            from = (level, now)
            changed?(level)
        }
    }
}
