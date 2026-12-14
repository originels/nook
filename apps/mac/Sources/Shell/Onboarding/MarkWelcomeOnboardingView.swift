import AppKit
import ApplicationServices
import AVFoundation
import CoreBluetooth
import CoreGraphics
import SwiftUI

// MARK: - Shared Nook Permissions Checklist Engine

enum NookPermissionKind: String, CaseIterable, Identifiable {
    case accessibility
    case screenRecording
    case camera
    case microphone
    case calendar
    case bluetooth
    case musicAutomation

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .accessibility:   return "hand.raised.fill"
        case .screenRecording: return "rectangle.dashed.badge.record"
        case .camera:          return "web.camera"
        case .microphone:      return "mic.fill"
        case .calendar:        return "calendar"
        case .bluetooth:       return "dot.radiowaves.left.and.right"
        case .musicAutomation: return "music.note"
        }
    }

    var title: String {
        switch self {
        case .accessibility:   return tr("Accessibilité")
        case .screenRecording: return tr("Enregistrement d’écran")
        case .camera:          return tr("Caméra (Miroir)")
        case .microphone:      return "Microphone"
        case .calendar:        return tr("Calendrier & Rappels")
        case .bluetooth:       return "Bluetooth"
        case .musicAutomation: return tr("Automatisation Musique & Spotify")
        }
    }

    var subtitle: String {
        switch self {
        case .accessibility:   return tr("Détection des onglets IA, collage rapide ⌘V et Auto-Type mots de passe")
        case .screenRecording: return tr("Captures d’écran, OCR, Clips Replay et détection de partage d’écran")
        case .camera:          return tr("Aperçu miroir caméra instantané dans l’encoche")
        case .microphone:      return tr("Indicateur micro, mixeur audio par app et dictée vocale")
        case .calendar:        return tr("Événements et rappels du jour affichés dans l’Accueil")
        case .bluetooth:       return tr("Connexion rapide aux casques et périphériques audio appairés")
        case .musicAutomation: return tr("Pochettes haute résolution et commandes lecture Musique / Spotify")
        }
    }

    var systemPreferencesAnchor: String {
        switch self {
        case .accessibility:   return "Privacy_Accessibility"
        case .screenRecording: return "Privacy_ScreenCapture"
        case .camera:          return "Privacy_Camera"
        case .microphone:      return "Privacy_Microphone"
        case .calendar:        return "Privacy_Calendars"
        case .bluetooth:       return "Privacy_Bluetooth"
        case .musicAutomation: return "Privacy_Automation"
        }
    }
}

@MainActor
final class NookPermissionsCenter: ObservableObject {
    @Published private(set) var states: [NookPermissionKind: Bool] = [:]

    private var timer: Timer?
    private var activeObserver: NSObjectProtocol?

    var grantedCount: Int {
        NookPermissionKind.allCases.filter { isGranted($0) }.count
    }

    var totalCount: Int { NookPermissionKind.allCases.count }

    func isGranted(_ kind: NookPermissionKind) -> Bool {
        states[kind] ?? false
    }

