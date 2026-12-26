import SwiftUI

// MARK: - Core Speedometer Arc (no needle — dynamic AI logo centered inside open arch, percentage below)

struct SpeedometerProgressArc: Shape {
    var fraction: Double
    let startDeg: Double
    let sweepDeg: Double
    let lineWidth: CGFloat

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let clamped = min(1.0, max(0.0, fraction))
        guard clamped > 0.004 else { return Path() }
        let cx = rect.width / 2
        let cY = rect.height * 0.58
        let r = max(4, min(rect.width * 0.5 - lineWidth, cY - lineWidth * 0.7) - 0.5)
        var path = Path()
        path.addArc(
            center: CGPoint(x: cx, y: cY),
            radius: r,
            startAngle: .degrees(startDeg),
            endAngle: .degrees(startDeg + sweepDeg * clamped),
            clockwise: false
        )
        return path
    }
}

struct AISpeedometerGauge: View {
    var provider: AIProviderID = .antigravity
    let fraction: Double
    let accentColor: Color
    var lineWidth: CGFloat = 2.8
    var showTicks: Bool = false
    var showDangerZone: Bool = false
    var isLive: Bool = false
    var sessionState: AISessionState = .idle
    var trackOpacity: Double = 0.16
    var logoColor: Color = .white

    private static let startDeg: Double = 155.0
    private static let sweepDeg: Double = 230.0

    private var clamped: Double { min(1.0, max(0.0, fraction)) }

    private var effectiveState: AISessionState {
        if sessionState != .idle { return sessionState }
        return isLive ? .working : .idle
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let cy = h * 0.58
            let radius = max(4, min(w * 0.5 - lineWidth, cy - lineWidth * 0.7) - 0.5)
            let logoSize = max(7.5, min(w * 0.46, radius * 1.02))

            ZStack {
                Canvas { canvas, size in
                    let cx = size.width / 2
                    let cY = size.height * 0.58
                    let r = max(4, min(size.width * 0.5 - lineWidth, cY - lineWidth * 0.7) - 0.5)
                    let center = CGPoint(x: cx, y: cY)
                    let endDeg = Self.startDeg + Self.sweepDeg

                    // 1. Background track arc
                    var track = Path()
                    track.addArc(
                        center: center,
                        radius: r,
                        startAngle: .degrees(Self.startDeg),
                        endAngle: .degrees(endDeg),
                        clockwise: false
                    )
                    canvas.stroke(
                        track,
                        with: .color(Color.white.opacity(trackOpacity)),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )

                    // 2. Danger zone highlight (80%..100%)
                    if showDangerZone {
                        let dangerStart = Self.startDeg + Self.sweepDeg * 0.80
                        var danger = Path()
                        danger.addArc(
                            center: center,
                            radius: r,
                            startAngle: .degrees(dangerStart),
                            endAngle: .degrees(endDeg),
                            clockwise: false
                        )
                        canvas.stroke(
                            danger,
                            with: .color(Color(hex: "#EF4444").opacity(0.32)),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                        )
                    }

                    // 3. Optional radial graduations
                    if showTicks {
                        let steps = 8
                        let tickOuter = max(2, r - lineWidth * 0.85)
                        let tickInnerMajor = max(1, tickOuter - max(3.5, r * 0.20))
                        let tickInnerMinor = max(1, tickOuter - max(2.0, r * 0.12))
                        for i in 0...steps {
                            let t = Double(i) / Double(steps)
                            let deg = Self.startDeg + Self.sweepDeg * t
                            let rad = deg * .pi / 180.0
                            let major = (i % 2 == 0)
                            let inner = major ? tickInnerMajor : tickInnerMinor
                            var tick = Path()
                            tick.move(to: CGPoint(x: cx + cos(rad) * inner, y: cY + sin(rad) * inner))
                            tick.addLine(to: CGPoint(x: cx + cos(rad) * tickOuter, y: cY + sin(rad) * tickOuter))
                            let color = t >= 0.8
                                ? Color(hex: "#EF4444").opacity(major ? 0.65 : 0.35)
                                : Color.white.opacity(major ? 0.42 : 0.18)
                            canvas.stroke(tick, with: .color(color), lineWidth: major ? 1.2 : 0.8)
                        }
                    }
                }

                // 4. Animatable progress fill arc (smooth spring interpolation)
                SpeedometerProgressArc(
                    fraction: clamped,
                    startDeg: Self.startDeg,
                    sweepDeg: Self.sweepDeg,
                    lineWidth: lineWidth
                )
                .stroke(accentColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .animation(.spring(response: 0.45, dampingFraction: 0.82), value: clamped)

                // 5. Live session activity overlay (secondary ring while working, pulsing amber when waiting, green pulse on completion)
                if effectiveState.isLive || effectiveState == .completedRecently {
                    LiveRing(state: effectiveState, lineWidth: lineWidth,
                             startDeg: Self.startDeg, sweepDeg: Self.sweepDeg)
                }

                // 6. Crisp Monochrome AI Provider Vector Glyph centered inside open arch
                AIProviderLogoView(
                    provider: provider,
                    size: logoSize,
                    color: logoColor.opacity(effectiveState.isLive ? 1.0 : 0.94)
                )
                .position(x: w / 2, y: cy)
            }
        }
    }
}

