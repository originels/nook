import SwiftUI

/// Top-level SwiftUI view rendered inside the 720×320 transparent panel.
/// The island is drawn at the top-center; everything else is transparent and click-through.
/// Note: drag-drop is handled at the AppKit level in IslandWindowController (FileDropNSView),
/// not in SwiftUI, to avoid interfering with SwiftUI hit-testing.
struct IslandRootView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject private var audio = AudioManager.shared
    @ObservedObject private var media = NotchMediaCenter.shared
    @ObservedObject private var usage = AIUsageManager.shared
    @ObservedObject private var battery = NotchBatteryMonitor.shared

    var body: some View {
        let placement = state.islandPlacement
        ZStack(alignment: placement.alignment) {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if placement.isCorner {
                VStack(spacing: 8) {
                    IslandContainer(state: state)
                        .padding(.horizontal, IslandPlacement.side)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: placement.alignment)
                    if let hud = audio.hudPayload {
                        AudioHUDView(payload: hud)
                            .allowsHitTesting(false)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                CornerBot(state: state)
                    .padding(.horizontal, IslandPlacement.side)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: placement.alignment)
            } else {
                VStack(spacing: 6) {
                    IslandContainer(state: state)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, state.hasNotch ? 0 : 6)

                    if let hud = audio.hudPayload {
                        AudioHUDView(payload: hud)
                            .allowsHitTesting(false)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    } else if state.mode == .expanded && battery.lowBatteryAlertVisible {
                        NotchLowBatteryDynamicAlertView()
                            .allowsHitTesting(false)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    } else if state.mode != .expanded,
                              media.sneakPeekActive,
                              media.currentState.hasTrack,
                              !usage.isAIPageActive,
                              !battery.lowBatteryAlertVisible {
                        let m = media.currentState
                        HStack(spacing: 6) {
                            Image(systemName: "music.note")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(Color(hex: "#F5F6F8"))
                            Text(m.artist.isEmpty ? m.title : "\(m.title) — \(m.artist)")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(Color.white.opacity(0.88))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Color.black)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75))
                        .clipShape(Capsule())
                        .allowsHitTesting(false)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .top)
                .animation(.spring(response: 0.28, dampingFraction: 0.82), value: audio.hudPayload != nil)
                .animation(.smooth(duration: 0.25), value: media.sneakPeekActive)
            }
        }
        .ignoresSafeArea()
    }
}

struct CornerBot: View {
    @ObservedObject var state: AppState

    var body: some View {
        let p = state.islandPlacement
        let upload = UploadSequenceEngine.shared
        let box: CGFloat = 300
        let (w, h) = islandSize(mode: state.mode, view: state.view,
                                isSplit: state.isSplitMode,
                                chatCount: state.chatHistory.count,
                                progress: state.uploadProgress,
                                nw: state.notchWidth, nh: state.notchHeight)
        let hidden = state.mode == .expanded && (state.view == .greeting
            || (upload.isActive && [.upload, .uploading, .choose].contains(state.view)))
        BotPlacement(state: state, islandW: w, islandH: h,
                     shift: CGSize(width: p.isRight ? w - box : 0, height: p.isBottom ? h - box : 0),
                     damping: 0.92)
            .frame(width: box, height: box)
            .opacity(hidden ? 0 : 1)
            .animation(.easeInOut(duration: 0.25), value: hidden)
            .allowsHitTesting(false)
    }
}

extension IslandPlacement {
    var alignment: Alignment {
        switch self {
        case .notch:       return .top
        case .topLeft:     return .topLeading
        case .topRight:    return .topTrailing
        case .bottomLeft:  return .bottomLeading
        case .bottomRight: return .bottomTrailing
        }
    }
}

// MARK: - Island container

struct IslandContainer: View {
    @ObservedObject var state: AppState
    @ObservedObject private var demoEngine = DemoEngine.shared
    @ObservedObject private var usageManager = AIUsageManager.shared
    @ObservedObject private var mediaCenter = NotchMediaCenter.shared
    @ObservedObject private var battery = NotchBatteryMonitor.shared
    @State private var islandWidth:  CGFloat = IslandConst.notchWidth
    @State private var islandHeight: CGFloat = IslandConst.notchHeight
    @State private var cornerRadius: CGFloat = IslandConst.roundedCorner
    // topRadius > 0 → convex expanded corners; < 0 → concave ear cutouts (corner mode)
    @State private var islandTopRadius: CGFloat = IslandConst.closedTopCorner
    @State private var greetNotif: Bool = false

    private let openSpring = Animation.spring(response: 0.42, dampingFraction: 0.8, blendDuration: 0)
    private let closeEase  = Animation.spring(response: 0.45, dampingFraction: 1.0, blendDuration: 0)

    private var chatPromptHeight: CGFloat {
        let base: CGFloat = 216
        let perMsg: CGFloat = 20
        return min(MarkTheme.NotchTemplate.atelierHeight, base + CGFloat(state.chatHistory.count) * perMsg)
    }

    private var isCorner: Bool { state.islandPlacement.isCorner }

    /// Pixels the content must be pushed down to clear concave ear area (corner mode only).
    private var earOffset: CGFloat { isCorner ? max(0, -islandTopRadius) : 0 }