    func startObserving() {
        refresh()
        timer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t

        if activeObserver == nil {
            activeObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.refresh()
                }
            }
        }
    }

    func stopObserving() {
        timer?.invalidate()
        timer = nil
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
            self.activeObserver = nil
        }
    }

    func refresh() {
        let calendar = NotchCalendarManager.shared
        calendar.syncAuthStatus()

        let ud = UserDefaults.standard
        states = [
            .accessibility:   AXIsProcessTrusted(),
            .screenRecording: CGPreflightScreenCaptureAccess(),
            .camera:          AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
            .microphone:      AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            .calendar:        calendar.eventsAuthorized && calendar.remindersAuthorized,
            .bluetooth:       CBManager.authorization == .allowedAlways,
            .musicAutomation: ud.bool(forKey: "coucou.musicAutomationGranted")
                || ud.bool(forKey: "coucou.spotifyAutomationGranted")
        ]
    }

    func request(_ kind: NookPermissionKind) {
        switch kind {
        case .accessibility:
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            let trusted = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            if !trusted { openSystemSettings(anchor: kind.systemPreferencesAnchor) }
            refresh()

        case .screenRecording:
            if !CGPreflightScreenCaptureAccess() {
                let ok = CGRequestScreenCaptureAccess()
                if !ok { openSystemSettings(anchor: kind.systemPreferencesAnchor) }
            }
            refresh()

        case .camera:
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            if status == .notDetermined {
                Task {
                    _ = await NotchCameraManager.shared.requestCameraAccess()
                    self.refresh()
                }
            } else {
                openSystemSettings(anchor: kind.systemPreferencesAnchor)
            }

        case .microphone:
            let status = AVCaptureDevice.authorizationStatus(for: .audio)
            if status == .notDetermined {
                Task {
                    _ = await AVCaptureDevice.requestAccess(for: .audio)
                    self.refresh()
                }
            } else {
                openSystemSettings(anchor: kind.systemPreferencesAnchor)
            }

        case .calendar:
            Task {
                _ = await NotchCalendarManager.shared.requestCalendarAccess()
                _ = await NotchCalendarManager.shared.requestRemindersAccess()
                self.refresh()
                if !(self.isGranted(.calendar)) {
                    self.openSystemSettings(anchor: kind.systemPreferencesAnchor)
                }
            }

        case .bluetooth:
            AudioManager.shared.refreshBluetoothDevices()
            if CBManager.authorization != .allowedAlways && CBManager.authorization != .notDetermined {
                openSystemSettings(anchor: kind.systemPreferencesAnchor)
            }
            refresh()

        case .musicAutomation:
            let musicRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty
            let spotifyRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty
            if musicRunning {
                var err: NSDictionary?
                if NSAppleScript(source: #"tell application id "com.apple.Music" to return name"#)?.executeAndReturnError(&err) != nil {
                    UserDefaults.standard.set(true, forKey: "coucou.musicAutomationGranted")
                    AppState.shared.musicAutomationDenied = false
                    refresh()
                    return
                }
            }
            if spotifyRunning {
                var err: NSDictionary?
                if NSAppleScript(source: #"tell application id "com.spotify.client" to return name"#)?.executeAndReturnError(&err) != nil {
                    UserDefaults.standard.set(true, forKey: "coucou.spotifyAutomationGranted")
                    refresh()
                    return
                }
            }
            openSystemSettings(anchor: kind.systemPreferencesAnchor)
        }
    }

    func openSystemSettings(anchor: String = "Privacy") {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Unified Hub Installation & Permissions Page

#if !APPSTORE

struct HubPermissionsSetupPage: View {
    @ObservedObject var router: HubRouter
    @ObservedObject private var cfg = FeatureConfigManager.shared
    @StateObject private var perms = NookPermissionsCenter()
    @State private var helloProgress: CGFloat = 0

    var body: some View {
        let readyCount = perms.grantedCount
        let totalCount = perms.totalCount
        let progress = totalCount > 0 ? Double(readyCount) / Double(totalCount) : 0
        let firstLaunch = !cfg.hasCompletedSetup

        HubPageScaffold(
            title: firstLaunch ? tr("Bienvenue dans Nook") : tr("Installation & Autorisations"),
            subtitle: tr("Coche et autorise les accès macOS utiles à Nook et personnalise %1$@.", cfg.displayAvatarName)
        ) {
            // 1. Live Closed Notch Preview + Companion Name + Progress
            HubCard(padding: 16) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 16) {
                        // Visual Notch preview (Mark left, Nook right)
                        ZStack {
                            NookNotchShape(topCornerRadius: 6, bottomCornerRadius: 14)
                                .fill(Color.black)
                                .frame(width: 196, height: 34)
                                .overlay(
                                    NookNotchShape(topCornerRadius: 6, bottomCornerRadius: 14)
                                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                                )
                            HStack(spacing: 12) {
                                HStack(spacing: 6) {
                                    MarkMochiAvatar(size: 16, viewOverride: .overview)
                                    Text(cfg.displayAvatarName)
                                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                        .foregroundColor(.white)
                                }
                                .frame(width: 68, alignment: .trailing)

                                Color.white.opacity(0.10)
                                    .frame(width: 18, height: 10)
                                    .clipShape(Capsule())

                                Text("Nook")
                                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                    .foregroundColor(.white)
                                    .frame(width: 68, alignment: .leading)
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(tr("Nook est prêt à s’installer"))
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(HubTheme.text)
                                Text(tr("%1$@ / %2$@ cochées", readyCount, totalCount))
                                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                    .foregroundColor(readyCount == totalCount ? Color(hex: "#34D399") : HubTheme.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(Color.white.opacity(0.07))
                                    .clipShape(Capsule())
                            }
                            Text(tr("Cliquez sur « Autoriser » ou cochez chaque ligne pour activer les fonctions voulues. Tout reste modifiable à tout moment depuis ce menu."))
                                .font(.system(size: 11.5))
                                .foregroundColor(HubTheme.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 8)

                        HelloCursiveShape()
                            .trim(from: 0, to: helloProgress)
                            .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round))
                            .frame(width: 92, height: 34)
                    }

                    // Progress bar
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.08))
                            Capsule()
                                .fill(readyCount == totalCount ? Color(hex: "#34D399") : Color.white)
                                .frame(width: max(6, geo.size.width * progress))
                                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: progress)
                        }
                    }
                    .frame(height: 5)

                    HubDivider()

                    HStack(spacing: 10) {
                        Text(tr("Nom du compagnon :"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(HubTheme.text)
                        HubField(placeholder: "Mark", text: $cfg.avatarName)
                            .frame(width: 150)
                        if cfg.displayAvatarName != "Mark" {
                            Button("Mark") {
                                cfg.avatarName = "Mark"
                            }
                            .buttonStyle(HubButtonStyle())
                        }
                        Spacer()
                        Button {
                            perms.refresh()
                        } label: {
                            Label(tr("Actualiser"), systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(HubButtonStyle())

                        Button(tr("Réglages Confidentialité…")) {
                            perms.openSystemSettings()
                        }
                        .buttonStyle(HubButtonStyle())
                    }
                }
            }

            // 2. Permissions Checklist Card
            HubLabel(tr("Autorisations macOS à cocher"))
            HubCard(padding: 14) {
                VStack(spacing: 8) {
                    ForEach(Array(NookPermissionKind.allCases.enumerated()), id: \.element.id) { idx, kind in
                        if idx > 0 { HubDivider() }
                        permissionRow(kind)
                    }
                }
            }

            // 3. Modules & Complete Setup Bar
            HubCard(padding: 14) {
                HStack(spacing: 10) {
                    Button {
                        router.page = .modules
                    } label: {
                        Label(tr("Choisir les modules (%1$@/%2$@)", cfg.enabledModules.count, MarkModule.allCases.count), systemImage: "square.grid.2x2")
                    }
                    .buttonStyle(HubButtonStyle())

                    Spacer()

                    Button {
                        cfg.hasCompletedSetup = true
                        UserDefaults.standard.set(true, forKey: OnboardingCenter.doneKey)
                        router.page = .dictation
                        NotificationCenter.default.post(name: .hookExpand, object: IslandView.overview)
                    } label: {
                        Text(firstLaunch ? tr("Terminer l’installation & Ouvrir Nook") : tr("Terminer & Retour à l’Accueil"))
                    }
                    .buttonStyle(HubButtonStyle(primary: true))
                }
            }
        }
        .onAppear {
            perms.startObserving()
            helloProgress = 0
            withAnimation(.easeInOut(duration: 1.5).delay(0.1)) {
                helloProgress = 1
            }
        }
        .onDisappear {
            perms.stopObserving()
        }
    }

    private func permissionRow(_ kind: NookPermissionKind) -> some View {
        let granted = perms.isGranted(kind)

        return HStack(spacing: 12) {
            Button {
                perms.request(kind)
            } label: {
                Image(systemName: granted ? "checkmark.square.fill" : "square")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(granted ? Color(hex: "#34D399") : HubTheme.muted)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)

            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(granted ? 0.12 : 0.05))
                    .frame(width: 32, height: 32)
                Image(systemName: kind.icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(granted ? Color(hex: "#34D399") : HubTheme.text)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(HubTheme.text)
                Text(kind.subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(HubTheme.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if granted {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                    Text(tr("Autorisé"))
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Color(hex: "#34D399"))
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(Color(hex: "#34D399").opacity(0.12))
                .clipShape(Capsule())
            } else {
                HStack(spacing: 6) {
                    Button(tr("Réglages…")) {
                        perms.openSystemSettings(anchor: kind.systemPreferencesAnchor)
                    }
                    .buttonStyle(HubButtonStyle())

                    Button(tr("Autoriser")) {
                        perms.request(kind)
                    }
                    .buttonStyle(HubButtonStyle(primary: true))
                }
            }
        }
        .padding(.vertical, 3)
    }
}

