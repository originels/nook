import AppKit
import SwiftUI
import LocalAuthentication

// MARK: - Nook Dynamic Notch Shape

/// Smooth macOS notch geometry with top concave bezel flares
/// (`topCornerRadius`) and rounded bottom corners (`bottomCornerRadius`), both animatable.
struct NookNotchShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    init(topCornerRadius: CGFloat = 6, bottomCornerRadius: CGFloat = 14) {
        self.topCornerRadius = topCornerRadius
        self.bottomCornerRadius = bottomCornerRadius
    }

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let topR = max(0, min(topCornerRadius, rect.width / 4))
        let botR = max(0, min(bottomCornerRadius, min(rect.width / 2 - topR, rect.height / 2)))

        path.move(to: CGPoint(x: rect.minX, y: rect.minY))

        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR, y: rect.minY + topR),
            control: CGPoint(x: rect.minX + topR, y: rect.minY)
        )

        path.addLine(to: CGPoint(x: rect.minX + topR, y: rect.maxY - botR))

        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR + botR, y: rect.maxY),
            control: CGPoint(x: rect.minX + topR, y: rect.maxY)
        )

        path.addLine(to: CGPoint(x: rect.maxX - topR - botR, y: rect.maxY))

        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - topR, y: rect.maxY - botR),
            control: CGPoint(x: rect.maxX - topR, y: rect.maxY)
        )

        path.addLine(to: CGPoint(x: rect.maxX - topR, y: rect.minY + topR))

        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - topR, y: rect.minY)
        )

        path.closeSubpath()
        return path
    }
}

// MARK: - Monochrome Audio Spectrum Waves (pure SwiftUI)

struct NookMusicBarsView: View {
    let isPlaying: Bool
    let tint: Color
    var width: CGFloat = 16
    var height: CGFloat = 14
    var barWidth: CGFloat = 2.2
    var barSpacing: CGFloat = 2

    var body: some View {
        MusicBars(isPlaying: isPlaying, tint: NSColor(tint), bar: CGSize(width: barWidth, height: height), spacing: barSpacing)
            .frame(width: width, height: height)
    }
}

/// The bars themselves, moved by Core Animation: SwiftUI drew the whole notch again eight times a second for them.
private struct MusicBars: NSViewRepresentable {
    let isPlaying: Bool
    let tint: NSColor
    let bar: CGSize
    let spacing: CGFloat

    func makeNSView(context: Context) -> Bars { Bars() }
    func updateNSView(_ view: Bars, context: Context) { view.show(self) }

    final class Bars: NSView {
        private let bars = (0..<4).map { _ in CALayer() }
        private var shown: MusicBars?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            bars.forEach { layer?.addSublayer($0) }
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func show(_ new: MusicBars) {
            let same = shown.map { $0.isPlaying == new.isPlaying && $0.tint == new.tint && $0.bar == new.bar } ?? false
            guard !same else { return }
            shown = new
            needsLayout = true
        }

        // A layer taken off the screen loses its animations.
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); needsLayout = true }

        override func layout() {
            super.layout()
            guard let shown else { return }
            let full = shown.bar.width * 4 + shown.spacing * 3
            let low = max(2.5, shown.bar.height * 0.32)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (i, bar) in bars.enumerated() {
                let rest = shown.isPlaying ? shown.bar.height * [0.55, 0.9, 0.7, 0.45][i] : low
                bar.backgroundColor = shown.tint.cgColor
                bar.cornerRadius = shown.bar.width / 2
                bar.bounds = CGRect(x: 0, y: 0, width: shown.bar.width, height: rest)
                bar.position = CGPoint(x: (bounds.width - full) / 2 + shown.bar.width / 2 + CGFloat(i) * (shown.bar.width + shown.spacing),
                                       y: bounds.midY)
                bar.removeAllAnimations()
                guard shown.isPlaying, window != nil else { continue }
                let move = CAKeyframeAnimation(keyPath: "bounds.size.height")
                move.values = [0.35, 1, 0.5, 0.85, 0.35].map { max(3, $0 * shown.bar.height) }
                move.calculationMode = .cubic
                move.duration = [0.98, 0.78, 1.12, 0.86][i]
                move.timeOffset = Double(i) * 0.23
                move.repeatCount = .infinity
                bar.add(move, forKey: "music")
            }
            CATransaction.commit()
        }
    }
}

