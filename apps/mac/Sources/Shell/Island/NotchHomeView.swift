import AppKit
import SwiftUI

// MARK: - Top Header Icon-Only SVG Navigation Tabs (Sliding Pill Capsule)

private enum NotchNavIconKind {
    case home
    case mixer
    case lock
    case clipboard
    case code
}

private struct NotchNavSVGShape: Shape {
    let kind: NotchNavIconKind

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height)
        let ox = rect.minX + (rect.width - s) / 2
        let oy = rect.minY + (rect.height - s) / 2
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }

        var path = Path()
        switch kind {
        case .home:
            path.move(to: p(0.50, 0.12))
            path.addLine(to: p(0.11, 0.45))
            path.addQuadCurve(to: p(0.16, 0.52), control: p(0.08, 0.48))
            path.addLine(to: p(0.21, 0.52))
            path.addLine(to: p(0.21, 0.85))
            path.addQuadCurve(to: p(0.27, 0.90), control: p(0.21, 0.90))
            path.addLine(to: p(0.41, 0.90))
            path.addLine(to: p(0.41, 0.64))
            path.addQuadCurve(to: p(0.50, 0.58), control: p(0.41, 0.58))
            path.addQuadCurve(to: p(0.59, 0.64), control: p(0.59, 0.58))
            path.addLine(to: p(0.59, 0.90))
            path.addLine(to: p(0.73, 0.90))
            path.addQuadCurve(to: p(0.79, 0.85), control: p(0.79, 0.90))
            path.addLine(to: p(0.79, 0.52))
            path.addLine(to: p(0.84, 0.52))
            path.addQuadCurve(to: p(0.89, 0.45), control: p(0.92, 0.48))
            path.closeSubpath()

        case .mixer:
            let cols: [(x: CGFloat, knobY: CGFloat)] = [(0.20, 0.34), (0.50, 0.66), (0.80, 0.42)]
            for c in cols {
                path.addRoundedRect(in: CGRect(x: ox + (c.x - 0.045) * s, y: oy + 0.14 * s, width: 0.09 * s, height: 0.72 * s), cornerSize: CGSize(width: 0.045 * s, height: 0.045 * s))
                path.addRoundedRect(in: CGRect(x: ox + (c.x - 0.115) * s, y: oy + (c.knobY - 0.07) * s, width: 0.23 * s, height: 0.14 * s), cornerSize: CGSize(width: 0.06 * s, height: 0.06 * s))
            }

        case .lock:
            path.addRoundedRect(in: CGRect(x: ox + 0.18 * s, y: oy + 0.44 * s, width: 0.64 * s, height: 0.46 * s), cornerSize: CGSize(width: 0.12 * s, height: 0.12 * s))
            path.addEllipse(in: CGRect(x: ox + 0.43 * s, y: oy + 0.59 * s, width: 0.14 * s, height: 0.14 * s))
            var shackle = Path()
            shackle.move(to: p(0.30, 0.44))
            shackle.addLine(to: p(0.30, 0.34))
            shackle.addArc(center: p(0.50, 0.34), radius: 0.20 * s, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            shackle.addLine(to: p(0.70, 0.44))
            shackle.addLine(to: p(0.60, 0.44))
            shackle.addLine(to: p(0.60, 0.34))
            shackle.addArc(center: p(0.50, 0.34), radius: 0.10 * s, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: true)
            shackle.addLine(to: p(0.40, 0.44))
            shackle.closeSubpath()
            path.addPath(shackle)

        case .clipboard:
            path.addRoundedRect(in: CGRect(x: ox + 0.33 * s, y: oy + 0.08 * s, width: 0.34 * s, height: 0.14 * s), cornerSize: CGSize(width: 0.06 * s, height: 0.06 * s))
            path.addRoundedRect(in: CGRect(x: ox + 0.20 * s, y: oy + 0.21 * s, width: 0.60 * s, height: 0.70 * s), cornerSize: CGSize(width: 0.11 * s, height: 0.11 * s))
            path.addRoundedRect(in: CGRect(x: ox + 0.33 * s, y: oy + 0.43 * s, width: 0.34 * s, height: 0.08 * s), cornerSize: CGSize(width: 0.04 * s, height: 0.04 * s))
            path.addRoundedRect(in: CGRect(x: ox + 0.33 * s, y: oy + 0.59 * s, width: 0.24 * s, height: 0.08 * s), cornerSize: CGSize(width: 0.04 * s, height: 0.04 * s))

        case .code:
            // </> : two chevrons and a slash, as one outline
            var strokes = Path()
            strokes.move(to: p(0.30, 0.26))
            strokes.addLine(to: p(0.08, 0.50))
            strokes.addLine(to: p(0.30, 0.74))
            strokes.move(to: p(0.70, 0.26))
            strokes.addLine(to: p(0.92, 0.50))
            strokes.addLine(to: p(0.70, 0.74))
            strokes.move(to: p(0.58, 0.16))
            strokes.addLine(to: p(0.42, 0.84))
            path = strokes.strokedPath(StrokeStyle(lineWidth: 0.11 * s, lineCap: .round, lineJoin: .round))
        }
        return path
    }
}