#endif

// MARK: - Welcome Controller (routes directly to Hub setup/permissions page)

@MainActor
final class MarkWelcomeController: NSObject, NSWindowDelegate {
    static let shared = MarkWelcomeController()

    private var window: NSWindow?

    func show() {
        #if !APPSTORE
        FlowHubController.shared.show(.setupPermissions)
        #else
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let size = NSSize(width: 440, height: 610)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = tr("Bienvenue dans Nook")
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovableByWindowBackground = true
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = .black
        win.isReleasedWhenClosed = false
        win.delegate = self

        let root = MarkWelcomeOnboardingView(onFinish: { [weak self] openNotch in
            FeatureConfigManager.shared.hasCompletedSetup = true
            self?.closeWindow()
            if openNotch {
                NotificationCenter.default.post(name: .hookExpand, object: IslandView.overview)
            }
        })
        win.contentView = NSHostingView(rootView: root)
        win.center()
        window = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        #endif
    }

    private func closeWindow() {
        let win = window
        window = nil
        win?.delegate = nil
        win?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        window = nil
    }
}

// MARK: - Animated Apple-Style Cursive "Hello" Stroke Shape

private struct HelloCursiveShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 240.0
        let sy = rect.height / 86.0
        let scale = min(sx, sy)
        let ox = rect.midX - 120.0 * scale
        let oy = rect.midY - 43.0 * scale

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * scale, y: oy + y * scale)
        }

        var p = Path()

        // Cursive H
        p.move(to: pt(24, 66))
        p.addCurve(to: pt(42, 16), control1: pt(30, 48), control2: pt(36, 28))
        p.addCurve(to: pt(22, 66), control1: pt(38, 12), control2: pt(26, 40))

        p.move(to: pt(58, 14))
        p.addCurve(to: pt(46, 66), control1: pt(56, 30), control2: pt(50, 50))
        p.addCurve(to: pt(76, 42), control1: pt(48, 52), control2: pt(62, 42))

        // e + l + l + o
        p.addCurve(to: pt(92, 42), control1: pt(82, 34), control2: pt(96, 34))
        p.addCurve(to: pt(76, 56), control1: pt(88, 50), control2: pt(78, 52))
        p.addCurve(to: pt(98, 63), control1: pt(75, 65), control2: pt(88, 66))

        p.addCurve(to: pt(124, 14), control1: pt(108, 52), control2: pt(128, 28))
        p.addCurve(to: pt(110, 62), control1: pt(118, 10), control2: pt(108, 42))
        p.addCurve(to: pt(126, 64), control1: pt(112, 67), control2: pt(120, 67))

        p.addCurve(to: pt(152, 14), control1: pt(136, 52), control2: pt(156, 28))
        p.addCurve(to: pt(138, 62), control1: pt(146, 10), control2: pt(136, 42))
        p.addCurve(to: pt(160, 60), control1: pt(140, 67), control2: pt(152, 66))

        p.addCurve(to: pt(186, 42), control1: pt(168, 46), control2: pt(178, 38))
        p.addCurve(to: pt(166, 60), control1: pt(194, 48), control2: pt(182, 68))
        p.addCurve(to: pt(182, 40), control1: pt(160, 52), control2: pt(170, 38))
        p.addCurve(to: pt(204, 48), control1: pt(186, 48), control2: pt(196, 54))

        // Crossbar
        p.move(to: pt(20, 44))
        p.addCurve(to: pt(64, 38), control1: pt(34, 42), control2: pt(48, 39))

        return p
    }
}