// MARK: - Closed Notch Content (Music / AI Page + Artwork+Waves / Low Battery iPhone Alert / Idle Mark)

enum ClosedNotchDisplayMode: Equatable {
    case aiWithMusic
    case aiQuota
    case music
    case idleMark

    @MainActor
    static var current: ClosedNotchDisplayMode {
        let media = NotchMediaCenter.shared.closedState
        let usage = AIUsageManager.shared
        // The Usage IA plugin: without it, no quota on the closed notch.
        let aiActive = PluginRegistry.shared.isInstalled("ai")
            && (usage.isAIPageActive || (usage.compactDisplayMode == .alwaysPrimary && usage.compactActiveSnapshot != nil))
        if aiActive {
            return media.hasTrack ? .aiWithMusic : .aiQuota
        }
        if media.hasTrack {
            return .music
        }
        return .idleMark
    }

    @MainActor
    static func closedWidth(physicalNotchWidth nw: CGFloat, height nh: CGFloat) -> CGFloat {
        nw + 96
    }
}

struct NookClosedNotchView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var media = NotchMediaCenter.shared
    @ObservedObject private var usage = AIUsageManager.shared
    @ObservedObject private var battery = NotchBatteryMonitor.shared
    @ObservedObject private var cfg = FeatureConfigManager.shared
    @ObservedObject private var side = SideNotch.shared
    @ObservedObject private var stocks = StockWatch.shared
    @ObservedObject private var weather = WeatherStore.shared
    @ObservedObject private var profiles = ProfileStore.shared

    let width: CGFloat
    let height: CGFloat
    let physicalNotchWidth: CGFloat
    /// On the lock screen: Mark, or the music, on the left and the padlock on the right.
    var locked = false
    /// The Mac has just been unlocked: the padlock opens.
    var unlocking = false
    /// On the left or right edge of the screen: one half above the other.
    var vertical = false

    private static let leftWingTransition: AnyTransition = .asymmetric(
        insertion: .move(edge: .trailing).combined(with: .scale(scale: 0.84)).combined(with: .opacity),
        removal: .move(edge: .trailing).combined(with: .scale(scale: 0.84)).combined(with: .opacity)
    )

    private static let rightWingTransition: AnyTransition = .asymmetric(
        insertion: .move(edge: .leading).combined(with: .scale(scale: 0.84)).combined(with: .opacity),
        removal: .move(edge: .leading).combined(with: .scale(scale: 0.84)).combined(with: .opacity)
    )

    private var activeMedia: NotchMediaState { media.closedState }

    private var displayMode: ClosedNotchDisplayMode {
        guard locked else { return .current }
        return activeMedia.hasTrack ? .music : .idleMark
    }

    private var trackKey: String {
        let m = activeMedia
        guard m.hasTrack else { return "none" }
        return "\(m.title)|\(m.artist)"
    }

    private var leftTransitionKey: String {
        switch displayMode {
        case .aiWithMusic, .music:
            return "media:\(trackKey)"
        case .aiQuota:
            return "aiQuota"
        case .idleMark:
            return "idleAvatar"
        }
    }

    private var rightTransitionKey: String {
        switch displayMode {
        case .aiWithMusic, .aiQuota:
            let pid = usage.compactActiveSnapshot?.id.rawValue ?? "antigravity"
            return "ai:\(pid)"
        case .music:
            return "music"
        case .idleMark:
            return "idleNook"
        }
    }

    /// Equal side wing width flanking the centered physical camera notch cutout.
    private var wingWidth: CGFloat {
        vertical ? width : max(20, (width - physicalNotchWidth - 12) / 2)
    }
    private var wingHeight: CGFloat { vertical ? (height - physicalNotchWidth - 12) / 2 : height }
    /// The height what is in the halves is drawn for.
    private var lineHeight: CGFloat { vertical ? 32 : height }

    var body: some View {
        (vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))) {
            ZStack(alignment: .center) {
                leftWing
            }
            .frame(width: wingWidth, height: wingHeight, alignment: .center)
            .clipped()
            .animation(.spring(response: 0.36, dampingFraction: 0.84), value: displayMode)
            .animation(.spring(response: 0.34, dampingFraction: 0.86), value: leftTransitionKey)
            .animation(.spring(response: 0.3, dampingFraction: 0.86), value: levelShown != nil)

            Spacer()
                .frame(width: vertical ? width : physicalNotchWidth, height: vertical ? physicalNotchWidth : height)

            ZStack(alignment: .center) {
                rightWing
            }
            .frame(width: wingWidth, height: wingHeight, alignment: .center)
            .clipped()
            .animation(.spring(response: 0.36, dampingFraction: 0.84), value: displayMode)
            .animation(.spring(response: 0.34, dampingFraction: 0.86), value: rightTransitionKey)
            .animation(.spring(response: 0.3, dampingFraction: 0.86), value: levelShown != nil)
        }
        .frame(width: width, height: height, alignment: .center)
        .contentShape(Rectangle())
        .contextMenu { if !locked { NotchPositionMenu(state: state) } }
    }

    // MARK: - Left Wing

    /// The volume or the brightness while it changes (Hub › Organiser l’encoche › Dans l’encoche).
    private var levelShown: AudioHUDPayload? {
        locked || state.faceIDScanState != .idle ? nil : side.notchLevel
    }

    @ViewBuilder
    private var leftWing: some View {
        mainLeftWing
    }

    @ViewBuilder
    private var mainLeftWing: some View {
        switch displayMode {
        case .aiWithMusic, .music:
            let m = activeMedia
            let showMiniWaves = (displayMode == .aiWithMusic)
            let artSize = showMiniWaves ? max(18, min(25, lineHeight - 8)) : max(16, min(24, lineHeight - 10))
            ZStack(alignment: .bottomTrailing) {
                albumArtThumbnail(media: m, size: artSize)

                if showMiniWaves {
                    // Mini colored waves overlay in the bottom-right corner of the artwork
                    NookMusicBarsView(
                        isPlaying: m.isPlaying,
                        tint: m.isPlaying ? m.effectiveTint : Color.gray,
                        width: 10,
                        height: 7,
                        barWidth: 1.5,
                        barSpacing: 1.1
                    )
                    .padding(.horizontal, 2.5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(Color.black)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                    )
                    .offset(x: 3, y: 2)
                    .transition(.scale(scale: 0.45, anchor: .bottomTrailing).combined(with: .opacity))
                }
            }
            .frame(width: showMiniWaves ? artSize + 6 : artSize, height: showMiniWaves ? artSize + 4 : artSize)
            .animation(.spring(response: 0.32, dampingFraction: 0.84), value: showMiniWaves)
            .id("left-media-\(trackKey)")
            .transition(Self.leftWingTransition)

        case .aiQuota:
            idleAvatar
                .id(profiles.markSleeps ? "left-aiQuota-asleep" : "left-aiQuota")
                .transition(Self.leftWingTransition)

        case .idleMark:
            idleAvatar
                .id(profiles.markSleeps ? "left-idle-asleep" : "left-idle-avatar")
                .transition(Self.leftWingTransition)
            .contextMenu {
                #if !APPSTORE
                Button(tr("Renommer %1$@…", cfg.displayAvatarName)) {
                    FlowHubController.shared.show(.modules)
                }
                Button(tr("Ouvrir Nook Hub")) {
                    FlowHubController.shared.show(.explorer)
                }
                #endif
                if !locked { NotchPositionMenu(state: state) }
            }
        }
    }

    /// Mark, or a small moon while a profile (mode Concentration) lets him sleep.
    @ViewBuilder
    private var idleAvatar: some View {
        if profiles.markSleeps {
            Image(systemName: "moon.zzz.fill")
                .font(.system(size: max(11, min(14, lineHeight - 14)), weight: .semibold))
                .foregroundColor(Color(hex: "#F5F6F8").opacity(0.75))
                .transition(Self.leftWingTransition)
        } else {
            MarkMochiAvatar(size: max(16, min(22, lineHeight - 10)))
        }
    }

    // MARK: - Right Wing

    @ViewBuilder
    private var rightWing: some View {
        if state.faceIDScanState != .idle {
            Image(systemName: state.faceIDScanState == .verified ? "checkmark.circle.fill"
                  : state.faceIDScanState == .failed ? "xmark.circle.fill" : "faceid")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color(hex: "#F5F6F8"))
                .symbolEffect(.pulse, isActive: state.faceIDScanState == .scanning)
                .id("right-faceid")
                .transition(Self.rightWingTransition)
        } else if let level = levelShown {
            NotchLevelGauge(icon: level.iconName, level: Double(level.level), muted: level.isMuted)
                .id("right-level")
                .transition(Self.rightWingTransition)
        } else if locked {
            LockedPadlock(unlocking: unlocking)
                .id("right-locked")
                .transition(Self.rightWingTransition)
        } else {
            RightTurns(battery: battery.iconVisible ? battery.level : nil) { baseRight }
        }
    }

    /// What the right side shows on its own: the usage, the music or the name.
    @ViewBuilder
    private var baseRight: some View {
        Group {
            if profiles.closedNotch == .nothing {
                // A profile (mode Concentration) keeps the right side empty.
                Color.clear.frame(width: 1, height: 1)
                    .id("right-profile-nothing")
            } else if profiles.closedNotch == .weather, PluginRegistry.shared.isInstalled("weather"), weather.forecast != nil {
                WeatherNotchBadge(height: lineHeight)
                    .id("right-weather")
                    .transition(Self.rightWingTransition)
            } else if profiles.closedNotch == .stocks, PluginRegistry.shared.isInstalled("stocks"),
                      let ticker = stocks.notchTicker ?? stocks.symbols.first {
                NotchTickerView(id: ticker, height: lineHeight)
                    .id("right-ticker-\(ticker)")
                    .transition(Self.rightWingTransition)
            } else if PluginRegistry.shared.isInstalled("stocks"), let ticker = stocks.notchTicker {
                // A price chosen in the Hub (Bourse › Dans l’encoche fermée) takes the place.
                NotchTickerView(id: ticker, height: lineHeight)
                    .id("right-ticker-\(ticker)")
                    .transition(Self.rightWingTransition)
            } else if PluginRegistry.shared.isInstalled("weather"), weather.inClosedNotch, weather.forecast != nil {
                // The weather of the chosen city (Météo › Dans l’encoche fermée).
                WeatherNotchBadge(height: lineHeight)
                    .id("right-weather")
                    .transition(Self.rightWingTransition)
            } else {
            switch displayMode {
            case .aiWithMusic, .aiQuota:
                let snap = usage.compactActiveSnapshot ?? usage.antigravitySnapshot
                CompactNotchSpeedometerView(snapshot: snap, showValue: usage.compactShowValue)
                .id("right-ai-\(snap.id.rawValue)")
                .transition(Self.rightWingTransition)

            case .music:
                let m = activeMedia
                NookMusicBarsView(
                    isPlaying: m.isPlaying,
                    tint: m.isPlaying ? m.effectiveTint : Color.gray
                )
                .id("right-music")
                .transition(Self.rightWingTransition)

            case .idleMark:
                Text("Nook")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundColor(Color(hex: "#F5F6F8"))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .id("right-idle-nook")
                    .transition(Self.rightWingTransition)
                    .contextMenu {
                        #if !APPSTORE
                        Button(tr("Ouvrir Nook Hub")) {
                            FlowHubController.shared.show(.explorer)
                        }
                        Button(tr("Installation & Autorisations…")) {
                            FlowHubController.shared.show(.setupPermissions)
                        }
                        #endif
                        NotchPositionMenu(state: state)
                    }
            }
            }
        }
    }

    @ViewBuilder
    private func albumArtThumbnail(media m: NotchMediaState, size: CGFloat) -> some View {
        Group {
            if let art = m.artwork {
                Image(nsImage: art)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.black)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
                    Image(systemName: m.symbol)
                        .font(.system(size: max(9, size * 0.5), weight: .semibold))
                        .foregroundColor(m.symbol == "music.note" ? .white : m.accent)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .scaleEffect(m.isPlaying ? 1.0 : 0.9)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: m.isPlaying)
    }
}

