import AppKit
import SwiftUI

// MARK: - Top Header Icon-Only SVG Navigation Tabs (Sliding Pill Capsule)

private enum NotchNavIconKind {
    case home
    case mixer
    case lock
    case clipboard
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
        }
        return path
    }
}

struct NotchHeaderIconTabs: View {
    @ObservedObject var state: AppState
    @ObservedObject private var cfg = FeatureConfigManager.shared
    @Namespace private var tabCapsuleNamespace

    private var visibleTabs: [IslandView] {
        IslandView.notchMainTabs.filter { $0 == .overview || cfg.isViewEnabled($0) }
    }

    private var normalizedActiveView: IslandView {
        state.view == .menuGrid ? .overview : state.view
    }

    private func iconKind(for view: IslandView) -> NotchNavIconKind {
        switch view {
        case .audioMixer: return .mixer
        case .keepass:    return .lock
        case .clipboard:  return .clipboard
        default:          return .home
        }
    }

    var body: some View {
        HStack(spacing: 0) {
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
                    NotchNavSVGShape(kind: iconKind(for: tab))
                        .fill(isSelected ? Color.white : Color.gray, style: FillStyle(eoFill: true))
                        .frame(width: 13.5, height: 13.5)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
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
    @ObservedObject var state: AppState
    @ObservedObject private var audio = AudioManager.shared
    @ObservedObject private var cfg = FeatureConfigManager.shared
    @ObservedObject private var media = NotchMediaCenter.shared
    @ObservedObject private var camera = NotchCameraManager.shared
    @ObservedObject private var replay = ReplayBufferManager.shared

    var body: some View {
        let showCamera = camera.isExpanded

        VStack(spacing: 5) {
            HStack(alignment: .top, spacing: 14) {
                NookMusicPlayerCard(
                    media: media.currentState,
                    isExpanded: state.mode == .expanded && (state.view == .overview || state.view == .menuGrid)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Group {
                    if showCamera {
                        NotchCameraMirrorCard()
                            .transition(.scale(scale: 0.92).combined(with: .opacity))
                    } else {
                        NookCalendarHomeWidget(compactWidth: false)
                            .transition(.opacity)
                    }
                }
                .frame(width: 215)
                .frame(maxHeight: .infinity)
            }
            .frame(height: 112)
            .animation(.spring(response: 0.36, dampingFraction: 0.8), value: showCamera)

            hardwareQuickStrip
                .frame(height: 24)
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            media.refreshAll()
        }
    }

    // MARK: - Monochrome Bottom Quick Controls (Volume left + Micro/Capture/Pipette/Clip/Rec right)

    private var hardwareQuickStrip: some View {
        let outDev = audio.defaultOutputDevice
        let outMuted = outDev?.isMuted ?? false
        let outPct = Int(round((outDev?.volume ?? 0) * 100))
        let micMuted = audio.defaultInputDevice?.isMuted ?? false

        return HStack(spacing: 6) {
            if cfg.isEnabled(.audio) {
                HStack(spacing: 5) {
                    Button { audio.toggleDefaultOutputMute() } label: {
                        Image(systemName: outMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 10))
                            .foregroundColor(outMuted ? Color(hex: "#F5F6F8") : Color(hex: "#9CA3AF"))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                    .help(outMuted ? "Réactiver le son" : "Couper le son")

                    if let outDev {
                        Slider(
                            value: Binding(
                                get: { Double(outDev.volume) },
                                set: { audio.setDeviceVolume(outDev, volume: Float($0)) }
                            ),
                            in: 0...1
                        )
                        .controlSize(.mini)
                        .frame(width: 92)
                        .tint(Color(hex: "#F5F6F8"))
                    }

                    Text(outMuted ? "MUTE" : "\(outPct)%")
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundColor(MarkTheme.textMuted)
                        .frame(width: 28, alignment: .leading)
                }
                .padding(.horizontal, 7)
                .frame(height: 22)
                .background(Color.black)
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
                .clipShape(Capsule())
            }

            Spacer(minLength: 4)

            if cfg.isEnabled(.audio) {
                Button { audio.toggleDefaultMicMute() } label: {
                    Image(systemName: micMuted ? "mic.slash.fill" : "mic.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(micMuted ? Color(hex: "#F5F6F8") : MarkTheme.textSecondary)
                        .frame(width: 22, height: 22)
                        .background(micMuted ? Color(hex: "#141416") : Color.black)
                        .overlay(Circle().strokeBorder(Color.white.opacity(micMuted ? 0.22 : 0.09), lineWidth: 0.75))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help(micMuted ? "Activer le micro" : "Couper le micro")
            }

            if cfg.isEnabled(.capture) {
                Button { ScreenshotOverlayManager.shared.startCapture() } label: {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(MarkTheme.textSecondary)
                        .frame(width: 22, height: 22)
                        .background(Color.black)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Capture d’écran")

                Button { QuickToolsManager.shared.pickScreenColor() } label: {
                    Image(systemName: "eyedropper.halffull")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(MarkTheme.textSecondary)
                        .frame(width: 22, height: 22)
                        .background(Color.black)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Pipette HEX")
            }

            if cfg.isEnabled(.replayClip) {
                Button { replay.saveClip() } label: {
                    Image(systemName: replay.isRecording ? "arrow.trianglehead.2.counterclockwise.rotate.90" : "film")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(replay.isRecording ? Color(hex: "#F5F6F8") : MarkTheme.textSecondary)
                        .frame(width: 22, height: 22)
                        .background(replay.isRecording ? Color(hex: "#141416") : Color.black)
                        .overlay(Circle().strokeBorder(Color.white.opacity(replay.isRecording ? 0.22 : 0.09), lineWidth: 0.75))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(replay.isSaving)
                .help("Sauver Replay Clip")

                Button { replay.toggleDirectRecording() } label: {
                    if replay.isDirectRecording {
                        HStack(spacing: 4) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 8.5, weight: .bold))
                            Text(replay.recordingElapsedText)
                                .font(.system(size: 9, weight: .bold).monospacedDigit())
                        }
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(Color(hex: "#F5F6F8"))
                        .foregroundColor(Color(hex: "#0A0B0E"))
                        .clipShape(Capsule())
                    } else {
                        Image(systemName: "record.circle")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(MarkTheme.textSecondary)
                            .frame(width: 22, height: 22)
                            .background(Color.black)
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
                            .clipShape(Circle())
                    }
                }
                .buttonStyle(.plain)
                .disabled(replay.isSaving)
                .help(replay.isDirectRecording ? "Arrêter l’enregistrement" : "Enregistrer l’écran (Rec)")
            }
        }
    }
}

// MARK: - Music Player Card (Artwork Glow + App Badge + Seek + Slots)

private struct NookMusicPlayerCard: View {
    let media: NotchMediaState
    let isExpanded: Bool

    var body: some View {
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
                        .frame(width: 82, height: 82)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
                        )
                        .scaleEffect(media.hasTrack && !media.isPlaying ? 0.88 : 1.0)
                        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: media.isPlaying)

                        if media.hasTrack, let bid = media.bundleIdentifier,
                           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                                .resizable()
                                .frame(width: 24, height: 24)
                                .offset(x: 5, y: 5)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            .frame(width: 86, height: 86)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(media.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(media.hasTrack ? MarkTheme.textPrimary : MarkTheme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Text(media.subtitle.isEmpty ? media.sourceName : media.subtitle)
                            .font(.system(size: 10.5))
                            .foregroundColor(Color(white: 0.62))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer(minLength: 4)

                    if media.hasTrack {
                        NookMusicBarsView(
                            isPlaying: media.isPlaying && isExpanded,
                            tint: media.isPlaying ? media.effectiveTint : Color.gray
                        )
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

                    HStack(spacing: 14) {
                        if media.supportsShuffleRepeat {
                            NowPlayingIconButton(icon: "shuffle", size: 10, tint: media.shuffling ? .white : .gray, help: "Aléatoire") {
                                media.onToggleShuffle?()
                            }
                        }
                        Spacer(minLength: 0)
                        NowPlayingIconButton(icon: "backward.fill", size: 12.5, tint: .white.opacity(0.9), help: "Précédent") {
                            media.onPrevious()
                        }
                        NowPlayingIconButton(icon: media.isPlaying ? "pause.fill" : "play.fill", size: 16, tint: .white, help: media.isPlaying ? "Pause" : "Lecture") {
                            media.onPlayPause()
                        }
                        NowPlayingIconButton(icon: "forward.fill", size: 12.5, tint: .white.opacity(0.9), help: "Suivant") {
                            media.onNext()
                        }
                        Spacer(minLength: 0)
                        if media.supportsShuffleRepeat {
                            NowPlayingIconButton(icon: "repeat", size: 10, tint: media.repeating ? .white : .gray, help: "Répéter") {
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
                            Label("Musique", systemImage: "music.note")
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
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
    }
}

// MARK: - Calendar & Reminders Widget (EventKit)

private struct NookCalendarHomeWidget: View {
    let compactWidth: Bool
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
                .help("Revenir à aujourd’hui")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: compactWidth ? 3 : 4) {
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
                                        .foregroundColor(isSelected ? .white : .gray)
                                    ZStack {
                                        Circle()
                                            .fill(isToday ? Color(hex: "#F5F6F8") : .clear)
                                            .frame(width: 17, height: 17)
                                        Text("\(calendar.component(.day, from: day))")
                                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                            .foregroundColor(isToday ? Color(hex: "#0A0B0E") : (isSelected ? .white : .gray))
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
                        .foregroundColor(.gray)
                    Text("Autoriser Calendrier")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.8))
                    Spacer()
                    Button("Activer") {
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
                    Text("Aucun événement")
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

                                Text(item.isAllDay ? "Journée" : item.startDate.formatted(date: .omitted, time: .shortened))
                                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                                    .foregroundColor(.gray)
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