struct NotchHeaderIconTabs: View {
    @ObservedObject var state: AppState
    var width = IslandConst.expandedWidth
    /// In a column of that height, when the notch is on a side edge.
    var railHeight: CGFloat?
    @ObservedObject private var cfg = FeatureConfigManager.shared
    @ObservedObject private var layout = NotchLayout.shared
    @Namespace private var tabCapsuleNamespace
    @Environment(\.isOnGlass) private var isOnGlass

    /// At the top of the screen they are on the black; elsewhere the glass can be under them.
    private var unselected: Color { isOnGlass && NotchGlass.edge != .top ? .white.opacity(0.75) : .gray }

    private var visibleTabs: [IslandView] {
        let all = IslandView.swipeOrder.filter { $0 == .overview || cfg.isViewEnabled($0) }
        guard NotchSize(width: width) == .small, state.notchWidth >= 40, all.count > 1 else { return all }
        // Room for two: this page and the next one, so that a click after the other goes through them all.
        guard let here = all.firstIndex(of: normalizedActiveView) else { return Array(all.prefix(2)) }
        return [all[here], all[(here + 1) % all.count]]
    }

    private var normalizedActiveView: IslandView {
        state.view == .menuGrid ? .overview : state.view == .approval ? .liveCode : state.view
    }

    private func iconKind(for view: IslandView) -> NotchNavIconKind? {
        switch view {
        case .audioMixer: return .mixer
        case .keepass:    return .lock
        case .clipboard:  return .clipboard
        case .liveCode:   return .code
        case .overview:   return .home
        default:          return nil
        }
    }

    var body: some View {
        let slot = railHeight.map { layout.railSlot(count: visibleTabs.count, height: $0) }
            ?? layout.headerSlot(count: visibleTabs.count, width: width, notch: state.notchWidth)
        let icon = min(13.5, slot * 0.5)
        (railHeight == nil ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))) {
            ForEach(visibleTabs, id: \.self) { tab in
                let isSelected = normalizedActiveView == tab
                Button {
                    let currentIdx = visibleTabs.firstIndex(of: normalizedActiveView) ?? 0
                    let targetIdx = visibleTabs.firstIndex(of: tab) ?? 0
                    state.swipeDirection = targetIdx >= currentIdx ? 1 : -1
                    state.lastActivity = .now
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                        state.view = tab
                    }
                } label: {
                    Group {
                        if let kind = iconKind(for: tab) {
                            NotchNavSVGShape(kind: kind)
                                .fill(isSelected ? Color.white : unselected, style: FillStyle(eoFill: true))
                        } else {
                            Image(systemName: tab.systemIcon)
                                .font(.system(size: icon * 0.9, weight: .semibold))
                                .foregroundColor(isSelected ? .white : unselected)
                        }
                    }
                        .frame(width: icon, height: icon)
                        .frame(width: railHeight == nil ? slot : 24, height: railHeight == nil ? 24 : slot)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(Color(hex: "#141416"))
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6))
                                    .matchedGeometryEffect(id: "tabCapsule", in: tabCapsuleNamespace)
                            } else {
                                Capsule()
                                    .fill(Color.clear)
                                    .matchedGeometryEffect(id: "tabCapsule", in: tabCapsuleNamespace)
                                    .hidden()
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(tab.displayTitle)
                .accessibilityLabel(tab.displayTitle)
            }
        }
        .clipShape(Capsule())
        .animation(.smooth(duration: 0.28), value: normalizedActiveView)
    }
}

// MARK: - Open Home View (Music Player + Calendar + Camera Mirror + Quick Strip)

struct NotchHomeView: View {
    @Environment(\.isOnGlass) private var isOnGlass
    @ObservedObject var state: AppState
    @ObservedObject private var audio = AudioManager.shared
    @ObservedObject private var cfg = FeatureConfigManager.shared
    @ObservedObject private var media = NotchMediaCenter.shared
    @ObservedObject private var camera = NotchCameraManager.shared
    @ObservedObject private var lyrics = NotchLyricsManager.shared
    @ObservedObject private var layout = NotchLayout.shared
    @ObservedObject private var screenShare = ScreenShareManager.shared
    @ObservedObject private var clock = NotchClock.shared
    @Environment(\.notchEditing) private var editing

    private var size: NotchSize { layout.currentSize }
    private var narrow: Bool { size != .large }