/// Low battery: the red icon alone, blinking.
struct BlinkingBattery: View {
    let level: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let dim = !reduceMotion && Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 1
            Image(systemName: level <= 10 ? "battery.0" : "battery.25")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Color(hex: "#FF453A"))
                .opacity(dim ? 0.2 : 1)
                .animation(.easeInOut(duration: 0.4), value: dim)
        }
        .accessibilityLabel(tr("Batterie faible, %1$@ %", level))
    }
}

/// The padlock of the lock screen, in turn with the Touch ID mark on a Mac that has the sensor set up.
struct LockedPadlock: View {
    var unlocking = false
    var touchID = Self.hasTouchID

    private static var hasTouchID: Bool {
        let context = LAContext()
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) && context.biometryType == .touchID
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 3)) { context in
            let finger = !unlocking && touchID && Int(context.date.timeIntervalSinceReferenceDate / 3) % 2 == 1
            Image(systemName: unlocking ? "lock.open.fill" : finger ? "touchid" : "lock.fill")
                .font(.system(size: finger ? 15 : 13, weight: .semibold))
                .foregroundColor(Color(hex: "#F5F6F8"))
                // unlocked: the shackle swings open, with a small bounce
                .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp.byLayer)))
                .symbolEffect(.bounce.up, value: unlocking)
                .animation(.smooth(duration: 0.35), value: finger)
        }
        .accessibilityLabel(tr("Mac verrouillé"))
    }
}