    var body: some View {
        let uploadActive = state.mode == .expanded
            && UploadSequenceEngine.shared.isActive
            && (state.view == .upload || state.view == .uploading || state.view == .choose)

        let greetingActive = state.mode == .expanded && state.view == .greeting
        let layoutShowsBot = IslandConst.viewLayouts[state.view]?.showBot ?? false
        let showBot = isCorner && !uploadActive && !greetingActive && !state.isSplitMode && layoutShowsBot
        let isHiddenZero = state.mode == .hidden && state.hasNotch && !isCorner
            && !mediaCenter.currentState.hasTrack && !usageManager.isAIPageActive
            && !battery.lowBatteryAlertVisible

        let notchTopCurve = state.mode == .expanded ? IslandConst.openedTopCorner : IslandConst.closedTopCorner
        let notchBotCurve = state.mode == .expanded ? IslandConst.expandedCorner : IslandConst.roundedCorner
        let pillCorner = state.mode == .expanded ? IslandConst.expandedCorner : max(14, islandHeight / 2)

        return ZStack(alignment: .topLeading) {
            if isCorner {
                IslandShape(width: islandWidth, height: islandHeight,
                            cornerRadius: cornerRadius, topRadius: islandTopRadius)
                    .fill(Color.black)
                    .overlay(
                        IslandShape(width: islandWidth, height: islandHeight,
                                    cornerRadius: cornerRadius, topRadius: islandTopRadius)
                            .stroke(Color.white.opacity(0.08), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            } else if !state.hasNotch {
                RoundedRectangle(cornerRadius: pillCorner, style: .continuous)
                    .fill(Color.black.opacity(isHiddenZero ? 0 : 1))
                    .overlay(
                        RoundedRectangle(cornerRadius: pillCorner, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75)
                            .opacity(isHiddenZero ? 0 : 1)
                    )
                    .shadow(color: .black.opacity(0.55), radius: 14, y: 6)
            } else {
                NookNotchShape(topCornerRadius: notchTopCurve, bottomCornerRadius: notchBotCurve)
                    .fill(Color.black.opacity(isHiddenZero ? 0 : 1))
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(Color.black)
                            .frame(height: 1)
                            .padding(.horizontal, notchTopCurve)
                            .opacity(isHiddenZero ? 0 : 1)
                    }
                    .shadow(color: state.mode == .expanded ? .black.opacity(0.72) : .clear, radius: 6)
            }

            // Expanded Content (scale + opacity unfold/fold)
            if state.mode == .expanded {
                if greetingActive {
                    GreetingCanvasView(state: state)
                        .frame(width: IslandConst.expandedWidth, height: 150)
                        .offset(x: (islandWidth - IslandConst.expandedWidth) / 2)
                        .transition(.opacity)
                } else if uploadActive {
                    ZStack(alignment: .topLeading) {
                        UploadCanvasView(state: state)
                            .frame(width: islandWidth, height: islandHeight)
                        IslandHeader(state: state)
                            .frame(width: islandWidth, height: 32)
                            .offset(y: 6)
                        #if !APPSTORE
                        if state.view == .upload {
                            SessionDropTargets(state: state)
                                .padding(.trailing, 22)
                                .frame(width: islandWidth, height: max(0, islandHeight - 52), alignment: .trailing)
                                .offset(y: 42)
                        }
                        #endif
                    }
                    .transition(.opacity)
                } else {
                    IslandContentView(state: state)
                        .frame(width: islandWidth, height: max(0, islandHeight - earOffset), alignment: .top)
                        .offset(y: earOffset)
                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                               alignment: isCorner ? state.islandPlacement.alignment : .topLeading)
                        .transition(.scale(scale: 0.8, anchor: .top).combined(with: .opacity))
                }
            }

            if state.mode == .compact && isCorner && state.cornerPeek {
                CornerBubbles(state: state)
                    .frame(width: islandWidth, height: islandHeight)
                    .transition(.opacity)
            }

            if state.mode == .expanded && state.view == .overview && isCorner
                && !uploadActive && !greetingActive && !state.isSplitMode {
                CornerArcView(state: state, islandW: islandWidth, islandH: islandHeight)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: state.islandPlacement.alignment)
                    .transition(.opacity)
            }

            if state.mode == .expanded && showBot && !isCorner {
                BotPlacement(state: state, islandW: islandWidth, islandH: islandHeight)
            }

            CountdownBar(state: state, islandW: islandWidth)
            VitalsHoverLine(islandW: islandWidth, islandH: islandHeight)

            if demoEngine.isActive {
                Text(verbatim: "DEMO")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(hex: "#0A0B0E"))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color(hex: "#F5F6F8"))
                    .clipShape(Capsule())
                    .position(x: 24, y: islandHeight - 8)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                    .animation(.spring(response: 0.3, dampingFraction: 0.8), value: demoEngine.isActive)
            }

            // Closed Notch Rendering (Music / AI usage / Idle Nook)
            if state.mode != .expanded && !isCorner && !isHiddenZero {
                NookClosedNotchView(
                    state: state,
                    width: islandWidth,
                    height: islandHeight,
                    physicalNotchWidth: state.notchWidth
                )
                .transition(.opacity)
            }
        }
        .frame(width: islandWidth, height: islandHeight, alignment: .topLeading)
        .modifier(NotchOrCornerClipModifier(
            isCorner: isCorner,
            hasNotch: state.hasNotch,
            width: islandWidth,
            height: islandHeight,
            cornerRadius: cornerRadius,
            islandTopRadius: islandTopRadius,
            notchTopCorner: notchTopCurve,
            notchBottomCorner: notchBotCurve,
            pillCorner: pillCorner
        ))
        .onChange(of: state.mode) { oldMode, newMode in
            let shrinking = modeOrder(newMode) < modeOrder(oldMode)
            let anim = shrinking ? closeEase : openSpring
            let (w, h) = islandSize(mode: newMode, view: state.view,
                                    isSplit: state.isSplitMode,
                                    chatCount: state.chatHistory.count,
                                    progress: state.uploadProgress,
                                    nw: state.notchWidth, nh: state.notchHeight)
            let cr  = islandCorner(newMode)
            let tr: CGFloat = isCorner ? cr : (newMode == .expanded ? IslandConst.openedTopCorner : IslandConst.closedTopCorner)
            withAnimation(anim) {
                islandWidth      = w
                islandHeight     = h
                cornerRadius     = cr
                islandTopRadius  = tr
            }
        }
        .onChange(of: state.view) { _, newView in
            guard state.mode == .expanded else { return }
            let uploadViews: Set<IslandView> = [.upload, .uploading, .choose]
            if UploadSequenceEngine.shared.isActive && !uploadViews.contains(newView) {
                UploadSequenceEngine.shared.deactivate()
            }
            let (w, h) = islandSize(mode: .expanded, view: newView,
                                    isSplit: state.isSplitMode,
                                    chatCount: state.chatHistory.count,
                                    progress: state.uploadProgress,
                                    nw: state.notchWidth, nh: state.notchHeight)
            withAnimation(openSpring) {
                islandWidth  = w
                islandHeight = h
            }
        }
        .onChange(of: mediaCenter.revision) { _, _ in
            refreshCompactWidthIfNeeded()
        }
        .onChange(of: usageManager.isAIPageActive) { _, _ in
            refreshCompactWidthIfNeeded()
        }
        .onChange(of: usageManager.compactDisplayMode) { _, _ in
            refreshCompactWidthIfNeeded()
        }
        .onChange(of: usageManager.activeAIProvider) { _, _ in
            refreshCompactWidthIfNeeded()
        }
        .onChange(of: usageManager.compactActiveSnapshot?.id) { _, _ in
            refreshCompactWidthIfNeeded()
        }
        .onChange(of: usageManager.antigravitySnapshot.hasActivity) { _, _ in
            refreshCompactWidthIfNeeded()
        }
        .onChange(of: battery.lowBatteryAlertVisible) { _, _ in
            refreshCompactWidthIfNeeded()
        }
        .onChange(of: battery.isLowBattery) { _, _ in
            refreshCompactWidthIfNeeded()
        }
        .onChange(of: state.isSplitMode) { _, _ in
            guard state.mode == .expanded else { return }
            let (w, h) = islandSize(mode: .expanded, view: state.view,
                                    isSplit: state.isSplitMode,
                                    chatCount: state.chatHistory.count,
                                    progress: state.uploadProgress,
                                    nw: state.notchWidth, nh: state.notchHeight)
            withAnimation(openSpring) {
                islandWidth  = w
                islandHeight = h
            }
        }
        .onChange(of: state.chatHistory.count) { _, _ in
            guard state.mode == .expanded, state.view == .prompt, !state.isSplitMode else { return }
            withAnimation(openSpring) { islandHeight = chatPromptHeight }
        }
        .onAppear {
            let (w, h) = islandSize(mode: state.mode, view: state.view,
                                    isSplit: state.isSplitMode,
                                    chatCount: state.chatHistory.count,
                                    progress: state.uploadProgress,
                                    nw: state.notchWidth, nh: state.notchHeight)
            islandWidth      = w
            islandHeight     = h
            cornerRadius     = islandCorner(state.mode)
            islandTopRadius  = state.islandPlacement.isCorner ? cornerRadius : 0
        }
        .onReceive(NotificationCenter.default.publisher(for: .islandResize)) { _ in
            guard state.mode == .expanded, state.view != .prompt else { return }
            let (w, h) = islandSize(mode: .expanded, view: state.view,
                                    isSplit: state.isSplitMode,
                                    chatCount: state.chatHistory.count,
                                    progress: state.uploadProgress,
                                    nw: state.notchWidth, nh: state.notchHeight)
            withAnimation(openSpring) {
                islandWidth  = w
                islandHeight = h
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .botGreet)) { _ in
            greetNotif.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: .islandScreenChanged)) { _ in
            let (w, h) = islandSize(mode: state.mode, view: state.view,
                                    isSplit: state.isSplitMode,
                                    chatCount: state.chatHistory.count,
                                    progress: state.uploadProgress,
                                    nw: state.notchWidth, nh: state.notchHeight)
            islandWidth  = w
            islandHeight = h
            cornerRadius = islandCorner(state.mode)
            islandTopRadius = isCorner ? cornerRadius : (state.mode == .expanded ? IslandConst.openedTopCorner : IslandConst.closedTopCorner)
        }
    }

    private func refreshCompactWidthIfNeeded() {
        guard state.mode != .expanded && !isCorner else { return }
        if !state.hasNotch && (mediaCenter.currentState.hasTrack || usageManager.isAIPageActive || battery.lowBatteryAlertVisible) && state.mode == .hidden {
            state.syncMode()
        }
        let (w, h) = islandSize(mode: state.mode, view: state.view,
                                isSplit: state.isSplitMode,
                                chatCount: state.chatHistory.count,
                                progress: state.uploadProgress,
                                nw: state.notchWidth, nh: state.notchHeight)
        withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
            islandWidth = w
            islandHeight = h
        }
    }

    private func islandCorner(_ mode: IslandMode) -> CGFloat {
        if mode == .expanded { return IslandConst.expandedCorner }
        return state.islandPlacement.isCorner ? IslandPlacement.tileCorner : IslandConst.roundedCorner
    }

    private func modeOrder(_ m: IslandMode) -> Int {
        switch m { case .hidden: return 0; case .compact: return 1; case .expanded: return 2 }
    }
}

