import SwiftUI

// MARK: - Core Speedometer Arc (no needle — dynamic AI logo centered inside open arch, percentage below)

private struct SpeedometerProgressArc: Shape {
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

                // 5. Live session activity overlay (spinning sweep while working, pulsing amber when waiting)
                if effectiveState.isLive {
                    TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { ctx in
                        liveActivityCanvas(date: ctx.date)
                    }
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

    @ViewBuilder
    private func liveActivityCanvas(date: Date) -> some View {
        Canvas { canvas, size in
            let cx = size.width / 2
            let cY = size.height * 0.58
            let r = max(4, min(size.width * 0.5 - lineWidth, cY - lineWidth * 0.7) - 0.5)
            let center = CGPoint(x: cx, y: cY)
            let t = date.timeIntervalSinceReferenceDate

            switch effectiveState {
            case .working:
                // Sweeping working arc along the gauge track
                let phase = t.truncatingRemainder(dividingBy: 1.35) / 1.35
                let span = 0.24
                let aStart = Self.startDeg + Self.sweepDeg * max(0.0, phase - span)
                let aEnd = Self.startDeg + Self.sweepDeg * min(1.0, phase)
                if aEnd > aStart {
                    var shimmer = Path()
                    shimmer.addArc(
                        center: center,
                        radius: r,
                        startAngle: .degrees(aStart),
                        endAngle: .degrees(aEnd),
                        clockwise: false
                    )
                    canvas.stroke(
                        shimmer,
                        with: .color(Color.white.opacity(0.75)),
                        style: StrokeStyle(lineWidth: max(1.4, lineWidth * 0.78), lineCap: .round)
                    )
                }

            case .waiting:
                // Pulsing amber alert halo when tool approval / input is waiting
                let pulse = 0.40 + 0.55 * (0.5 + 0.5 * sin(t * 4.5))
                var halo = Path()
                halo.addArc(
                    center: center,
                    radius: r,
                    startAngle: .degrees(Self.startDeg),
                    endAngle: .degrees(Self.startDeg + Self.sweepDeg),
                    clockwise: false
                )
                canvas.stroke(
                    halo,
                    with: .color(Color(hex: "#F59E0B").opacity(pulse)),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )

            case .idle, .completedRecently:
                break
            }
        }
    }
}

// MARK: - Closed Compact Notch Replacement (top-right inside 32pt closed Notch)

struct CompactNotchSpeedometerView: View {
    let snapshot: AIProviderSnapshot
    let showValue: Bool
    @ObservedObject private var usage = AIUsageManager.shared

    private var dialColor: Color {
        let active = snapshot.hasActivity || snapshot.sessionState.isLive
        return Color(hex: AICostPricing.severityHex(for: snapshot.primaryFraction, active: active))
    }

    var body: some View {
        VStack(spacing: -1.5) {
            AISpeedometerGauge(
                provider: snapshot.id,
                fraction: snapshot.primaryFraction,
                accentColor: (snapshot.hasActivity || snapshot.sessionState.isLive) ? dialColor : Color(hex: snapshot.id.brandColorHex),
                lineWidth: 2.3,
                showTicks: false,
                showDangerZone: false,
                isLive: snapshot.sessionState.isLive,
                sessionState: snapshot.sessionState,
                logoColor: .white
            )
            .frame(width: 24, height: 17)

            if showValue {
                Text(snapshot.percentageLabel)
                    .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                    .foregroundColor(Color(hex: "#E5E7EB"))
                    .lineLimit(1)
                    .fixedSize()
                    .contentTransition(.numericText(value: snapshot.primaryFraction))
                    .animation(.spring(response: 0.36, dampingFraction: 0.84), value: snapshot.percentageLabel)
            }
        }
        .help("\(snapshot.id.displayName) (\(snapshot.source.label)) · \(snapshot.detailSubtitle)")
        .contextMenu {
            Text("\(snapshot.id.displayName) · \(snapshot.source.label)")
            Text("5 h : \(snapshot.fiveHourPercentageLabel) · 7 j : \(snapshot.sevenDayPercentageLabel)")
            if let reset = snapshot.resetLabel {
                Text("Libération : \(reset)")
            }
            Divider()

            Menu("Fournisseur affiché") {
                Button {
                    usage.selectedCompactProvider = nil
                } label: {
                    if usage.selectedCompactProvider == nil {
                        Label("Automatique (app active)", systemImage: "checkmark")
                    } else {
                        Text("Automatique (app active)")
                    }
                }
                Divider()
                ForEach(usage.orderedHubSnapshots.filter { $0.installed || $0.hasActivity }) { item in
                    Button {
                        usage.selectedCompactProvider = item.id
                    } label: {
                        let text = "\(item.id.displayName) (\(item.percentageLabel))"
                        if usage.selectedCompactProvider == item.id {
                            Label(text, systemImage: "checkmark")
                        } else {
                            Text(text)
                        }
                    }
                }
            }

            if snapshot.id == .antigravity && snapshot.source == .localLogs {
                Menu("Compte Antigravity") {
                    ForEach(usage.accounts) { slot in
                        Button {
                            usage.switchAccount(to: slot.id)
                        } label: {
                            if slot.id == usage.activeAccountID {
                                Label(slot.name, systemImage: "checkmark")
                            } else {
                                Text(slot.name)
                            }
                        }
                    }
                    Divider()
                    Button("Nouveau compte (0 %)") {
                        _ = usage.addNewAccountAndActivate()
                    }
                }
                Button("Repartir à 0 % (changement de compte)") {
                    usage.resetActiveAccountToZero()
                }
            }

            Divider()
            Button("Ouvrir \(snapshot.id.displayName)") {
                usage.focusApp(for: snapshot.id)
            }
            Button("Actualiser maintenant") {
                Task { await usage.refreshNow() }
            }
        }
    }
}

// MARK: - Static Expanded Notch Header Gauge

struct HeaderAntigravityGauge: View {
    @ObservedObject var usage: AIUsageManager = AIUsageManager.shared

    var body: some View {
        if let snap = usage.expandedHeaderSnapshot {
            let active = snap.hasActivity || snap.sessionState.isLive
            let tint = Color(hex: active
                             ? AICostPricing.severityHex(for: snap.primaryFraction, active: true)
                             : snap.id.brandColorHex)

            VStack(spacing: -1.5) {
                AISpeedometerGauge(
                    provider: snap.id,
                    fraction: snap.primaryFraction,
                    accentColor: tint,
                    lineWidth: 2.0,
                    showTicks: false,
                    showDangerZone: false,
                    isLive: snap.sessionState.isLive,
                    sessionState: snap.sessionState,
                    logoColor: Color(hex: "#F5F6F8")
                )
                .frame(width: 22, height: 15)

                Text(snap.percentageLabel)
                    .font(.system(size: 8, weight: .bold).monospacedDigit())
                    .foregroundColor(Color(hex: "#D1D5DB"))
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 4)
            .frame(height: 27)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(snap.id.displayName) \(snap.percentageLabel)")
        }
    }
}