    var body: some View {
        let showCamera = camera.isExpanded
        let left = layout.bottom(left: true), right = layout.bottom(left: false)
        let emptyLeft = layout.bottomSlots(left: true), emptyRight = layout.bottomSlots(left: false)
        let button = buttonSize(left + right, empty: emptyLeft + emptyRight)
        let height = CGFloat(152), full = height + NotchLayout.stripHeight

        Group {
            if left.count + emptyLeft == 0 && right.count + emptyRight == 0 {
                cards(camera: showCamera, tall: true).frame(height: full)
            } else if let free = freeSide(left, right, emptyLeft, emptyRight) {
                // Nothing under one of the two cards: it goes down to the bottom, the other keeps its buttons.
                HStack(alignment: .top, spacing: 14) {
                    ForEach([true, false], id: \.self) { side in
                        VStack(spacing: 5) {
                            slot(left: side, camera: showCamera, tall: side == free).frame(height: side == free ? full : height)
                            if side != free {
                                strip(side ? left : right, place: side ? .bottomLeft : .bottomRight,
                                      empty: side ? emptyLeft : emptyRight, size: button)
                                    .frame(maxWidth: .infinity, alignment: side ? .leading : .trailing)
                                    .frame(height: 26)
                            }
                        }
                        .fixedSize(horizontal: slotWidth(left: side) != nil, vertical: false)
                    }
                }
            } else {
                VStack(spacing: 5) {
                    cards(camera: showCamera, tall: false).frame(height: height)
                    HStack(spacing: 7) {
                        strip(left, place: .bottomLeft, empty: emptyLeft, size: button)
                        Spacer(minLength: 4)
                        strip(right, place: .bottomRight, empty: emptyRight, size: button)
                    }
                    .frame(height: 26)
                }
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.8), value: showCamera)
        .padding(.horizontal, size == .large ? 12 : 6)
        .padding(.top, 2)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: size) { NotificationCenter.default.post(name: .islandResize, object: nil) }
        .onAppear {
            media.refreshAll()
            lyrics.syncTrack(title: media.currentState.title, artist: media.currentState.artist)
        }
        .onChange(of: "\(media.currentState.title)|\(media.currentState.artist)") { _, _ in
            lyrics.syncTrack(title: media.currentState.title, artist: media.currentState.artist)
        }
    }

    private func cards(camera: Bool, tall: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            if narrow {
                middle(camera: camera, tall: tall)
            } else {
                slot(left: true, camera: camera, tall: tall)
                slot(left: false, camera: camera, tall: tall)
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// The side with nothing under its card, when the other side's buttons fit under their own.
    private func freeSide(_ left: [HomeButton], _ right: [HomeButton], _ emptyLeft: Int, _ emptyRight: Int) -> Bool? {
        let hasLeft = left.count + emptyLeft > 0, hasRight = right.count + emptyRight > 0
        guard !narrow, hasLeft != hasRight, layout.shownLeftCard != .none, layout.shownRightCard != .none else { return nil }
        let shown = left + right, isLeft = hasLeft, empty = emptyLeft + emptyRight
        let button = buttonSize(shown, empty: empty) + 7
        let needed = shown.reduce(-7 + CGFloat(empty) * button) { $0 + ($1 == .volume ? 187 : button) }
        let hasMusic = layout.shownLeftCard == .music || layout.shownRightCard == .music
        let room: CGFloat = slotWidth(left: isLeft) ?? (hasMusic ? 380 : 295)
        return needed <= room ? !isLeft : nil
    }

    /// The fixed width of a card beside the music, nil for one that takes the room left.
    private func slotWidth(left: Bool) -> CGFloat? {
        let own = left ? layout.shownLeftCard : layout.shownRightCard, other = left ? layout.shownRightCard : layout.shownLeftCard
        return own != .music && other == .music ? 215 : nil
    }

    /// The only card of the narrow notch: the mirror takes its place while it is open.
    @ViewBuilder private func middle(camera: Bool, tall: Bool) -> some View {
        if clock.ringing != nil {
            ClockCard()
        } else if camera {
            NotchCameraMirrorCard()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch layout.shownMiddleCard {
            case .music:    NookMusicPlayerCard(media: media.currentState, isExpanded: state.mode == .expanded, narrow: true, tall: tall)
            case .calendar: NookCalendarHomeWidget()
            case .usage:    NotchUsageHomeCard()
            case .calculator: CalculatorCard()
            case .clock:    ClockCard()
            case .activity: ActivityCard()
            case .stocks:   StocksHomeCard()
            case .weather:  WeatherHomeCard()
            case .none:     EmptyView()
            }
        }
    }

    /// The mirror and the lyrics, once open, take the place of the card beside the music: never the
    /// music's own, which has the button that closes the lyrics.
    @ViewBuilder private func slot(left: Bool, camera: Bool, tall: Bool) -> some View {
        let own = left ? layout.shownLeftCard : layout.shownRightCard
        let hasMusic = layout.shownLeftCard == .music || layout.shownRightCard == .music
        let isSide = left == (layout.shownRightCard == .music)
        if clock.ringing != nil && !left && layout.shownLeftCard != .clock && layout.shownRightCard != .clock {
            ClockCard()
                .frame(width: 215)
                .frame(maxHeight: .infinity)
        } else if isSide && camera {
            NotchCameraMirrorCard()
                .transition(.scale(scale: 0.92).combined(with: .opacity))
                .frame(width: 215)
                .frame(maxHeight: .infinity)
        } else if isSide && hasMusic && lyrics.isEnabledForCurrentTrack && media.currentState.hasTrack {
            NotchLyricsCard(media: media.currentState)
                .transition(.opacity)
                .frame(width: 215)
                .frame(maxHeight: .infinity)
        } else if own != .none {
            card(own, tall: tall)
        }
    }

    /// The music takes the room that is left; the others keep their width, unless they are alone.
    @ViewBuilder private func card(_ card: HomeCard, tall: Bool) -> some View {
        let alone = layout.shownLeftCard == .none || layout.shownRightCard == .none
        let wide = card == .music || alone || (layout.shownLeftCard != .music && layout.shownRightCard != .music)
        Group {
            switch card {
            case .music:
                NookMusicPlayerCard(
                    media: media.currentState,
                    isExpanded: state.mode == .expanded && (state.view == .overview || state.view == .menuGrid),
                    tall: tall
                )
            case .calendar: NookCalendarHomeWidget()
            case .usage:    NotchUsageHomeCard()
            case .calculator: CalculatorCard()
            case .clock:    ClockCard()
            case .activity: ActivityCard()
            case .stocks:   StocksHomeCard()
            case .weather:  WeatherHomeCard()
            case .none:     EmptyView()
            }
        }
        .frame(width: wide ? nil : 215)
        .frame(maxWidth: wide ? .infinity : nil, maxHeight: .infinity)
        .transition(.opacity)
    }

    // MARK: - Bottom strip: the volume, then the buttons chosen in the Hub

    private func buttonSize(_ shown: [HomeButton], empty: Int = 0) -> CGFloat {
        let button = (narrow ? 33 : layout.bottomSlot(shown, width: IslandConst.expandedWidth, empty: empty)) - 7
        return layout.smallIcons ? min(21, button) : button
    }

    /// A row of buttons under the cards, with its empty places; in the Hub, a "+" while there is room.
    private func strip(_ list: [HomeButton], place: NotchPlace, empty: Int, size: CGFloat) -> some View {
        let room = place == .bottomLeft ? layout.currentSize.bottomLeft : layout.currentSize.bottomRight
        let plus = editing && empty == 0 && !list.isEmpty && list.count < room && !place.addable(layout).isEmpty
        return HStack(spacing: 7) {
            ForEach(list) { item in
                Group {
                    if item == .volume { volume } else { NotchButton(item: item, size: size, framed: true, state: state) }
                }
                .modifier(NotchEditableButton(piece: .button(item), place: place))
            }
            ForEach(0..<empty, id: \.self) { _ in NotchEmptySlot(place: place, size: size) }
            if plus { NotchEmptySlot(place: place, size: size, kept: false) }
        }
        .modifier(NotchEditableRow(place: place, step: size + 7))
    }

    private var volume: some View {
        let outDev = audio.defaultOutputDevice
        let outMuted = outDev?.isMuted ?? false
        let outPct = Int(round((outDev?.volume ?? 0) * 100))
        return HStack(spacing: 5) {
            Button { audio.toggleDefaultOutputMute() } label: {
                Image(systemName: outMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 10.5))
                    .foregroundColor(outMuted ? Color(hex: "#F5F6F8") : Color(hex: "#9CA3AF"))
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help(outMuted ? tr("Réactiver le son") : tr("Couper le son"))

            if let outDev {
                Slider(
                    value: Binding(
                        get: { Double(outDev.volume) },
                        set: { audio.setDeviceVolume(outDev, volume: Float($0)) }
                    ),
                    in: 0...1
                )
                .controlSize(.mini)
                .frame(width: narrow ? 48 : 104)
                .tint(Color(hex: "#F5F6F8"))
            }

            if !narrow {
                Text(outMuted ? "MUTE" : "\(outPct)%")
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    .foregroundColor(isOnGlass ? .white.opacity(0.85) : MarkTheme.textMuted)
                    .frame(width: 28, alignment: .leading)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(Color.black.opacity(isOnGlass ? 0.35 : 1))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
        .clipShape(Capsule())
    }
}

// MARK: - Buttons

/// One button of the open notch, wherever it was placed in the Hub.
struct NotchButton: View {
    let item: HomeButton
    let size: CGFloat
    let framed: Bool
    @ObservedObject var state: AppState
    @ObservedObject private var audio = AudioManager.shared
    @ObservedObject private var cfg = FeatureConfigManager.shared
    @ObservedObject private var camera = NotchCameraManager.shared
    @ObservedObject private var replay = ReplayBufferManager.shared
    @ObservedObject private var systemMonitor = SystemMonitorManager.shared
    @ObservedObject private var position = NotchPosition.shared
    @Environment(\.isOnGlass) private var isOnGlass

    @ViewBuilder var body: some View {
        switch item {
        case .volume:
            EmptyView()
        case .microphone:
            if cfg.isEnabled(.audio) {
                let muted = audio.defaultInputDevice?.isMuted ?? false
                let used = audio.isMicInUse
                chip(muted ? "mic.slash.fill" : "mic.fill", on: muted || used,
                     help: muted ? tr("Activer le micro") : used ? tr("Micro utilisé en ce moment : couper") : tr("Couper le micro")) {
                    audio.toggleDefaultMicMute()
                }
            }
        case .capture:
            if cfg.isEnabled(.capture) {
                chip("camera.viewfinder", help: tr("Capture d’écran")) { ScreenshotOverlayManager.shared.startCapture() }
            }
        case .colorPicker:
            if cfg.isEnabled(.capture) {
                chip("eyedropper.halffull", help: tr("Pipette HEX")) { QuickToolsManager.shared.pickScreenColor() }
            }
        case .clip:
            if cfg.isEnabled(.replayClip) {
                chip(replay.isRecording ? "arrow.trianglehead.2.counterclockwise.rotate.90" : "film",
                      on: replay.isRecording, help: tr("Sauver Replay Clip")) { replay.saveClip() }
                    .disabled(replay.isSaving)
            }
        case .record:
            if cfg.isEnabled(.replayClip) {
                if replay.isDirectRecording {
                    Button { replay.toggleDirectRecording() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "stop.fill").font(.system(size: 8.5, weight: .bold))
                            if framed { Text(replay.recordingElapsedText).font(.system(size: 9.5, weight: .bold).monospacedDigit()) }
                        }
                        .padding(.horizontal, 8)
                        .frame(height: size)
                        .background(Color(hex: "#F5F6F8"))
                        .foregroundColor(Color(hex: "#0A0B0E"))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(replay.isSaving)
                    .help(tr("Arrêter l’enregistrement"))
                } else {
                    chip("record.circle", help: tr("Enregistrer l’écran (Rec)")) { replay.toggleDirectRecording() }
                        .disabled(replay.isSaving)
                }
            }
        case .closedLid:
            let awake = systemMonitor.closedLidDisabledSleep
            chip(awake ? "laptopcomputer" : "laptopcomputer.slash", on: awake,
                  help: awake ? String(localized: "nook.closedlid.disable") : String(localized: "nook.closedlid.enable")) {
                systemMonitor.toggleClosedLidKeepAwake()
            }
        case .mirror:
            chip("web.camera", on: camera.isExpanded, help: tr("Miroir caméra")) {
                state.lastActivity = .now
                if state.view != .overview && state.view != .menuGrid {
                    state.swipeDirection = -1
                    withAnimation(.smooth(duration: 0.25)) { state.view = .overview }
                }
                camera.toggleMirror()
            }
        case .settings:
            chip("gear", help: tr("Ouvrir le Hub")) { NotificationCenter.default.post(name: .openFullSettings, object: nil) }
        case .pin:
            chip(state.isPinned ? "pin.fill" : "pin", on: state.isPinned, help: state.isPinned ? tr("Désépingler") : tr("Épingler ouvert (⌘⇧P)")) {
                state.togglePin()
            }
        case .positionLock:
            let locked = position.locked
            chip(locked ? "lock" : "lock.open", on: !locked,
                 help: locked ? tr("Déverrouiller la position de l’encoche") : tr("Verrouiller la position de l’encoche")) { position.locked.toggle() }
        case .close:
            chip(item.symbol, help: tr("Fermer l’encoche (Échap)")) { NotificationCenter.default.post(name: .islandCollapse, object: nil) }
        }
    }

    private func chip(_ symbol: String, on: Bool = false, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundColor(on || isOnGlass ? Color(hex: "#F5F6F8") : MarkTheme.textSecondary)
                .frame(width: size, height: size)
                .background(on ? Color(hex: "#1C1C1F").opacity(isOnGlass ? 0.7 : 1) : Color.black.opacity(isOnGlass ? 0.35 : 1))
                .overlay { if framed { Circle().strokeBorder(Color.white.opacity(on ? 0.22 : 0.09), lineWidth: 0.75) } }
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: - AI usage card

/// The AIs whose limit is known: what is used, and when it starts again from zero.
private struct NotchUsageHomeCard: View {
    @ObservedObject private var usage = AIUsageManager.shared

    var body: some View {
        let known = usage.orderedHubSnapshots.filter(\.isQuotaKnown).prefix(3)
        VStack(alignment: .leading, spacing: 9) {
            if known.isEmpty {
                Text(tr("Aucune limite d’IA connue"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ForEach(known) { item in
                HStack(spacing: 8) {
                    AIProviderLogoView(provider: item.id, size: 15).frame(width: 18)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Text(item.id.displayName).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
                            Spacer(minLength: 4)
                            if let reset = item.resetDate, reset > .now, let left = AICostPricing.formatCountdown(until: reset) {
                                Text(left).font(.system(size: 9).monospacedDigit()).foregroundColor(Color(hex: "#8E939C"))
                            }
                            Text(item.percentageLabel).font(.system(size: 10.5, weight: .bold).monospacedDigit())
                        }
                        Capsule().fill(Color.white.opacity(0.12)).frame(height: 3)
                            .overlay(alignment: .leading) {
                                GeometryReader { g in
                                    Capsule()
                                        .fill(Color(hex: AICostPricing.severityHex(for: item.primaryFraction, active: true)))
                                        .frame(width: g.size.width * min(1, max(0, item.primaryFraction)))
                                }
                            }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .padding(.vertical, 4)
    }
}

// MARK: - Music Player Card (Artwork Glow + App Badge + Seek + Slots)

private struct NookMusicPlayerCard: View {
    @Environment(\.isOnGlass) private var isOnGlass
    let media: NotchMediaState
    let isExpanded: Bool
    var narrow = false
    /// No buttons under it: it goes down to the bottom of the notch.
    var tall = false
    @ObservedObject private var lyrics = NotchLyricsManager.shared

    @ViewBuilder private var transport: some View {
        NowPlayingIconButton(icon: "backward.fill", size: 16, tint: .white.opacity(0.9), help: LocalizedStringKey(tr("Précédent"))) { media.onPrevious() }
        NowPlayingIconButton(icon: media.isPlaying ? "pause.fill" : "play.fill", size: 22, tint: .white, help: media.isPlaying ? "Pause" : LocalizedStringKey(tr("Lecture"))) {
            media.onPlayPause()
        }
        NowPlayingIconButton(icon: "forward.fill", size: 16, tint: .white.opacity(0.9), help: LocalizedStringKey(tr("Suivant"))) { media.onNext() }
    }

    /// Pressable only once words were found for this very track.
    private var lyricsButton: some View {
        let on = lyrics.isEnabledForCurrentTrack
        let found = !lyrics.lines.isEmpty
        return NowPlayingIconButton(icon: on ? "quote.bubble.fill" : "quote.bubble", size: 11, tint: on ? .white : .white.opacity(0.75),
                                    help: !found ? LocalizedStringKey(tr("Pas de paroles pour ce titre")) : on ? LocalizedStringKey(tr("Masquer les paroles")) : LocalizedStringKey(tr("Afficher les paroles"))) {
            withAnimation(.smooth(duration: 0.25)) { lyrics.toggle(title: media.title, artist: media.artist) }
        }
        .disabled(!found)
        .opacity(found ? 1 : 0.3)
    }

    /// Under the large size: the cover and the title, the progress over the whole width, the buttons
    /// below. The words take the cover's place.
    private var stacked: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                if lyrics.isEnabledForCurrentTrack && !lyrics.lines.isEmpty {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(media.artist.isEmpty ? media.title : "\(media.title) · \(media.artist)")
                            .font(.system(size: 9.5, weight: .medium)).foregroundColor(Color(white: 0.62)).lineLimit(1)
                        NotchLyricsCard(media: media, compact: true).padding(.horizontal, -6)
                    }
                    .transition(.opacity)
                } else {
                    Button { media.onOpenApp() } label: {
                        Group {
                            if let art = media.artwork {
                                Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
                            } else {
                                Image(systemName: "music.note").font(.system(size: 18, weight: .semibold))
                                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(hex: "#1C1C1F"))
                            }
                        }
                        .frame(width: tall ? 88 : 72, height: tall ? 88 : 72)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(media.title).font(.system(size: 15, weight: .semibold)).foregroundColor(MarkTheme.textPrimary)
                        Text(media.subtitle.isEmpty ? media.sourceName : media.subtitle).font(.system(size: 12.5)).foregroundColor(Color(white: 0.62))
                    }
                    .lineLimit(1)
                }
                Spacer(minLength: 4)
                NookMusicBarsView(isPlaying: media.isPlaying && isExpanded, tint: media.isPlaying ? media.effectiveTint : Color.gray)
                    .padding(.trailing, 4)
            }
            .frame(height: tall ? 88 : 72)

            if media.duration > 0 {
                TimelineView(.animation(minimumInterval: 0.5, paused: !media.isPlaying || !isExpanded)) { ctx in
                    NowPlayingProgress(position: media.position(ctx.date), duration: media.duration, accent: .white,
                                       canSeek: media.canSeek, onSeek: { media.onSeek?($0) })
                }
                .frame(height: 14)
            }

            HStack(spacing: 0) {
                if media.supportsShuffleRepeat {
                    NowPlayingIconButton(icon: "shuffle", size: 12, tint: media.shuffling ? .white : isOnGlass ? .white.opacity(0.7) : .gray, help: LocalizedStringKey(tr("Aléatoire"))) { media.onToggleShuffle?() }
                } else {
                    Color.clear.frame(width: 28, height: 28)
                }
                Spacer(minLength: 0)
                NowPlayingIconButton(icon: "backward.fill", size: 15, tint: .white, help: LocalizedStringKey(tr("Précédent"))) { media.onPrevious() }
                Spacer(minLength: 0)
                NowPlayingIconButton(icon: media.isPlaying ? "pause.fill" : "play.fill", size: 21, tint: .white,
                                     help: media.isPlaying ? "Pause" : LocalizedStringKey(tr("Lecture"))) { media.onPlayPause() }
                Spacer(minLength: 0)
                NowPlayingIconButton(icon: "forward.fill", size: 15, tint: .white, help: LocalizedStringKey(tr("Suivant"))) { media.onNext() }
                Spacer(minLength: 0)
                lyricsButton
            }
            .frame(maxWidth: 330)
            .frame(height: 30)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var body: some View {
        Group { if narrow && media.hasTrack { stacked } else { wide } }
            .task(id: isExpanded && media.hasTrack ? "\(media.title)|\(media.artist)" : "") {
                guard isExpanded, media.hasTrack else { return }
                // Tracks skipped quickly are not looked up.
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                lyrics.prepare(title: media.title, artist: media.artist)
            }
    }

    private var cover: CGFloat { narrow ? 58 : tall ? 132 : 112 }

    private var wide: some View {
        HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                Button {
                    if media.hasTrack { media.onOpenApp() }
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        Group {
                            if let art = media.artwork {
                                Image(nsImage: art)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                            } else {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .fill(Color.black)
                                    Image(systemName: media.hasTrack ? "music.note" : "headphones")
                                        .font(.system(size: 22, weight: .semibold))
                                        .foregroundColor(media.hasTrack ? .white : MarkTheme.textMuted)
                                }
                            }
                        }
                        .frame(width: cover, height: cover)
                        .clipShape(RoundedRectangle(cornerRadius: narrow ? 9 : 13, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: narrow ? 9 : 13, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
                        )
                        .scaleEffect(media.hasTrack && !media.isPlaying ? 0.88 : 1.0)
                        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: media.isPlaying)

                        if media.hasTrack, let bid = media.bundleIdentifier,
                           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                                .resizable()
                                .frame(width: narrow ? 17 : 24, height: narrow ? 17 : 24)
                                .offset(x: 5, y: 5)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            .frame(width: cover + 4, height: cover + 4, alignment: .leading)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(media.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(media.hasTrack ? MarkTheme.textPrimary : MarkTheme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Text(media.subtitle.isEmpty ? media.sourceName : media.subtitle)
                            .font(.system(size: 12))
                            .foregroundColor(Color(white: 0.62))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer(minLength: 4)

                    if media.hasTrack {
                        lyricsButton
                        if !narrow { NookMusicBarsView(
                            isPlaying: media.isPlaying && isExpanded,
                            tint: media.isPlaying ? media.effectiveTint : Color.gray
                        ) }
                    }
                }

                if media.hasTrack {
                    Group {
                        if media.duration > 0 {
                            TimelineView(.animation(minimumInterval: 0.5, paused: !media.isPlaying || !isExpanded)) { ctx in
                                NowPlayingProgress(
                                    position: media.position(ctx.date),
                                    duration: media.duration,
                                    accent: .white,
                                    canSeek: media.canSeek,
                                    onSeek: { sec in media.onSeek?(sec) }
                                )
                            }
                        } else {
                            Capsule()
                                .fill(Color.white.opacity(0.10))
                                .frame(height: 3)
                                .overlay(
                                    GeometryReader { g in
                                        Capsule()
                                            .fill(Color.white.opacity(media.isPlaying ? 0.65 : 0.25))
                                            .frame(width: media.isPlaying ? g.size.width * 0.45 : g.size.width * 0.18)
                                    },
                                    alignment: .leading
                                )
                        }
                    }
                    .frame(height: 16, alignment: .center)

                    HStack(spacing: narrow ? 0 : 6) {
                        if media.supportsShuffleRepeat {
                            NowPlayingIconButton(icon: "shuffle", size: 10, tint: media.shuffling ? .white : isOnGlass ? .white.opacity(0.7) : .gray, help: LocalizedStringKey(tr("Aléatoire"))) {
                                media.onToggleShuffle?()
                            }
                        }
                        Spacer(minLength: 0)
                        transport
                        Spacer(minLength: 0)
                        if media.supportsShuffleRepeat {
                            NowPlayingIconButton(icon: "repeat", size: 10, tint: media.repeating ? .white : isOnGlass ? .white.opacity(0.7) : .gray, help: LocalizedStringKey(tr("Répéter"))) {
                                media.onToggleRepeat?()
                            }
                        }
                    }
                    .padding(.top, 2)
                } else {
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        #if !APPSTORE
                        if SpotifyController.shared.isInstalled {
                            Button {
                                SpotifyController.shared.openSpotify()
                            } label: {
                                Label("Spotify", systemImage: "play.circle.fill")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .padding(.horizontal, 9)
                                    .frame(height: 24)
                                    .background(Color.black)
                                    .foregroundColor(MarkTheme.textPrimary)
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        Button {
                            MusicController.shared.openMusic()
                        } label: {
                            Label(tr("Musique"), systemImage: "music.note")
                                .font(.system(size: 10.5, weight: .medium))
                                .padding(.horizontal, 9)
                                .frame(height: 24)
                                .background(Color.black)
                                .foregroundColor(MarkTheme.textPrimary)
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        #endif
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .padding(.trailing, narrow ? 0 : 6)
        .padding(.vertical, 6)
    }
}

// MARK: - Calendar & Reminders Widget (EventKit)

private struct NookCalendarHomeWidget: View {
    @Environment(\.isOnGlass) private var isOnGlass
    private var quiet: Color { isOnGlass && NotchGlass.edge != .top ? .white.opacity(0.75) : .gray }
    @ObservedObject private var cal = NotchCalendarManager.shared

    private var weekDates: [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        return (-2...8).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(cal.selectedDate.formatted(.dateTime.month(.abbreviated)).uppercased())
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                    Text(cal.selectedDate.formatted(.dateTime.year()))
                        .font(.system(size: 9))
                        .foregroundColor(.white.opacity(0.45))
                }
                .onTapGesture {
                    cal.selectedDate = Date()
                }
                .help(tr("Revenir à aujourd’hui"))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(weekDates, id: \.self) { day in
                            let calendar = Calendar.current
                            let isToday = calendar.isDateInToday(day)
                            let isSelected = calendar.isDate(day, inSameDayAs: cal.selectedDate)
                            Button {
                                cal.selectedDate = day
                            } label: {
                                VStack(spacing: 3) {
                                    Text(day.formatted(.dateTime.weekday(.abbreviated)).prefix(3))
                                        .font(.system(size: 8.5, weight: .medium))
                                        .foregroundColor(isSelected ? .white : quiet)
                                    ZStack {
                                        Circle()
                                            .fill(isToday ? Color(hex: "#F5F6F8") : .clear)
                                            .frame(width: 17, height: 17)
                                        Text("\(calendar.component(.day, from: day))")
                                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                            .foregroundColor(isToday ? Color(hex: "#0A0B0E") : (isSelected ? .white : quiet))
                                    }
                                }
                                .padding(.horizontal, 4)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isSelected ? Color.white.opacity(0.14) : Color.clear)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if !cal.eventsAuthorized && !cal.remindersAuthorized {
                HStack(spacing: 8) {
                    Image(systemName: "calendar")
                        .font(.system(size: 13))
                        .foregroundColor(quiet)
                    Text(tr("Autoriser Calendrier"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.8))
                    Spacer()
                    Button(tr("Activer")) {
                        Task {
                            _ = await cal.requestCalendarAccess()
                            _ = await cal.requestRemindersAccess()
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Color.white.opacity(0.14))
                    .foregroundColor(.white)
                    .clipShape(Capsule())
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            } else if cal.events.isEmpty {
                VStack(spacing: 2) {
                    Spacer(minLength: 0)
                    Text(String(localized: "nook.cal.empty"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.45))
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(cal.events.prefix(12)) { item in
                            HStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(Color.white.opacity(0.55))
                                    .frame(width: 2.5, height: 14)

                                Text(item.title)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(.white.opacity(0.92))
                                    .lineLimit(1)
                                    .truncationMode(.tail)

                                Spacer(minLength: 4)

                                Text(item.isAllDay ? tr("Journée") : item.startDate.formatted(date: .omitted, time: .shortened))
                                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                                    .foregroundColor(quiet)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.black)
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(0.07), lineWidth: 0.75))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.vertical, 4)
        .onAppear {
            cal.refreshEvents()
        }
    }
}