private struct NotchOrCornerClipModifier: ViewModifier {
    let isCorner: Bool
    let hasNotch: Bool
    let width: CGFloat
    let height: CGFloat
    let cornerRadius: CGFloat
    let islandTopRadius: CGFloat
    let notchTopCorner: CGFloat
    let notchBottomCorner: CGFloat
    let pillCorner: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if isCorner {
            content.clipShape(IslandShape(
                width: width,
                height: height,
                cornerRadius: cornerRadius,
                topRadius: islandTopRadius
            ))
        } else if !hasNotch {
            content.clipShape(RoundedRectangle(cornerRadius: pillCorner, style: .continuous))
        } else {
            content.clipShape(NookNotchShape(
                topCornerRadius: notchTopCorner,
                bottomCornerRadius: notchBottomCorner
            ))
        }
    }
}

// MARK: - Island shape
//
// topRadius > 0  → convex rounded top corners (expanded mode)
// topRadius < 0  → concave ear cutouts, |topRadius| = ear radius (compact/notch mode)
// topRadius = 0  → sharp top corners (transient during animation)

struct IslandShape: Shape {
    var width: CGFloat
    var height: CGFloat
    var cornerRadius: CGFloat   // bottom corners
    var topRadius: CGFloat      // see above

    var animatableData: AnimatablePair<AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat>, CGFloat> {
        get { .init(.init(.init(width, height), cornerRadius), topRadius) }
        set {
            width        = newValue.first.first.first
            height       = newValue.first.first.second
            cornerRadius = newValue.first.second
            topRadius    = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let cr = max(0, cornerRadius)
        var p  = Path()

        if topRadius >= 0 {
            // ── Convex rounded top corners (expanded) ──────────────────────────
            let tr = min(topRadius, min(width / 2, height / 2))
            p.move(to: CGPoint(x: tr, y: 0))
            p.addLine(to: CGPoint(x: width - tr, y: 0))
            // Top-right convex corner
            p.addArc(center: CGPoint(x: width - tr, y: tr), radius: tr,
                     startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
            // Right edge
            p.addLine(to: CGPoint(x: width, y: height - cr))
            // Bottom-right corner
            p.addArc(center: CGPoint(x: width - cr, y: height - cr), radius: cr,
                     startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
            // Bottom edge
            p.addLine(to: CGPoint(x: cr, y: height))
            // Bottom-left corner
            p.addArc(center: CGPoint(x: cr, y: height - cr), radius: cr,
                     startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
            // Left edge
            p.addLine(to: CGPoint(x: 0, y: tr))
            // Top-left convex corner
            p.addArc(center: CGPoint(x: tr, y: tr), radius: tr,
                     startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        } else {
            // ── Concave ear cutouts (compact / notch) ─────────────────────────
            let er = -topRadius   // positive ear radius
            p.move(to: CGPoint(x: 0, y: 0))
            // Top-left ear
            p.addArc(center: CGPoint(x: 0, y: er), radius: er,
                     startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
            // Top edge
            p.addLine(to: CGPoint(x: width - er, y: er))
            // Top-right ear
            p.addArc(center: CGPoint(x: width, y: er), radius: er,
                     startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
            // Right edge
            p.addLine(to: CGPoint(x: width, y: height - cr))
            // Bottom-right corner
            p.addArc(center: CGPoint(x: width - cr, y: height - cr), radius: cr,
                     startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
            // Bottom edge
            p.addLine(to: CGPoint(x: cr, y: height))
            // Bottom-left corner
            p.addArc(center: CGPoint(x: cr, y: height - cr), radius: cr,
                     startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
            // Left edge back to top-left corner
            p.addLine(to: CGPoint(x: 0, y: 0))
        }

        p.closeSubpath()
        return p
    }
}

// MARK: - Bot placement helper

struct BotPlacement: View {
    @ObservedObject var state: AppState
    let islandW: CGFloat
    let islandH: CGFloat
    var shift: CGSize = .zero
    var damping: Double = 0.72

    var body: some View {
        let (rawCx, rawCy, diameter, rawOpacity) = botPosition(mode: state.mode, view: state.view, islandW: islandW, islandH: islandH, uploadProgress: state.uploadProgress, hasNotch: state.hasNotch)
        let cx = rawCx - shift.width, cy = rawCy - shift.height
        let opacity = state.cornerSwapping ? 0 : rawOpacity
        let canvasSize = diameter / 0.6
        let overhang: CGFloat = 40
        let isUploading = state.view == .uploading

        Group {
            if state.mode == .expanded && !isUploading {
                Circle()
                    .fill(RadialGradient(
                        gradient: Gradient(stops: [
                            .init(color: botGlowColor(state.effectiveState), location: 0),
                            .init(color: .clear, location: 0.62)
                        ]),
                        center: .center,
                        startRadius: 0,
                        endRadius: diameter * 1.1
                    ))
                    .frame(width: diameter * 2.2, height: diameter * 2.2)
                    .blur(radius: 6)
                    .opacity(botGlowOpacity(state.effectiveState))
                    .position(x: cx, y: cy)
                    .animation(.spring(response: 0.5, dampingFraction: damping), value: cx)
                    .animation(.spring(response: 0.5, dampingFraction: damping), value: cy)
                    .animation(.easeInOut(duration: 0.4), value: state.effectiveState)
            }

            if isUploading {
                TimelineView(.animation) { tl in
                    let elapsed: Double = {
                        guard let start = state.uploadStartTime else { return 0 }
                        return tl.date.timeIntervalSince(start)
                    }()
                    let t = min(1.0, max(0, elapsed / state.uploadDuration))
                    let uploadCx = 36 + CGFloat(t * (2 - t)) * 526
                    BotCanvasView(state: state, particleOverhang: 0, paused: state.mochiOnDesktop)
                        .frame(width: canvasSize, height: canvasSize)
                        .opacity(state.isDraggingBot || state.mochiOnDesktop ? 0 : opacity)
                        .position(x: uploadCx, y: cy)
                }
                .transition(.scale(scale: 0.01, anchor: .center).combined(with: .opacity))
            } else {
                BotCanvasView(state: state, particleOverhang: overhang, paused: state.mochiOnDesktop)
                    .frame(width: canvasSize, height: canvasSize + overhang)
                    .opacity(state.isDraggingBot || state.mochiOnDesktop ? 0 : opacity)
                    .position(x: cx, y: cy - overhang / 2)
                    .animation(.spring(response: 0.5, dampingFraction: damping), value: cx)
                    .animation(.spring(response: 0.5, dampingFraction: damping), value: cy)
                    .animation(.spring(response: 0.5, dampingFraction: damping), value: canvasSize)
                    .transition(.scale(scale: 0.01, anchor: .center).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.72), value: isUploading)
        .allowsHitTesting(false)
    }

    private func botGlowColor(_ s: BotState) -> Color {
        switch s {
        case .working:   return Color(hex: "#3B9EFF")
        case .thinking:  return Color(hex: "#A78BFA")
        case .searching: return Color(hex: "#6366F1")
        case .approval:  return Color(hex: "#F5A524")
        case .error:     return Color(hex: "#F4505E")
        case .finished:  return Color(hex: "#34D399")
        case .ratelimit: return Color(hex: "#F59E0B")
        default:         return Color.white
        }
    }

    private func botGlowOpacity(_ s: BotState) -> Double {
        switch s {
        case .idle, .sleeping: return 0.15
        case .dizzy:           return 0.0
        default:               return 0.65
        }
    }
}

func botPosition(mode: IslandMode, view: IslandView, islandW: CGFloat, islandH: CGFloat, uploadProgress: Double, hasNotch: Bool = true) -> (CGFloat, CGFloat, CGFloat, Double) {
    let resting = IslandRestingLayout(width: islandW, height: islandH)
    let placement = IslandPlacement.current
    if placement.isCorner {
        switch mode {
        case .hidden, .compact:
            let t = IslandPlacement.tile
            return (placement.isRight ? islandW - t / 2 : t / 2,
                    (placement.isBottom ? islandH - t / 2 : t / 2) - 2,
                    min(38, max(0, t - 22)), 1)
        case .expanded where view == .overview:
            let c = placement.cornerBotCenter(in: CGSize(width: islandW, height: islandH))
            return (c.x, c.y, 58, 1)
        default: break
        }
    }
    switch mode {
    case .hidden:
        return hasNotch ? (46, 16, 6, 0) : (islandW / 2, resting.botCenterY, resting.botDiameter, 1)
    case .compact: return (40, resting.botCenterY, resting.botDiameter, 1)
    case .expanded:
        let layout = IslandConst.viewLayouts[view] ?? ViewLayout(height: 220, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false)
        let diameter = layout.botDiameter
        if view == .uploading {
            let cx = 36 + CGFloat(uploadProgress) * 526
            return (cx, layout.botY ?? 103, diameter, 1)
        }
        let cx = layout.botX
        let cy: CGFloat
        if let fixedY = layout.botY {
            cy = fixedY
        } else {
            let headerBottom: CGFloat = 42
            let cardH: CGFloat = 84
            cy = headerBottom + (islandH - headerBottom - cardH) / 2 + cardH / 2
        }
        return (cx, cy, diameter, 1)
    }
}

// MARK: - Active island view environment key

private struct IslandViewActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var islandViewActive: Bool {
        get { self[IslandViewActiveKey.self] }
        set { self[IslandViewActiveKey.self] = newValue }
    }
}

// MARK: - Countdown bar

struct CountdownBar: View {
    @ObservedObject var state: AppState
    let islandW: CGFloat
    @State private var barWidth: CGFloat = 0
    @State private var timer: Timer? = nil

    var body: some View {
        GeometryReader { _ in
            Rectangle()
                .fill(Color.white.opacity(0.35))
                .frame(width: barWidth, height: 2)
                .cornerRadius(2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .onAppear { startTimer() }
        .onDisappear { timer?.invalidate() }
    }

    private func startTimer() {
        timer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            Task { @MainActor in
                updateBar()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func updateBar() {
        guard state.mode == .expanded && !state.isPinned else {
            barWidth = 0
            return
        }
        let autoClose = state.autoCloseInterval
        let window = min(10.0, autoClose * 0.6)
        let elapsed = Date.now.timeIntervalSince(state.lastActivity)
        let remaining = autoClose - elapsed
        if remaining < window {
            barWidth = max(0, CGFloat(remaining / window) * 160)
        } else {
            barWidth = 0
        }
    }
}

// MARK: - Island content (header + views, only in expanded mode)

struct IslandContentView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var feed = ActivityFeedManager.shared
    @ObservedObject private var floating = FloatingWindowManager.shared
    @ObservedObject private var screenShare = ScreenShareManager.shared
    @ObservedObject private var usageManager = AIUsageManager.shared

    private var splitEligible: Bool {
        let excluded: Set<IslandView> = [.confused, .greeting, .upload, .uploading, .choose]
        return state.isSplitMode && !excluded.contains(state.view)
    }

    private var leftSplitViews: [IslandView] {
        var list = AppState.splitEligibleViews
        if !list.contains(state.view) {
            list.insert(state.view, at: 0)
        }
        return list
    }

    var body: some View {
        VStack(spacing: 0) {
            IslandHeader(state: state, unreadCount: feed.unreadCount, openPopouts: floating.openViews)
                .frame(height: max(28, state.notchHeight))
                .layoutPriority(10)
                .opacity(state.view == .confused ? 0 : 1)
                .animation(.easeInOut(duration: 0.2), value: state.view == .confused)

            if screenShare.showPrivacyPrompt {
                screenShareBanner
                    .padding(.horizontal, 12)
                    .padding(.bottom, 4)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            if splitEligible {
                HStack(spacing: 10) {
                    // Left primary pane with matching switcher header
                    VStack(spacing: 4) {
                        HStack(spacing: 6) {
                            splitPaneSelector(selection: $state.view, options: leftSplitViews)

                            Spacer()

                            Button(action: {
                                floating.openPopout(for: state.view)
                            }) {
                                Image(systemName: "macwindow.badge.plus")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Détacher ce panneau")
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 6)

                        IslandViewContent(view: state.view, state: state, isActiveHost: true)
                            .environment(\.islandViewActive, true)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    // Right secondary pane with quick switcher
                    VStack(spacing: 4) {
                        HStack(spacing: 6) {
                            splitPaneSelector(selection: $state.secondaryView, options: AppState.splitEligibleViews)

                            Spacer()

                            Button(action: {
                                floating.openPopout(for: state.secondaryView)
                            }) {
                                Image(systemName: "macwindow.badge.plus")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Détacher ce panneau")
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 6)

                        IslandViewContent(view: state.secondaryView, state: state, isActiveHost: true)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipped()
                .padding(.horizontal, 10)
                .padding(.top, 4)
            } else {
                let isTall = IslandConst.viewLayouts[state.view]?.isFlexibleHeight == true
                ZStack(alignment: isTall ? .top : .center) {
                    IslandViewContent(view: state.view, state: state, isActiveHost: true)
                        .id(state.view)
                        .frame(maxWidth: .infinity)
                        .frame(height: isTall ? nil : 98)
                        .frame(maxHeight: isTall ? .infinity : nil, alignment: .top)
                        .transition(.asymmetric(
                            insertion: .move(edge: state.swipeDirection >= 0 ? .trailing : .leading).combined(with: .opacity),
                            removal: .move(edge: state.swipeDirection >= 0 ? .leading : .trailing).combined(with: .opacity)
                        ))

                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isTall ? .top : .center)
                .clipped()
                .animation(.spring(response: 0.30, dampingFraction: 0.86), value: state.view)
                .padding(.horizontal, 18)
            }
        }
        .padding(.top, 2)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundColor(Color(hex: "#F5F6F8"))
    }

    private var screenShareBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: screenShare.shareNotchVisible ? "rectangle.inset.filled.and.person.filled" : "eye.slash.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color(hex: "#E5E7EB"))

            VStack(alignment: .leading, spacing: 1) {
                Text("Partage d'écran détecté\(screenShare.activeSourceLabel.isEmpty ? "" : " (\(screenShare.activeSourceLabel))")")
                    .font(.system(size: 10.5, weight: .bold))
                    .lineLimit(1)
                Text("Nook est actuellement masqué du flux partagé. Que faire ?")
                    .font(.system(size: 9.5))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button("Rester caché") {
                screenShare.chooseHidden()
            }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(Color(hex: "#0A0B0E"))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color(hex: "#F5F6F8"))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

            Button("Partager l'encoche") {
                screenShare.chooseShared()
            }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(Color(hex: "#D1D5DB"))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.black)
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
        .cornerRadius(8)
    }

    private func splitPaneSelector(selection: Binding<IslandView>, options: [IslandView]) -> some View {
        Menu {
            ForEach(options, id: \.self) { v in
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        selection.wrappedValue = v
                        state.lastActivity = .now
                    }
                } label: {
                    Label(v.displayTitle, systemImage: v.systemIcon)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: selection.wrappedValue.systemIcon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(MarkTheme.accent)
                Text(selection.wrappedValue.displayTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(MarkTheme.textPrimary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundColor(MarkTheme.textSecondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.06))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.1), lineWidth: 0.8)
            )
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }
}

// MARK: - Island header (5 structured pillars + controls, respecting hardware notch center gap)

struct IslandHeader: View {
    @ObservedObject var state: AppState
    var unreadCount: Int = 0
    var openPopouts: Set<IslandView> = []
    @ObservedObject private var audio = AudioManager.shared
    @ObservedObject private var camera = NotchCameraManager.shared

    private var showHeaderNavTabs: Bool {
        let excluded: Set<IslandView> = [.confused, .greeting, .upload, .uploading, .choose, .approval, .question, .error, .finished, .passkeyPrompt]
        return !state.isSplitMode && !excluded.contains(state.view)
    }

    var body: some View {
        HStack(spacing: 0) {
            // Left of hardware notch — SVG Icon Tabs with sliding capsule
            HStack(spacing: 6) {
                if showHeaderNavTabs {
                    NotchHeaderIconTabs(state: state)
                } else {
                    Text(state.view.displayTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color(hex: "#9CA3AF"))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .padding(.leading, 22)
            .frame(maxWidth: .infinity, alignment: .leading)

            // Reserve center gap for MacBook hardware camera notch
            Rectangle()
                .fill(Color.clear)
                .frame(width: state.notchWidth)

            // Right of hardware notch — Camera Mirror, Settings, Battery, Pin & Close (NO AI usage when open)
            HStack(spacing: 5) {
                if audio.isMicInUse {
                    Button(action: {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            state.swipeDirection = 1
                            state.view = .audioMixer
                            state.lastActivity = .now
                        }
                    }) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.14))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Micro actif (clic : Mixeur)")
                }

                Button(action: {
                    state.lastActivity = .now
                    if state.view != .overview && state.view != .menuGrid {
                        state.swipeDirection = -1
                        withAnimation(.smooth(duration: 0.25)) {
                            state.view = .overview
                        }
                    }
                    camera.toggleMirror()
                }) {
                    Circle()
                        .fill(camera.isExpanded ? Color.white.opacity(0.18) : Color.black)
                        .frame(width: 26, height: 26)
                        .overlay {
                            Image(systemName: "web.camera")
                                .font(.system(size: 11.5))
                                .foregroundColor(.white)
                        }
                }
                .buttonStyle(.plain)
                .help("Miroir caméra")

                Button(action: {
                    NotificationCenter.default.post(name: .openFullSettings, object: nil)
                }) {
                    Circle()
                        .fill(Color.black)
                        .frame(width: 26, height: 26)
                        .overlay {
                            Image(systemName: "gear")
                                .font(.system(size: 11.5))
                                .foregroundColor(.white)
                        }
                }
                .buttonStyle(.plain)
                .help("Réglages Nook")

                Button(action: {
                    state.togglePin()
                }) {
                    Image(systemName: state.isPinned ? "pin.fill" : "pin")
                        .font(.system(size: 10.5))
                        .foregroundColor(state.isPinned ? .white : Color(hex: "#8E939C"))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(state.isPinned ? "Désépingler" : "Épingler ouvert (⌘⇧P)")

                Button(action: { NotificationCenter.default.post(name: .islandCollapse, object: nil) }) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(Color(hex: "#B0B5BE"))
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("Fermer l'encoche (Échap)")
            }
            .padding(.trailing, 22)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: max(28, state.notchHeight))
    }
}

struct PillarButton: View {
    let pillar: MarkPillar
    let isActive: Bool
    var badgeCount: Int = 0
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                HStack(spacing: 4) {
                    Image(systemName: pillar.icon)
                        .font(.system(size: 10.5, weight: isActive ? .semibold : .regular))
                    if isActive {
                        Text(pillar.title)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .foregroundColor(isActive ? Color(hex: "#F5F6F8") : (isHovered ? Color(hex: "#C5C9D0") : Color(hex: "#8E939C")))
                .padding(.horizontal, isActive ? 8 : 0)
                .frame(minWidth: 26, minHeight: 22, maxHeight: 22)
                .background(
                    isActive
                        ? Color(hex: "#23262D")
                        : (isHovered ? Color.white.opacity(0.08) : Color.clear)
                )
                .overlay(
                    Capsule()
                        .stroke(isActive ? Color.white.opacity(0.14) : Color.clear, lineWidth: 0.75)
                )
                .clipShape(Capsule())

                if badgeCount > 0 {
                    Circle()
                        .fill(Color(hex: "#F5F6F8"))
                        .frame(width: 6, height: 6)
                        .offset(x: -1, y: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .help(pillar.title)
        .onHover { isHovered = $0 }
    }
}

struct SubPillarBar: View {
    @ObservedObject var state: AppState
    @ObservedObject private var cfg = FeatureConfigManager.shared
    let pillar: MarkPillar
    var unreadCount: Int = 0

    var body: some View {
        HStack(spacing: 4) {
            ForEach(pillar.subViews.filter { cfg.isViewEnabled($0) }, id: \.self) { sub in
                let isSelected = state.view == sub
                Button(action: {
                    if sub == .prompt {
                        #if !APPSTORE
                        if state.promptContext == nil {
                            state.promptContext = WindowContextCapture.captureActive(from: state.lastExternalApp)
                        }
                        #endif
                    }
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        if state.isSplitMode && state.secondaryView == sub && state.view != sub {
                            state.secondaryView = state.view
                        }
                        state.view = sub
                        state.lastActivity = .now
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: sub.systemIcon)
                            .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                        Text(sub.shortTabTitle)
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                        if sub == .activity && unreadCount > 0 {
                            Text("\(unreadCount)")
                                .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                                .foregroundColor(Color(hex: "#0A0B0E"))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 0.5)
                                .background(Color(hex: "#F5F6F8"))
                                .clipShape(Capsule())
                        }
                    }
                    .foregroundColor(isSelected ? Color(hex: "#F5F6F8") : Color(hex: "#8E939C"))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(isSelected ? Color.white.opacity(0.14) : Color.white.opacity(0.04))
                    .overlay(
                        Capsule()
                            .stroke(isSelected ? Color.white.opacity(0.28) : Color.white.opacity(0.05), lineWidth: 0.75)
                    )
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
    }
}

struct TabButton: View {
    let icon: String
    let view: IslandView
    @ObservedObject var state: AppState
    var badgeCount: Int = 0
    var helpText: String = ""
    var preAction: (() -> Void)? = nil
    @State private var isHovered = false

    private var isOn: Bool {
        if view == .overview { return state.view == .overview || state.view == .empty }
        return state.view == view
    }

    var body: some View {
        Button(action: {
            preAction?()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                if state.isSplitMode && state.secondaryView == view && state.view != view {
                    state.secondaryView = state.view
                }
                state.view = view
                state.lastActivity = .now
            }
        }) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: icon)
                    .font(.system(size: 11.5))
                    .foregroundColor(isOn ? Color(hex: "#F5F6F8") : (isHovered ? Color(hex: "#B0B5BE") : Color(hex: "#8E939C")))
                    .frame(width: 23, height: 22)
                    .background(
                        isOn ? Color(hex: "#141416") :
                        isHovered ? Color.white.opacity(0.07) : Color.clear
                    )
                    .clipShape(Capsule())

                if badgeCount > 0 {
                    Circle()
                        .fill(Color(hex: "#F5F6F8"))
                        .frame(width: 6, height: 6)
                        .offset(x: -1, y: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Claude Plan header pill (GitHub build only)

#if !APPSTORE
struct ClaudePlanHeaderPill: View {
    @ObservedObject var state: AppState
    var codex: Bool = false
    @State private var isHovered = false

    private var effectiveColor: String {
        if codex { return CodexPlanGauge.color(state.codexPlanUsage) }
        return ClaudePlanGauge.color(for: (state.demoPlanUsageOverride ?? state.claudePlanUsage).flatMap { ClaudePlanGauge.dominantPct($0) })
    }

    private var label: String {
        if codex { return CodexPlanGauge.pillLabel(state.codexPlanUsage) }
        guard let usage = state.demoPlanUsageOverride ?? state.claudePlanUsage,
              let pct = ClaudePlanGauge.dominantPct(usage) else { return "Claude —" }
        return "Claude \(Int(pct.rounded()))%"
    }

    private var isOpen: Bool { state.showingPlanDetail && state.planDetailIsCodex == codex }
    private var isActive: Bool { isOpen || isHovered }

    var body: some View {
        Button(action: {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                let open = isOpen
                state.planDetailIsCodex = codex
                state.showingPlanDetail = !open
            }
            if codex { state.refreshCodexPlanUsage() }
        }) {
            HStack(spacing: 4) {
                Circle()
                    .fill(Color(hex: effectiveColor))
                    .frame(width: 6, height: 6)
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(isActive
                                     ? Color(hex: effectiveColor).lighter(by: 0.3)
                                     : Color(hex: "#6B7079"))
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(isActive ? Color(hex: effectiveColor).opacity(0.18) : Color(hex: "#0E0F11")))
            .overlay(Capsule().stroke(Color(hex: effectiveColor).opacity(isActive ? 0.55 : 0.14), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { h in
            withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) { isHovered = h }
        }
        .onAppear { if codex { state.refreshCodexPlanUsage() } }
    }
}
#endif

// MARK: - Compact mini mochi grid (2×2 to the right of the notch)

struct CompactMiniGrid: View {
    @ObservedObject var state: AppState

    var body: some View {
        let cols = [GridItem(.fixed(12), spacing: 4), GridItem(.fixed(12), spacing: 4)]
        LazyVGrid(columns: cols, spacing: 4) {
            ForEach(state.gridSlots, id: \.id) { slot in
                switch slot {
                case .pill(let id):
                    if let task = state.tasks.first(where: { $0.id == id }) {
                        MiniBotCanvasView(task: task)
                            .frame(width: 12 / 0.6, height: 12 / 0.6)
                            .frame(width: 12, height: 12, alignment: .center)
                    }
                case .waiting(let ids):
                    Text(verbatim: "+\(ids.count)")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundColor(Color(hex: "#F5F6F8"))
                        .frame(width: 12, height: 12)
                }
            }
        }
        .frame(width: 28, height: 28)
    }
}