// MARK: - Standalone Fallback Onboarding View (App Store target)

struct MarkWelcomeOnboardingView: View {
    let onFinish: (Bool) -> Void

    @StateObject private var perms = NookPermissionsCenter()
    @ObservedObject private var cfg = FeatureConfigManager.shared
    @State private var helloProgress: CGFloat = 0

    var body: some View {
        VStack(spacing: 14) {
            HelloCursiveShape()
                .trim(from: 0, to: helloProgress)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .frame(width: 210, height: 78)
                .padding(.top, 8)

            Text(tr("Bienvenue sur Nook"))
                .font(.system(size: 21, weight: .bold, design: .rounded))
                .foregroundColor(.white)

            HStack(spacing: 8) {
                Text(tr("Compagnon :"))
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(white: 0.6))
                TextField("Mark", text: $cfg.avatarName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 130)
            }

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(NookPermissionKind.allCases) { kind in
                        let granted = perms.isGranted(kind)
                        HStack(spacing: 10) {
                            Image(systemName: granted ? "checkmark.square.fill" : "square")
                                .foregroundColor(granted ? Color(hex: "#34D399") : Color(white: 0.45))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(kind.title).font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                                Text(kind.subtitle).font(.system(size: 10)).foregroundColor(Color(white: 0.58)).lineLimit(1)
                            }
                            Spacer()
                            if granted {
                                Text(tr("Autorisé")).font(.system(size: 10.5, weight: .semibold)).foregroundColor(Color(hex: "#34D399"))
                            } else {
                                Button(tr("Autoriser")) { perms.request(kind) }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                            }
                        }
                        .padding(9)
                        .background(Color.white.opacity(0.05))
                        .cornerRadius(9)
                    }
                }
            }

            Button {
                onFinish(true)
            } label: {
                Text(tr("Terminer & Ouvrir Nook"))
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(Color.white)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(20)
        .background(Color.black)
        .onAppear {
            perms.startObserving()
            withAnimation(.easeInOut(duration: 1.5)) { helloProgress = 1 }
        }
        .onDisappear { perms.stopObserving() }
    }
}
