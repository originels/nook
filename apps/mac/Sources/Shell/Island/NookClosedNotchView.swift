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
        let media = NotchMediaCenter.shared.currentState
        let usage = AIUsageManager.shared
        let aiActive = usage.isAIPageActive || (usage.compactDisplayMode == .alwaysPrimary && usage.compactActiveSnapshot != nil)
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

    let width: CGFloat
    let height: CGFloat
    let physicalNotchWidth: CGFloat
    /// On the lock screen: Mark, or the music, on the left and the padlock on the right.
    var locked = false
    /// On the left or right edge of the screen: one half above the other.
    var vertical = false

    @State private var showMarkWord: Bool = false
    @State private var idleFlipTimer: Timer?

    private static let leftWingTransition: AnyTransition = .asymmetric(
        insertion: .move(edge: .trailing).combined(with: .scale(scale: 0.84)).combined(with: .opacity),
        removal: .move(edge: .trailing).combined(with: .scale(scale: 0.84)).combined(with: .opacity)
    )

    private static let rightWingTransition: AnyTransition = .asymmetric(
        insertion: .move(edge: .leading).combined(with: .scale(scale: 0.84)).combined(with: .opacity),
        removal: .move(edge: .leading).combined(with: .scale(scale: 0.84)).combined(with: .opacity)
    )

    private var activeMedia: NotchMediaState { media.currentState }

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
            let avatarWord = cfg.displayAvatarName
            return showMarkWord ? "idleWord:\(avatarWord)" : "idleAvatar"
        }
    }

    private var rightTransitionKey: String {
        if battery.iconVisible { return "battery" }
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

            Spacer()
                .frame(width: vertical ? width : physicalNotchWidth, height: vertical ? physicalNotchWidth : height)

            ZStack(alignment: .center) {
                rightWing
            }
            .frame(width: wingWidth, height: wingHeight, alignment: .center)
            .clipped()
            .animation(.spring(response: 0.36, dampingFraction: 0.84), value: displayMode)
            .animation(.spring(response: 0.34, dampingFraction: 0.86), value: rightTransitionKey)
        }
        .frame(width: width, height: height, alignment: .center)
        .contentShape(Rectangle())
        .contextMenu { if !locked { NotchPositionMenu(state: state) } }
        .onAppear { if !locked { startIdleToggleTimer() } }
        .onDisappear {
            idleFlipTimer?.invalidate()
            idleFlipTimer = nil
        }
    }

    // MARK: - Left Wing

    @ViewBuilder
    private var leftWing: some View {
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
            MarkMochiAvatar(size: max(16, min(22, lineHeight - 10)))
                .id("left-aiQuota")
                .transition(Self.leftWingTransition)

        case .idleMark:
            Group {
                if showMarkWord {
                    Text(cfg.displayAvatarName)
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundColor(Color(hex: "#F5F6F8"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .id("left-idle-word-\(cfg.displayAvatarName)")
                        .transition(Self.leftWingTransition)
                } else {
                    MarkMochiAvatar(size: max(16, min(22, lineHeight - 10)))
                        .id("left-idle-avatar")
                        .transition(Self.leftWingTransition)
                }
            }
            .contextMenu {
                #if !APPSTORE
                Button("Renommer \(cfg.displayAvatarName)…") {
                    FlowHubController.shared.show(.modules)
                }
                Button("Ouvrir Nook Hub") {
                    FlowHubController.shared.show(.dictation)
                }
                #endif
                if !locked { NotchPositionMenu(state: state) }
            }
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
        } else if battery.iconVisible {
            BlinkingBattery(level: battery.level)
                .id("right-battery")
                .transition(Self.rightWingTransition)
        } else if locked {
            LockedPadlock()
                .id("right-locked")
                .transition(Self.rightWingTransition)
        } else {
            switch displayMode {
            case .aiWithMusic, .aiQuota:
                let snap = usage.compactActiveSnapshot ?? usage.antigravitySnapshot
                CompactNotchSpeedometerView(
                    snapshot: snap,
                    showValue: usage.compactShowValue
                )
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
                        Button("Ouvrir Nook Hub") {
                            FlowHubController.shared.show(.dictation)
                        }
                        Button("Installation & Autorisations…") {
                            FlowHubController.shared.show(.setupPermissions)
                        }
                        #endif
                        NotchPositionMenu(state: state)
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
                    Image(systemName: "music.note")
                        .font(.system(size: max(9, size * 0.5), weight: .semibold))
                        .foregroundColor(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .scaleEffect(m.isPlaying ? 1.0 : 0.9)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: m.isPlaying)
    }

    private func startIdleToggleTimer() {
        idleFlipTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 9.0, repeats: true) { _ in
            Task { @MainActor in
                withAnimation(.easeInOut(duration: 0.45)) {
                    showMarkWord.toggle()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        idleFlipTimer = timer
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
        .accessibilityLabel("Batterie faible, \(level) %")
    }
}

/// The padlock of the lock screen, in turn with the Touch ID mark on a Mac that has the sensor set up.
struct LockedPadlock: View {
    var touchID = Self.hasTouchID

    private static var hasTouchID: Bool {
        let context = LAContext()
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) && context.biometryType == .touchID
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 3)) { context in
            let finger = touchID && Int(context.date.timeIntervalSinceReferenceDate / 3) % 2 == 1
            Image(systemName: finger ? "touchid" : "lock.fill")
                .font(.system(size: finger ? 15 : 13, weight: .semibold))
                .foregroundColor(Color(hex: "#F5F6F8"))
                .contentTransition(.symbolEffect(.replace))
                .animation(.smooth(duration: 0.35), value: finger)
        }
        .accessibilityLabel("Mac verrouillé")
    }
}
