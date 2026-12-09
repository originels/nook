import AppKit
import SwiftUI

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
        TimelineView(.animation(minimumInterval: 0.12, paused: !isPlaying)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: barSpacing) {
                ForEach(0..<4, id: \.self) { i in
                    let wave = 0.35 + 0.65 * abs(sin(t * (3.2 + Double(i) * 0.85) + Double(i) * 1.15))
                    let h: CGFloat = isPlaying ? max(3, CGFloat(wave) * height) : max(2.5, height * 0.32)
                    Capsule(style: .continuous)
                        .fill(tint)
                        .frame(width: barWidth, height: h)
                }
            }
            .frame(width: width, height: height, alignment: .center)
            .animation(.easeOut(duration: 0.2), value: isPlaying)
        }
    }
}

// MARK: - Closed Notch Content (Music / AI Page + Artwork+Waves / Low Battery iPhone Alert / Idle Mark)

enum ClosedNotchDisplayMode: Equatable {
    case lowBatteryAlert
    case aiWithMusic
    case aiQuota
    case music
    case idleMark

    @MainActor
    static var current: ClosedNotchDisplayMode {
        let battery = NotchBatteryMonitor.shared
        if battery.lowBatteryAlertVisible {
            return .lowBatteryAlert
        }
        let media = NotchMediaCenter.shared.currentState
        let usage = AIUsageManager.shared
        let aiActive = usage.isAIPageActive || (usage.compactDisplayMode == .alwaysPrimary && usage.compactActiveSnapshot != nil && !media.hasTrack)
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
        switch current {
        case .lowBatteryAlert:
            return nw + 150
        case .aiWithMusic, .aiQuota, .music, .idleMark:
            return nw + 96
        }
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
        ClosedNotchDisplayMode.current
    }

    private var trackKey: String {
        let m = activeMedia
        guard m.hasTrack else { return "none" }
        return "\(m.title)|\(m.artist)"
    }

    private var leftTransitionKey: String {
        switch displayMode {
        case .lowBatteryAlert:
            return "battery"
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
        switch displayMode {
        case .lowBatteryAlert:
            return "battery"
        case .aiWithMusic, .aiQuota:
            let pid = usage.compactActiveSnapshot?.id.rawValue ?? "antigravity"
            return "ai:\(pid)"
        case .music:
            return "music"
        case .idleMark:
            return battery.isLowBattery ? "idleLowBatt" : "idleNook"
        }
    }

    /// Equal side wing width flanking the centered physical camera notch cutout.
    private var wingWidth: CGFloat {
        max(20, (width - physicalNotchWidth - 12) / 2)
    }

    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .center) {
                leftWing
            }
            .frame(width: wingWidth, height: height, alignment: .center)
            .clipped()
            .animation(.spring(response: 0.36, dampingFraction: 0.84), value: displayMode)
            .animation(.spring(response: 0.34, dampingFraction: 0.86), value: leftTransitionKey)

            Spacer()
                .frame(width: physicalNotchWidth, height: height)

            ZStack(alignment: .center) {
                rightWing
            }
            .frame(width: wingWidth, height: height, alignment: .center)
            .clipped()
            .animation(.spring(response: 0.36, dampingFraction: 0.84), value: displayMode)
            .animation(.spring(response: 0.34, dampingFraction: 0.86), value: rightTransitionKey)
        }
        .frame(width: width, height: height, alignment: .center)
        .onAppear { startIdleToggleTimer() }
        .onDisappear {
            idleFlipTimer?.invalidate()
            idleFlipTimer = nil
        }
    }

    // MARK: - Left Wing

    @ViewBuilder
    private var leftWing: some View {
        switch displayMode {
        case .lowBatteryAlert:
            HStack(spacing: 5) {
                Circle()
                    .fill(Color(hex: "#FF453A"))
                    .frame(width: 6, height: 6)
                Text("Batterie")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(Color(hex: "#FF453A"))
                    .lineLimit(1)
            }
            .id("left-battery")
            .transition(Self.leftWingTransition)

        case .aiWithMusic, .music:
            let m = activeMedia
            let showMiniWaves = (displayMode == .aiWithMusic)
            let artSize = showMiniWaves ? max(18, min(25, height - 8)) : max(16, min(24, height - 10))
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
            MarkMochiAvatar(size: max(16, min(22, height - 10)))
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
                    MarkMochiAvatar(size: max(16, min(22, height - 10)))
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
            }
        }
    }

    // MARK: - Right Wing

    @ViewBuilder
    private var rightWing: some View {
        switch displayMode {
        case .lowBatteryAlert:
            HStack(spacing: 4) {
                Image(systemName: battery.level <= 10 ? "battery.0" : "battery.25")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(Color(hex: "#FF453A"))
                Text("\(battery.level)%")
                    .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                    .foregroundColor(Color(hex: "#FF453A"))
                    .lineLimit(1)
            }
            .id("right-battery")
            .transition(Self.rightWingTransition)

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
            if battery.isLowBattery {
                HStack(spacing: 2) {
                    Image(systemName: "battery.25")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("\(battery.level)%")
                        .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                }
                .foregroundColor(Color(hex: "#FF453A"))
                .id("right-idle-batt")
                .transition(Self.rightWingTransition)
            } else {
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