// MARK: - Live ring
// What an agent does, around its logo. Core Animation moves it outside the app: redrawing it
// from SwiftUI 24 times a second took more than half of Nook's CPU while an agent worked.

private struct LiveRing: NSViewRepresentable {
    let state: AISessionState
    let lineWidth: CGFloat
    let startDeg: Double
    let sweepDeg: Double

    func makeNSView(context: Context) -> RingView { RingView() }
    func updateNSView(_ view: RingView, context: Context) { view.show(self) }

    final class RingView: NSView {
        private let arc = CAShapeLayer()
        private var ring: LiveRing?

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            arc.fillColor = nil
            arc.lineCap = .round
            layer?.addSublayer(arc)
        }

        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func show(_ new: LiveRing) {
            let old = ring
            ring = new
            if old?.lineWidth != new.lineWidth { needsLayout = true }
            if old?.state != new.state { animate() }
        }

        override func layout() {
            super.layout()
            guard let ring else { return }
            let center = CGPoint(x: bounds.width / 2, y: bounds.height * 0.58)
            let radius = max(4, min(bounds.width * 0.5 - ring.lineWidth, center.y - ring.lineWidth * 0.7) - 0.5)
            let path = CGMutablePath()
            path.addArc(center: center, radius: radius, startAngle: ring.startDeg * .pi / 180,
                        endAngle: (ring.startDeg + ring.sweepDeg) * .pi / 180, clockwise: false)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            arc.frame = bounds
            arc.path = path
            CATransaction.commit()
        }

        // A layer loses its animations when it leaves the screen.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { animate() }
        }

        private func animate() {
            guard let ring, window != nil else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            arc.removeAllAnimations()
            arc.isHidden = false
            arc.lineWidth = ring.lineWidth
            switch ring.state {
            case .working:
                arc.lineWidth = max(1.4, ring.lineWidth * 0.78)
                arc.strokeColor = NSColor.white.withAlphaComponent(0.75).cgColor
                let tail = CAKeyframeAnimation(keyPath: "strokeStart")
                tail.values = [0, 0, 0.76]
                tail.keyTimes = [0, 0.24, 1]
                let head = CAKeyframeAnimation(keyPath: "strokeEnd")
                head.values = [0, 1]
                run(tail, every: 1.35)
                run(head, every: 1.35)
            case .waiting:
                pulse("#F59E0B", from: 0.40, to: 0.95, every: 0.70)
            case .completedRecently:
                pulse("#22C55E", from: 0.45, to: 0.90, every: 0.63)
            case .idle:
                arc.isHidden = true
            }
        }

        private func pulse(_ hex: String, from: Double, to: Double, every seconds: Double) {
            arc.strokeColor = NSColor(Color(hex: hex)).cgColor
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = from
            pulse.toValue = to
            pulse.autoreverses = true
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            run(pulse, every: seconds)
        }

        private func run(_ animation: CAPropertyAnimation, every seconds: Double) {
            animation.duration = seconds
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
            arc.add(animation, forKey: animation.keyPath)
        }
    }
}