// MARK: - The right side, in turns

/// The agent at work that keeps a list of steps with some left: the one the page shows, else the
/// last one active.
@MainActor
enum NotchAgent {
    static func session(_ feed: LiveCodeFeed) -> LiveSession? {
        let left: (LiveSession) -> Bool = { !$0.pill.isEmpty && $0.isWorking && $0.plan.contains { $0.status != .done } }
        if let shown = feed.shown, left(shown) { return shown }
        return feed.sessions.filter(left).max { $0.lastActive < $1.lastActive }
    }
}

/// The right side of the closed notch: when several things have something to say (a low battery,
/// the AI's steps, the usage), each in turn. A critical battery
/// stays twice as long.
private struct RightTurns<Base: View>: View {
    let battery: Int?
    @ViewBuilder let base: () -> Base
    @ObservedObject private var feed = LiveCodeFeed.shared
    private static var turn: TimeInterval { 2.4 }

    private enum Turn: Hashable { case base, battery, steps }

    var body: some View {
        let session = NotchAgent.session(feed)
        let turns = turns(session)
        if turns.count < 2 {
            base()
        } else {
            TimelineView(.periodic(from: .now, by: Self.turn)) { context in
                let now = context.date
                let slot = Int(now.timeIntervalSinceReferenceDate / Self.turn) % max(1, turns.count)
                let turn = turns.isEmpty ? .base : turns[slot]
                ZStack {
                    view(turn, session: session)
                        .id(turn)
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
                .animation(.easeInOut(duration: 0.35), value: turn)
            }
        }
    }

    private func turns(_ session: LiveSession?) -> [Turn] {
        var all: [Turn] = []
        if let battery { all += battery <= 10 ? [.battery, .battery] : [.battery] }
        if let session {
            all.append(.steps)
        }
        all.append(.base)
        return all
    }

    @ViewBuilder
    private func view(_ turn: Turn, session: LiveSession?) -> some View {
        switch turn {
        case .base: base()
        case .battery: BlinkingBattery(level: battery ?? 0)
        case .steps: if let session { PlanCounter(plan: session.plan) }
        }
    }
}

/// "3/7" under a ring that fills as the steps get done: the same size as the usage counter.
private struct PlanCounter: View {
    let plan: [PlanStep]

    var body: some View {
        let done = plan.filter { $0.status == .done }.count
        let arc: CGFloat = 2.0 / 3.0
        VStack(spacing: -1.5) {
            ZStack {
                Circle().trim(from: 0, to: arc)
                    .stroke(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
                Circle().trim(from: 0, to: arc * CGFloat(done) / CGFloat(max(1, plan.count)))
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
            }
            .rotationEffect(.degrees(150))
            .overlay {
                Image(systemName: "checklist").font(.system(size: 6.5, weight: .bold)).foregroundColor(.white)
            }
            .frame(width: 17, height: 17)
            .frame(width: 24, height: 17)
            Text("\(done)/\(plan.count)")
                .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                .foregroundColor(.white)
                .lineLimit(1)
                .fixedSize()
                .contentTransition(.numericText(value: Double(done)))
                .animation(.spring(response: 0.36, dampingFraction: 0.84), value: done)
        }
        .help(plan.enumerated().map { "\($0.offset + 1). \($0.element.title)" }.joined(separator: "\n"))
        .accessibilityLabel("\(done)/\(plan.count)")
    }
}
