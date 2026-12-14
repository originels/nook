#if !APPSTORE
import AppKit
import SwiftUI

/// Mark Hub Accueil: pure monochrome OLED workspace overview aligned with Passwords & Clipboard density.
/// Replaces the legacy dictation landing view cleanly while keeping deep links to `.dictation` functional.
struct HubHomePage: View {
    @ObservedObject var router: HubRouter
    @ObservedObject private var clipManager = ClipboardManager.shared
    @ObservedObject private var keepass = KeePassManager.shared
    @ObservedObject private var audio = AudioManager.shared
    @ObservedObject private var replay = ReplayBufferManager.shared
    @ObservedObject private var history = CaptureHistory.shared
    @ObservedObject private var touchBar = NookTouchBar.shared
    @State private var copiedClipId: UUID? = nil

    private var greeting: String {
        if let name = resolveUserFirstName() {
            return String(format: String(localized: "hub.hello %@"), name)
        }
        return String(localized: "hub.hello")
    }

    var body: some View {
        HubPageScaffold(
            title: greeting,
            subtitle: tr("Mots de passe, Presse-papier, Audio Studio, Captures et Nook IA.")
        ) {
            HStack(spacing: 8) {
                Button {
                    router.page = .vaultKeePass
                } label: {
                    Label(tr("Mots de passe"), systemImage: "lock.fill")
                }
                .buttonStyle(HubButtonStyle(primary: true))

                Button {
                    ScreenshotOverlayManager.shared.startCapture()
                } label: {
                    Label("Capture", systemImage: "camera.viewfinder")
                }
                .buttonStyle(HubButtonStyle())
            }
        } content: {
            if touchBar.isOffered {
                HubCard {
                    HubRow(title: tr("Ton Mac a une Touch Bar"), detail: tr("Choisis ce que Nook y affiche : musique, usage des IA, volume, tes apps…")) {
                        HStack(spacing: 8) {
                            Button(tr("Plus tard")) { withAnimation { touchBar.offerSeen() } }.buttonStyle(HubButtonStyle())
                            Button(tr("Personnaliser")) { router.page = .touchBar }.buttonStyle(HubButtonStyle(primary: true))
                        }
                    }
                }
            }
            HubQuickActionsBar(router: router)

            HStack(alignment: .top, spacing: 12) {
                recentClipboardCard
                    .frame(maxWidth: .infinity, alignment: .topLeading)

                VStack(spacing: 10) {
                    vaultStatusCard
                    audioAndCaptureCard
                }
                .frame(width: 280)
            }
        }
        .onAppear {
            clipManager.refreshAuthAvailability()
            if !keepass.isRuntimeReady { keepass.bootstrapRuntime() }
            history.reload()
        }
    }

    static func dayTitle(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return String(localized: "hub.today") }
        if calendar.isDateInYesterday(date) { return String(localized: "hub.yesterday") }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    // MARK: - Dense 1-Line Recent Clipboard Card

    private var recentClipboardCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HubLabel(tr("Presse-papier récent"))
                Spacer()
                Button(tr("Tout voir →")) {
                    router.page = .markClipboard
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(HubTheme.secondary)
            }

