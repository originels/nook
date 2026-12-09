import SwiftUI

/// Accessible Express Notch Launcher:
/// 1-click hardware/capture shortcuts (Clip, Micro, Son, Screen, Pipette, Closed-Lid) + 4 quick-access tools + Hub launch.
struct MenuGridView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var clipboard = ClipboardManager.shared
    @ObservedObject private var audio = AudioManager.shared
    @ObservedObject private var sys = SystemMonitorManager.shared
    @ObservedObject private var cfg = FeatureConfigManager.shared
    @ObservedObject private var replay = ReplayBufferManager.shared
    @ObservedObject private var overlay = ScreenshotOverlayManager.shared
    @ObservedObject private var localAI = LocalLLMService.shared

    @State private var query = ""

    private struct ExpressTool: Identifiable {
        let id: String
        let icon: String
        let accent: String
        let title: String
        let subtitle: String
        let badge: String?
        let keywords: String
        let action: () -> Void
    }

    private func openView(_ view: IslandView) {
        if view == .prompt {
            #if !APPSTORE
            if state.promptContext == nil {
                state.promptContext = WindowContextCapture.captureActive(from: state.lastExternalApp)
            }
            #endif
        }
        state.lastActivity = .now
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            state.view = view
        }
    }

    private func openHub(_ page: HubPage? = nil) {
        NotificationCenter.default.post(name: .islandCollapse, object: nil)
        FlowHubController.shared.show(page)
    }

    private var expressTools: [ExpressTool] {
        var list: [ExpressTool] = []

        if cfg.isEnabled(.keepass) {
            list.append(ExpressTool(
                id: "keepass", icon: "lock.fill", accent: "#A78BFA",
                title: "Mots de passe",
                subtitle: "Copier ID / MDP · ⌘⇧K",
                badge: KeePassManager.shared.isUnlocked ? "OUVERT" : nil,
                keywords: "mots de passe identifiants password passkey 2fa"
            ) { openView(.keepass) })
        }

        if cfg.isEnabled(.clipboard) {
            list.append(ExpressTool(
                id: "clipboard", icon: "doc.on.clipboard", accent: "#38BDF8",
                title: "Presse-papier",
                subtitle: clipboard.isLocked ? "Verrouillé · ⌘⇧V" : "\(clipboard.history.count) · ⌘⇧V",
                badge: (!clipboard.isLocked && clipboard.lockEnabled) ? "OUVERT" : nil,
                keywords: "clipboard copier coller historique"
            ) { openView(.clipboard) })
        }

        return list
    }

    private var hubSearchDestinations: [ExpressTool] {
        var list: [ExpressTool] = []
        #if !APPSTORE
        list.append(ExpressTool(
            id: "hub-audio", icon: "slider.horizontal.3", accent: "#22C55E",
            title: "Audio Studio & EQ",
            subtitle: "Mixeur apps, Bluetooth, Égaliseur 10B",
            badge: "Hub",
            keywords: "audio eq egaliseur bluetooth mixeur sorties"
        ) { openHub(.markAudioMixer) })

        list.append(ExpressTool(
            id: "hub-notes", icon: "note.text", accent: "#F59E0B",
            title: "Bloc-notes & Appels",
            subtitle: "Notes Markdown & Transcriptions",
            badge: "Hub",
            keywords: "notes markdown appels transcription"
        ) { openHub(.markNotes) })

        list.append(ExpressTool(
            id: "hub-captures", icon: "film.stack.fill", accent: "#06B6D4",
            title: "Galerie Clips & Captures",
            subtitle: "Vidéos & screenshots enregistrés",
            badge: "Hub",
            keywords: "clips captures galerie video screen"
        ) { openHub(.captures) })

        list.append(ExpressTool(
            id: "hub-usage", icon: "gauge.with.dots.needle.67percent", accent: "#E879F9",
            title: "Usage & Quotas IA",
            subtitle: "Speedometers Antigravity, Claude, Codex, Coûts",
            badge: "Hub",
            keywords: "usage quotas consommation antigravity claude codex cursor speedometer"
        ) { openHub(.markAIUsage) })

        list.append(ExpressTool(
            id: "hub-translate", icon: "character.book.closed.fill", accent: "#F472B6",
            title: "Traduction Nook",
            subtitle: "Traducteur hors-ligne",
            badge: "Hub",
            keywords: "translate traduction langues"
        ) { openHub(.markTranslate) })

        list.append(ExpressTool(
            id: "hub-system", icon: "cpu", accent: "#8B5CF6",
            title: "Système & Cloud Dev",
            subtitle: "Batterie, Disque, Cloudflare, Vercel, SSH",
            badge: "Hub",
            keywords: "systeme batterie disque reseau cleaner cloudflare vercel ssh vpn github docker crypto"
        ) { openHub(.markCloudDev) })

        list.append(ExpressTool(
            id: "hub-phone", icon: "iphone", accent: "#60A5FA",
            title: "Téléphone & Mail",
            subtitle: "Android QR · Telegram · Mail",
            badge: "Hub",
            keywords: "telephone android iphone mail telegram whatsapp"
        ) { openHub(.phoneAndMail) })

        list.append(ExpressTool(
            id: "hub-mochis", icon: "person.2.fill", accent: "#A78BFA",
            title: "Agents & Galaxie",
            subtitle: "Agents, Espace & Mémoire 3D",
            badge: "Hub",
            keywords: "mochis agents chambre memoire galaxie 3d"
        ) { openHub(.mochisTeam) })
        #endif
        return list
    }

    private var matchingTools: [ExpressTool] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return expressTools }
        return (expressTools + hubSearchDestinations).filter { item in
            item.title.lowercased().contains(q)
                || item.subtitle.lowercased().contains(q)
                || item.keywords.contains(q)
        }
    }

    var body: some View {
        let isSearching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 7) {
            // Top bar: Search + Mark Hub launch
            HStack(spacing: 7) {
                MarkSearchBar(placeholder: "Action rapide ou page Hub…", text: $query)

                #if !APPSTORE
                Button(action: { openHub(nil) }) {
                    HStack(spacing: 4) {
                        Text("Hub")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(HubTheme.onAccent)
                    .padding(.horizontal, 10)
                    .frame(height: 29)
                    .background(HubTheme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: MarkTheme.radiusControl, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Ouvrir l’application complète Nook Hub")
                #endif
            }

            if !isSearching {
                hardwareShortcutsSection
            }

            // Express Quick Access Cards (3 compact tiles on one clean row when idle, 2-col grid on search)
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 7),
                    count: isSearching ? 2 : max(1, min(3, matchingTools.count))
                ),
                spacing: 7
            ) {
                ForEach(Array(matchingTools.prefix(isSearching ? 6 : 3))) { item in
                    ExpressCardTile(
                        icon: item.icon,
                        accent: item.accent,
                        title: item.title,
                        subtitle: item.subtitle,
                        badge: item.badge,
                        action: item.action
                    )
                }
            }

            Spacer(minLength: 0)

            // Bottom utility links (clean & reachable)
            HStack(spacing: 10) {
                Spacer()

                Button(action: { NotificationCenter.default.post(name: .openSetupConfigurator, object: nil) }) {
                    Label("Modules", systemImage: "square.grid.2x2")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(MarkTheme.accent)
                }
                .buttonStyle(.plain)

                Button(action: { NotificationCenter.default.post(name: .openFullSettings, object: nil) }) {
                    Label("Réglages", systemImage: "gearshape")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(MarkTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - 1-Click Hardware & Capture Shortcuts

    private var hardwareShortcutsSection: some View {
        let micMuted = audio.defaultInputDevice?.isMuted ?? false
        let outDev = audio.defaultOutputDevice
        let outMuted = outDev?.isMuted ?? false
        let outPct = Int(round((outDev?.volume ?? 0) * 100))

        return VStack(spacing: 6) {
            // 6 compact 1-click toggle/action buttons (NVIDIA Replay, OBS Record, Mic, Screen, Pipette, Closed-Lid)
            HStack(spacing: 6) {
                if cfg.isEnabled(.replayClip) {
                    HardwareActionButton(
                        icon: replay.isRecording ? "arrow.trianglehead.2.counterclockwise.rotate.90" : "sparkles",
                        label: "Clip -\(ReplayBufferManager.formattedDuration(replay.bufferSeconds))",
                        accent: "#06B6D4",
                        isActive: replay.isRecording,
                        isAudioMuted: !replay.clipAudioEnabled
                    ) {
                        replay.saveClip()
                    }
                    .help("Sauver un Clip -\(ReplayBufferManager.formattedDuration(replay.bufferSeconds))\(replay.clipAudioEnabled ? " (avec son)" : " (sans son)")")

                    HardwareActionButton(
                        icon: replay.isDirectRecording ? "stop.fill" : "record.circle",
                        label: replay.isDirectRecording ? replay.recordingElapsedText : "Rec",
                        accent: "#EF4444",
                        isActive: replay.isDirectRecording,
                        isAudioMuted: !replay.recordAudioEnabled
                    ) {
                        replay.toggleDirectRecording()
                    }
                    .help("Enregistrement continu\(replay.recordAudioEnabled ? " (avec son)" : " (sans son)")")
                }

                if cfg.isEnabled(.audio) {
                    HardwareActionButton(
                        icon: micMuted ? "mic.slash.fill" : "mic.fill",
                        label: micMuted ? "Coupé" : "Micro",
                        accent: micMuted ? "#EF4444" : "#22C55E",
                        isActive: !micMuted
                    ) {
                        audio.toggleDefaultMicMute()
                    }
                }

                if cfg.isEnabled(.capture) {
                    HardwareActionButton(
                        icon: "camera.viewfinder",
                        label: overlay.countdownSeconds > 0 ? "Screen \(overlay.countdownSeconds)s" : "Screen",
                        accent: "#F97316",
                        isActive: overlay.isPreparingOrCapturing
                    ) {
                        ScreenshotOverlayManager.shared.startCapture()
                    }
                    .help("Capture d’écran (\(overlay.defaultScope.rawValue)\(overlay.countdownSeconds > 0 ? ", compte à rebours \(overlay.countdownSeconds)s" : "")) — ferme d’abord l’encoche")

                    HardwareActionButton(
                        icon: "eyedropper.halffull",
                        label: "Pipette",
                        accent: "#38BDF8",
                        isActive: false
                    ) {
                        QuickToolsManager.shared.pickScreenColor()
                    }
                }

                HardwareActionButton(
                    icon: "laptopcomputer.slash",
                    label: sys.closedLidDisabledSleep ? "Capot ON" : "Capot",
                    accent: sys.closedLidDisabledSleep ? "#22C55E" : "#8E939C",
                    isActive: sys.closedLidDisabledSleep
                ) {
                    sys.toggleClosedLidKeepAwake()
                }
            }

            // Instant Audio Volume Control Bar (- / Slider / + / Mute)
            if cfg.isEnabled(.audio) {
                HStack(spacing: 8) {
                    Button(action: { audio.toggleDefaultOutputMute() }) {
                        Image(systemName: outMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(outMuted ? Color(hex: "#EF4444") : Color(hex: "#22C55E"))
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.07))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(outMuted ? "Réactiver le son" : "Couper le son")

                    Button(action: { audio.adjustDefaultOutputVolume(by: -0.1) }) {
                        Image(systemName: "minus")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(MarkTheme.textPrimary)
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.07))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Baisser le son")

                    if let outDev {
                        Slider(
                            value: Binding(
                                get: { Double(outDev.volume) },
                                set: { audio.setDeviceVolume(outDev, volume: Float($0)) }
                            ),
                            in: 0...1
                        )
                        .controlSize(.mini)
                        .tint(outMuted ? Color(hex: "#EF4444") : Color(hex: "#22C55E"))
                    } else {
                        Spacer()
                    }

                    Button(action: { audio.adjustDefaultOutputVolume(by: 0.1) }) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(MarkTheme.textPrimary)
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.07))
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Monter le son")

                    Text(outMuted ? "MUTE" : "\(outPct)%")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundColor(outMuted ? Color(hex: "#EF4444") : MarkTheme.textSecondary)
                        .frame(width: 36, alignment: .trailing)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(MarkTheme.cardSurface)
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(MarkTheme.hairline))
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
    }
}

private struct HardwareActionButton: View {
    let icon: String
    let label: String
    let accent: String
    let isActive: Bool
    var isAudioMuted: Bool = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 3) {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(isActive ? .white : Color(hex: accent))
                    Text(label)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(isActive ? .white : MarkTheme.textPrimary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)

                if isAudioMuted {
                    Image(systemName: "speaker.slash.fill")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundColor(Color(hex: "#F59E0B"))
                        .padding(3.5)
                }
            }
            .background(
                isActive
                    ? Color(hex: accent).opacity(0.28)
                    : (hovered ? MarkTheme.controlSurface : MarkTheme.cardSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isActive ? Color(hex: accent).opacity(0.65) : MarkTheme.hairline, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

private struct ExpressCardTile: View {
    let icon: String
    let accent: String
    let title: String
    let subtitle: String
    let badge: String?
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(Color(hex: accent))
                    .frame(width: 28, height: 28)
                    .background(Color(hex: accent).opacity(0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(MarkTheme.textPrimary)
                            .lineLimit(1)

                        if let badge {
                            Text(badge)
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundColor(Color(hex: accent))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color(hex: accent).opacity(0.18))
                                .clipShape(Capsule())
                        }
                    }

                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundColor(MarkTheme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isHovered ? MarkTheme.controlSurface : MarkTheme.cardSurface)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isHovered ? Color(hex: accent).opacity(0.45) : MarkTheme.hairline, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