// MARK: - Closed Compact Notch Replacement (top-right inside 32pt closed Notch)

struct CompactNotchSpeedometerView: View {
    let snapshot: AIProviderSnapshot
    let showValue: Bool
    /// 1 in the closed notch; larger where the same counter has room (Code en direct).
    var scale: CGFloat = 1
    /// False: the counter alone. It moves only when the usage does.
    var showsActivity: Bool = true
    @ObservedObject private var usage = AIUsageManager.shared
    @State private var completionScale: CGFloat = 1.0

    private var dialColor: Color {
        let active = snapshot.isQuotaKnown && (snapshot.hasActivity || snapshot.sessionState.isLive)
        return Color(hex: AICostPricing.severityHex(for: snapshot.primaryFraction, active: active))
    }

    var body: some View {
        VStack(spacing: -1.5 * scale) {
            AISpeedometerGauge(
                provider: snapshot.id,
                fraction: snapshot.primaryFraction,
                accentColor: (snapshot.hasActivity || snapshot.sessionState.isLive) ? dialColor : Color(hex: snapshot.id.brandColorHex),
                lineWidth: 2.3 * scale,
                showTicks: false,
                showDangerZone: false,
                isLive: showsActivity && snapshot.sessionState.isLive,
                sessionState: showsActivity ? snapshot.sessionState : .idle,
                logoColor: .white
            )
            .frame(width: 24 * scale, height: 17 * scale)

            if showValue {
                Text(snapshot.percentageLabel)
                    .font(.system(size: 8.5 * scale, weight: .bold).monospacedDigit())
                    .foregroundColor(Color(hex: "#E5E7EB"))
                    .lineLimit(1)
                    .fixedSize()
                    .contentTransition(.numericText(value: snapshot.primaryFraction))
                    .animation(.spring(response: 0.36, dampingFraction: 0.84), value: snapshot.percentageLabel)
            }
        }
        .scaleEffect(completionScale)
        .onChange(of: usage.completionPulseCounter) { _, _ in
            guard showsActivity, AppState.shared.aiCompletionAnimationEnabled else { return }
            withAnimation(.spring(response: 0.24, dampingFraction: 0.55)) {
                completionScale = 1.18
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.72)) {
                    completionScale = 1.0
                }
            }
        }
        .help("\(snapshot.id.displayName) · \(snapshot.quotaNote ?? "\(snapshot.source.label) · \(snapshot.detailSubtitle)")")
    }
}


// MARK: - Volume & brightness in the closed notch

/// The volume or the brightness drawn like the usage counter: the same open arc, in black and white,
/// its sign in the middle and the percentage under it.
struct NotchLevelGauge: View {
    let icon: String
    /// 0…1
    let level: Double
    var muted = false

    private static let startDeg: Double = 155.0
    private static let sweepDeg: Double = 230.0
    private let lineWidth: CGFloat = 2.3

    private var clamped: Double { muted ? 0 : min(1, max(0, level.isFinite ? level : 0)) }

    var body: some View {
        VStack(spacing: -1.5) {
            GeometryReader { geo in
                let cy = geo.size.height * 0.58
                ZStack {
                    SpeedometerProgressArc(fraction: 1, startDeg: Self.startDeg, sweepDeg: Self.sweepDeg, lineWidth: lineWidth)
                        .stroke(Color.white.opacity(0.16), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    SpeedometerProgressArc(fraction: clamped, startDeg: Self.startDeg, sweepDeg: Self.sweepDeg, lineWidth: lineWidth)
                        .stroke(Color(hex: "#F5F6F8"), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: clamped)
                    Image(systemName: muted ? "speaker.slash.fill" : icon)
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundColor(.white)
                        .contentTransition(.symbolEffect(.replace))
                        .position(x: geo.size.width / 2, y: cy)
                }
            }
            .frame(width: 24, height: 17)

            Text(muted ? "0%" : "\(Int((clamped * 100).rounded()))%")
                .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                .foregroundColor(Color(hex: "#E5E7EB"))
                .lineLimit(1)
                .fixedSize()
                .contentTransition(.numericText(value: clamped))
                .animation(.spring(response: 0.3, dampingFraction: 0.85), value: clamped)
        }
    }
}