            if clipManager.isLocked {
                HubCard(padding: 16) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(Color.white.opacity(0.06))
                                .frame(width: 34, height: 34)
                            Image(systemName: clipManager.biometricAvailable ? "touchid" : "lock.fill")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(HubTheme.text)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("Presse-papier verrouillé"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(HubTheme.text)
                            Text(tr("Touch ID ou mot de passe · %1$@", clipManager.autoLockLabel))
                                .font(.system(size: 11))
                                .foregroundColor(HubTheme.muted)
                        }
                        Spacer()
                        Button(tr("Déverrouiller")) {
                            clipManager.unlockWithSystemAuth()
                        }
                        .buttonStyle(HubButtonStyle(primary: true))
                        .disabled(clipManager.isAuthenticating)
                    }
                }
            } else if clipManager.history.isEmpty {
                HubCard {
                    HubEmptyState(text: tr("Copiez un texte, un lien ou une image (⌘C)."))
                }
            } else {
                HubCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(clipManager.history.prefix(8).enumerated()), id: \.element.id) { idx, item in
                            if idx > 0 { HubDivider() }
                            compactClipRow(item)
                        }
                    }
                }
            }
        }
    }

    private func compactClipRow(_ item: ClipboardItem) -> some View {
        let singleLine = item.displaySummary
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .frame(width: 24, height: 24)
                .overlay(
                    Image(systemName: item.kind.icon)
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(hex: "#D1D5DB"))
                )

            Text(singleLine.isEmpty ? item.displaySummary : singleLine)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(HubTheme.text)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 6)

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9))
                    .foregroundColor(Color(hex: "#D1D5DB"))
            }

            if let app = item.sourceAppName, !app.isEmpty {
                Text(app)
                    .font(.system(size: 10.5))
                    .foregroundColor(HubTheme.muted)
                    .lineLimit(1)
            }

            Button(copiedClipId == item.id ? tr("Copié ✓") : tr("Copier")) {
                clipManager.copyToPasteboard(item)
                copiedClipId = item.id
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    if copiedClipId == item.id { copiedClipId = nil }
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(copiedClipId == item.id ? Color(hex: "#0A0B0E") : HubTheme.text)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(copiedClipId == item.id ? Color(hex: "#F5F6F8") : Color.white.opacity(0.07))
            .clipShape(Capsule())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    // MARK: - Right Summary Cards (Monochrome OLED)

    private var vaultStatusCard: some View {
        HubCard(padding: 12) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 28, height: 28)
                    .overlay(
                        Image(systemName: keepass.isUnlocked ? "lock.open.fill" : "lock.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(HubTheme.text)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Mots de passe"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(HubTheme.text)
                    Text(
                        keepass.isUnlocked
                            ? "\(keepass.entries.filter { !$0.isTrashed }.count) \(tr("identifiants")) · \(keepass.entries.filter { !$0.isTrashed && $0.isPasskey }.count) passkeys"
                            : (keepass.hasConfiguredVault ? tr("Coffre verrouillé") : tr("Aucun coffre configuré"))
                    )
                    .font(.system(size: 11))
                    .foregroundColor(HubTheme.secondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            HubDivider()

            HStack(spacing: 8) {
                Button(keepass.isUnlocked ? tr("Ouvrir le coffre") : tr("Déverrouiller")) {
                    router.page = .vaultKeePass
                }
                .buttonStyle(HubButtonStyle(primary: true))

                if keepass.isUnlocked {
                    Button(tr("Verrouiller")) {
                        keepass.lock()
                    }
                    .buttonStyle(HubButtonStyle())
                }
            }
        }
    }

    private var audioAndCaptureCard: some View {
        HubCard(padding: 12) {
            HubRow(
                title: "Audio Studio",
                detail: audio.defaultOutputDevice?.name ?? tr("Sortie système")
            ) {
                Button(tr("Ouvrir")) {
                    router.page = .markAudioMixer
                }
                .buttonStyle(HubButtonStyle())
            }

            HubDivider()

            HubRow(
                title: tr("Captures & Vidéo"),
                detail: "\(history.items.count) captures · \(replay.savedClips.count) clips"
            ) {
                Button(replay.isDirectRecording ? "Stop" : tr("Ouvrir")) {
                    if replay.isDirectRecording { replay.toggleDirectRecording() }
                    else { router.page = .captures }
                }
                .buttonStyle(HubButtonStyle(primary: replay.isDirectRecording))
            }
        }
    }
}

private struct HubQuickActionsBar: View {
    @ObservedObject var router: HubRouter
    @ObservedObject private var replay = ReplayBufferManager.shared

    var body: some View {
        HStack(spacing: 8) {
            quickButton(
                title: tr("Mots de passe"),
                subtitle: tr("Identifiants, Passkeys & 2FA"),
                symbol: "lock.fill"
            ) {
                router.page = .vaultKeePass
            }

            quickButton(
                title: tr("Presse-papier"),
                subtitle: tr("Historique & Notes"),
                symbol: "doc.on.clipboard"
            ) {
                router.page = .markClipboard
            }

            quickButton(
                title: "Audio Studio",
                subtitle: tr("Mixeur, Bluetooth & EQ"),
                symbol: "slider.horizontal.3"
            ) {
                router.page = .markAudioMixer
            }

            quickButton(
                title: replay.isDirectRecording ? tr("Arrêter Rec") : tr("Enregistrer Clip"),
                subtitle: replay.isDirectRecording ? tr("Capture vidéo active") : tr("Vidéo instantanée 1 clic"),
                symbol: replay.isDirectRecording ? "stop.circle.fill" : "record.circle"
            ) {
                replay.toggleDirectRecording()
            }

            quickButton(
                title: tr("Nook IA"),
                subtitle: tr("Chat, Traduction & Quotas"),
                symbol: "sparkles"
            ) {
                router.page = .markChatAI
            }
        }
    }

    private func quickButton(title: String, subtitle: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.white.opacity(0.07))
                    .frame(width: 26, height: 26)
                    .overlay(
                        Image(systemName: symbol)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(HubTheme.text)
                    )

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(HubTheme.text)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundColor(HubTheme.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
#endif
