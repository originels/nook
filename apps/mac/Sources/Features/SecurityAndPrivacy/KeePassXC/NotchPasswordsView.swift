import AppKit
import SwiftUI

enum PasswordFilter: Hashable {
    case all
    case totp
    case passkeys
    case sites

    var label: String {
        switch self {
        case .all:      return tr("Tout")
        case .totp:     return "2FA"
        case .passkeys: return "Passkeys"
        case .sites:    return "Sites"
        }
    }
}

/// Dense Clipboard-aligned Notch view for Passwords & Passkeys:
/// single-row toolbar (Search + Filter Menu + Lock + Hub), scannable 1-line rows,
/// hover/selection quick-copy pills (2FA / Identifiant / Mot de passe / Menu), and keyboard shortcuts (↑↓, ↩, ⌘1-9).
struct NotchPasswordsView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var manager = KeePassManager.shared

    @State private var searchText = ""
    @State private var filter: PasswordFilter = .all
    @State private var selectedUuid: String? = nil
    @State private var unlockPassword = ""
    @State private var showPasswordFallback = false
    @State private var copiedTag: String? = nil
    @State private var selectedPasskeyUuid = ""
    @State private var pairingName = ""
    @State private var keyMonitor: Any? = nil
    @FocusState private var searchFocused: Bool
    @Environment(\.notchSize) private var notchSize
    private var narrow: Bool { notchSize != .large }

    private static let filterChoices: [PasswordFilter] = [.all, .totp, .passkeys, .sites]
    private static let quickDigitKeyCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
    private static let azertyTopRowChars: [String] = ["&", "é", "\"", "'", "(", "-", "è", "_", "ç"]

    private var autoLockLabel: String {
        manager.autoLockMinutes == 0 ? tr("Jamais") : "\(manager.autoLockMinutes) min"
    }

    private var activeEntries: [KeePassEntry] {
        manager.entries.filter { !$0.isTrashed }
    }

    private var filteredEntries: [KeePassEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return activeEntries.filter { entry in
            switch filter {
            case .all:
                break
            case .totp:
                let hasOtp = !(entry.otpUri ?? "").isEmpty || !(entry.totpCode ?? "").isEmpty
                if !hasOtp { return false }
            case .passkeys:
                if !entry.isPasskey { return false }
            case .sites:
                if entry.hostDisplay.isEmpty { return false }
            }

            if !q.isEmpty {
                let hay = [
                    entry.title,
                    entry.username,
                    entry.url,
                    entry.groupPath,
                    entry.tags.joined(separator: " ")
                ].joined(separator: " ").lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
    }

    private var selectedIndex: Int {
        guard let selectedUuid,
              let idx = filteredEntries.firstIndex(where: { $0.uuid == selectedUuid }) else {
            return 0
        }
        return idx
    }

    var body: some View {
        ZStack {
            if !manager.isUnlocked {
                VStack(spacing: 6) {
                    if let pendingAssoc = manager.pendingAssociation {
                        pairingBanner(pendingAssoc)
                    }

                    if let pendingPK = manager.pendingPasskey {
                        passkeyBanner(pendingPK)
                    }

                    lockedExpressCard
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 6) {
                    compactToolbar

                    if let pendingAssoc = manager.pendingAssociation {
                        pairingBanner(pendingAssoc)
                    }

                    if let pendingPK = manager.pendingPasskey {
                        passkeyBanner(pendingPK)
                    }

                    entriesList
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            manager.setTotpTickerActive(true)
            manager.checkBiometricAvailability()
            if !manager.isRuntimeReady {
                manager.bootstrapRuntime()
            }
            showPasswordFallback = false
            manager.biometricFallbackRequested = false
            if manager.isUnlocked {
                syncInitialSelection()
                focusSearchIfHostActive()
            } else {
                searchFocused = false
            }
            installKeyMonitorIfNeeded()
        }
        .onDisappear {
            manager.setTotpTickerActive(false)
            searchFocused = false
            removeKeyMonitor()
        }
        .onChange(of: manager.isUnlocked) { _, unlocked in
            if unlocked {
                unlockPassword = ""
                showPasswordFallback = false
                syncInitialSelection()
                focusSearchIfHostActive()
            } else {
                searchFocused = false
                selectedUuid = nil
            }
        }
        .onChange(of: state.view) { _, newView in
            if newView == .keepass && manager.isUnlocked {
                syncInitialSelection()
                focusSearchIfHostActive()
            } else if newView != .keepass {
                searchFocused = false
            }
        }
        .onChange(of: state.mode) { _, mode in
            if mode == .expanded && state.view == .keepass && manager.isUnlocked {
                syncInitialSelection()
                focusSearchIfHostActive()
            } else if mode != .expanded {
                searchFocused = false
            }
        }
        .onChange(of: filteredEntries.map(\.uuid)) { _, uuids in
            guard manager.isUnlocked else { return }
            if let current = selectedUuid, uuids.contains(current) { return }
            selectedUuid = uuids.first
        }
    }

    // MARK: - Single Unified Top Toolbar (aligned with ClipboardView)

    private var compactToolbar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(MarkTheme.textSecondary)
                TextField(String(localized: "nook.pw.search"), text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundColor(MarkTheme.textPrimary)
                    .focused($searchFocused)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundColor(MarkTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 27)
            .background(Color.black)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Menu {
                ForEach(Self.filterChoices, id: \.self) { choice in
                    Button {
                        filter = choice
                    } label: {
                        if filter == choice {
                            Label(choice.label, systemImage: "checkmark")
                        } else {
                            Text(choice.label)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(filter.label)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(MarkTheme.textPrimary)
                    Text("\(filteredEntries.count)")
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .foregroundColor(MarkTheme.textMuted)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(MarkTheme.textMuted)
                }
                .padding(.horizontal, 9)
                .frame(height: 27)
                .background(filter == .all ? Color.black : Color(hex: "#141416"))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(filter == .all ? Color.white.opacity(0.10) : Color.white.opacity(0.24), lineWidth: 0.75)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Button {
                unlockPassword = ""
                manager.lock()
            } label: {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10.5))
                    .foregroundColor(MarkTheme.textSecondary)
                    .frame(width: 27, height: 27)
                    .background(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(tr("Verrouiller le coffre"))

            #if !APPSTORE
            if !narrow {
            Button {
                NotificationCenter.default.post(name: .islandCollapse, object: nil)
                FlowHubController.shared.show(.vaultKeePass)
            } label: {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(MarkTheme.textSecondary)
                    .frame(width: 27, height: 27)
                    .background(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(tr("Ouvrir dans Nook Hub"))
            }
            #endif
        }
    }

    // MARK: - Locked Express View (aligned with minimal OLED Clipboard Lock UI)

    @ViewBuilder
    private var lockedExpressCard: some View {
        let hasVault = !manager.dbPath.isEmpty && FileManager.default.fileExists(atPath: manager.dbPath)
        let bioReady = hasVault
            && manager.unlockMode == .touchID
            && manager.touchIDAvailable
            && manager.hasSavedBiometricSecret(for: manager.dbPath)
        let showPasswordField = hasVault && (!bioReady || showPasswordFallback || manager.biometricFallbackRequested)
        let vaultTitle = hasVault
            ? URL(fileURLWithPath: manager.dbPath).deletingPathExtension().lastPathComponent
            : tr("Mots de passe")

        ZStack(alignment: .topTrailing) {
            VStack(spacing: 12) {
                Spacer(minLength: 0)

                ZStack {
                    Circle()
                        .fill(Color.black)
                        .frame(width: 42, height: 42)
                    Circle()
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
                        .frame(width: 42, height: 42)
                    Image(systemName: bioReady ? "touchid" : "lock.fill")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(MarkTheme.textPrimary)
                }

                VStack(spacing: 3) {
                    Text(hasVault ? tr("Mots de passe protégés") : tr("Aucun coffre configuré"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(MarkTheme.textPrimary)

                    if hasVault {
                        HStack(spacing: 5) {
                            Text(vaultTitle)
                            Text("·")
                            Text(manager.isRuntimeReady ? autoLockLabel : tr("Initialisation…"))
                        }
                        .font(.system(size: 10.5))
                        .foregroundColor(MarkTheme.textMuted)
                        .lineLimit(1)
                    } else {
                        Text(tr("Importe ou crée un coffre .kdbx dans Nook Hub."))
                            .font(.system(size: 10.5))
                            .foregroundColor(MarkTheme.textMuted)
                            .multilineTextAlignment(.center)
                    }
                }

                if let reason = manager.browserUnlockReason, !reason.isEmpty {
                    Text(reason)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Color(hex: "#D1D5DB"))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Capsule())
                        .lineLimit(1)
                }

                if let err = manager.errorMessage, !err.isEmpty {
                    Text(err)
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: "#D1D5DB"))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                }

                if hasVault {
                    if showPasswordField {
                        VStack(spacing: 8) {
                            HStack(spacing: 8) {
                                SecureField(tr("Mot de passe maître…"), text: $unlockPassword)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12))
                                    .foregroundColor(MarkTheme.textPrimary)
                                    .padding(.horizontal, 12)
                                    .frame(height: 30)
                                    .background(Color.black)
                                    .overlay(
                                        Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                                    )
                                    .clipShape(Capsule())
                                    .onSubmit {
                                        guard !unlockPassword.isEmpty else { return }
                                        manager.unlock(password: unlockPassword, saveForTouchID: manager.unlockMode == .touchID)
                                    }

                                Button {
                                    manager.unlock(password: unlockPassword, saveForTouchID: manager.unlockMode == .touchID)
                                } label: {
                                    Text(manager.isBusy ? tr("Ouverture…") : narrow ? tr("Ouvrir") : tr("Déverrouiller"))
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .padding(.horizontal, 14)
                                        .frame(height: 30)
                                        .background(Color(hex: "#F5F6F8"))
                                        .foregroundColor(Color(hex: "#0A0B0E"))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .disabled(unlockPassword.isEmpty || manager.isBusy || !manager.isRuntimeReady)
                            }
                            .frame(maxWidth: 340)

                            if bioReady {
                                Button(tr("Utiliser Touch ID")) {
                                    showPasswordFallback = false
                                    manager.biometricFallbackRequested = false
                                    manager.unlockWithTouchID()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(MarkTheme.textMuted)
                            } else if manager.unlockMode == .touchID && manager.touchIDAvailable {
                                Text(tr("Saisis le mot de passe 1× pour mémoriser Touch ID."))
                                    .font(.system(size: 10))
                                    .foregroundColor(MarkTheme.textMuted)
                            }
                        }
                    } else {
                        VStack(spacing: 7) {
                            Button {
                                manager.unlockWithTouchID()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "touchid")
                                        .font(.system(size: 11.5, weight: .semibold))
                                    Text((manager.isBusy || manager.isAuthenticatingTouchID) ? tr("Vérification…") : tr("Déverrouiller"))
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                .padding(.horizontal, 20)
                                .frame(height: 30)
                                .background(Color(hex: "#F5F6F8"))
                                .foregroundColor(Color(hex: "#0A0B0E"))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(manager.isBusy || manager.isAuthenticatingTouchID || !manager.isRuntimeReady)

                            Button(tr("Saisir le mot de passe")) {
                                showPasswordFallback = true
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(MarkTheme.textMuted)
                        }
                    }
                } else {
                    #if !APPSTORE
                    Button {
                        NotificationCenter.default.post(name: .islandCollapse, object: nil)
                        FlowHubController.shared.show(.vaultKeePass)
                    } label: {
                        HStack(spacing: 5) {
                            Text(tr("Configurer dans Hub"))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 18)
                        .frame(height: 30)
                        .background(Color(hex: "#F5F6F8"))
                        .foregroundColor(Color(hex: "#0A0B0E"))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    #endif
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            #if !APPSTORE
            if manager.pendingAssociation == nil && manager.pendingPasskey == nil {
                Button {
                    NotificationCenter.default.post(name: .islandCollapse, object: nil)
                    FlowHubController.shared.show(.vaultKeePass)
                } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(MarkTheme.textMuted)
                        .frame(width: 24, height: 24)
                        .background(Color.black)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help(tr("Ouvrir dans Nook Hub"))
            }
            #endif
        }
    }

    // MARK: - Dense 1-Line Scannable Entries List (aligned with ClipboardView)

    private var entriesList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    if filteredEntries.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 18))
                                .foregroundColor(MarkTheme.textMuted)
                            Text(activeEntries.isEmpty ? tr("Aucun mot de passe dans ce coffre.") : tr("Aucun résultat pour ce filtre."))
                                .font(.system(size: 11))
                                .foregroundColor(MarkTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 26)
                    } else {
                        ForEach(Array(filteredEntries.enumerated()), id: \.element.uuid) { index, entry in
                            let totp = manager.liveTOTP(for: entry, now: manager.totpTick)
                            PasswordRowView(
                                entry: entry,
                                index: index,
                                totp: totp,
                                isSelected: (selectedUuid ?? filteredEntries.first?.uuid) == entry.uuid,
                                copiedTag: copiedTag,
                                onSelect: { selectedUuid = entry.uuid },
                                onCopyPrimary: { copyPrimarySecret(for: entry) },
                                onCopyUsername: {
                                    manager.copySecret(entry.username, label: tr("Identifiant"))
                                    flashCopied("id:\(entry.uuid)")
                                },
                                onCopyPassword: {
                                    manager.copySecret(entry.password, label: tr("Mot de passe"))
                                    flashCopied("pw:\(entry.uuid)")
                                },
                                onCopyTOTP: {
                                    manager.copyTOTP(for: entry)
                                    flashCopied("otp:\(entry.uuid)")
                                },
                                onOpenURL: { openEntryURL(entry) },
                                onOpenInHub: {
                                    NotificationCenter.default.post(name: .islandCollapse, object: nil)
                                    FlowHubController.shared.show(.vaultKeePass)
                                }
                            )
                            .id(entry.uuid)
                        }
                    }
                }
                .padding(.vertical, 1)
            }
            .onChange(of: selectedUuid) { _, newId in
                if let newId {
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(newId, anchor: .center)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Actions & Keyboard Navigation

    private func syncInitialSelection() {
        if selectedUuid == nil || !filteredEntries.contains(where: { $0.uuid == selectedUuid }) {
            selectedUuid = filteredEntries.first?.uuid
        }
    }

    private func focusSearchIfHostActive() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            if manager.isUnlocked && state.mode == .expanded && state.view == .keepass {
                searchFocused = true
            }
        }
    }

    private func copyPrimarySecret(for entry: KeePassEntry) {
        if !entry.password.isEmpty {
            manager.copySecret(entry.password, label: tr("Mot de passe"))
            flashCopied("pw:\(entry.uuid)")
        } else if !entry.username.isEmpty {
            manager.copySecret(entry.username, label: tr("Identifiant"))
            flashCopied("id:\(entry.uuid)")
        } else if manager.liveTOTP(for: entry, now: manager.totpTick) != nil {
            manager.copyTOTP(for: entry)
            flashCopied("otp:\(entry.uuid)")
        }
    }

    private func openEntryURL(_ entry: KeePassEntry) {
        let raw = entry.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        let normalized = raw.contains("://") ? raw : "https://\(raw)"
        if let url = URL(string: normalized) {
            NSWorkspace.shared.open(url)
        }
    }

    private func flashCopied(_ tag: String) {
        copiedTag = tag
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            if copiedTag == tag { copiedTag = nil }
        }
    }

    private func isContextFocusedForShortcuts() -> Bool {
        guard state.mode == .expanded else { return false }
        if !state.isSplitMode && state.view == .keepass { return true }
        if state.isSplitMode && searchFocused { return true }
        return false
    }

    private func installKeyMonitorIfNeeded() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            var consumed = false
            MainActor.assumeIsolated {
                consumed = self.handleLocalKey(event)
            }
            return consumed ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
    }

    private func handleLocalKey(_ event: NSEvent) -> Bool {
        guard isContextFocusedForShortcuts() else { return false }
        guard manager.pendingAssociation == nil, manager.pendingPasskey == nil else { return false }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])

        if !manager.isUnlocked {
            let hasVault = !manager.dbPath.isEmpty && FileManager.default.fileExists(atPath: manager.dbPath)
            let bioReady = hasVault
                && manager.unlockMode == .touchID
                && manager.touchIDAvailable
                && manager.hasSavedBiometricSecret(for: manager.dbPath)
            if event.keyCode == 36 && mods.isEmpty && bioReady && !showPasswordFallback && !manager.biometricFallbackRequested {
                manager.unlockWithTouchID()
                return true
            }
            return false
        }

        let items = filteredEntries
        if mods.contains(.command) && !mods.contains(.option) && !mods.contains(.control) {
            if let digitIdx = Self.quickDigitKeyCodes.firstIndex(of: event.keyCode), items.indices.contains(digitIdx) {
                copyPrimarySecret(for: items[digitIdx])
                return true
            }
            if let ch = event.charactersIgnoringModifiers?.lowercased(),
               let idx = Self.azertyTopRowChars.firstIndex(of: ch) ?? ["1", "2", "3", "4", "5", "6", "7", "8", "9"].firstIndex(of: ch),
               items.indices.contains(idx) {
                copyPrimarySecret(for: items[idx])
                return true
            }
        }

        guard !items.isEmpty else { return false }

        if event.keyCode == 125 && mods.isEmpty {
            let next = min(items.count - 1, selectedIndex + 1)
            selectedUuid = items[next].uuid
            return true
        }

        if event.keyCode == 126 && mods.isEmpty {
            let prev = max(0, selectedIndex - 1)
            selectedUuid = items[prev].uuid
            return true
        }

        if event.keyCode == 36 && (mods.isEmpty || mods == .shift) {
            let chosen = items[selectedIndex]
            if mods == .shift && !chosen.username.isEmpty {
                manager.copySecret(chosen.username, label: tr("Identifiant"))
                flashCopied("id:\(chosen.uuid)")
            } else {
                copyPrimarySecret(for: chosen)
            }
            return true
        }

        return false
    }

    // MARK: - Live Passkeys & Browser Pairing Cards

    private func pairingBanner(_ req: KeePassPendingAssociation) -> some View {
        HStack(spacing: 10) {
            if !narrow {
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.system(size: 16))
                    .foregroundColor(Color(hex: "#E5E7EB"))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(tr("Associer l’extension navigateur"))
                    .font(.system(size: 13, weight: .bold))
                HStack(spacing: 8) {
                    TextField(tr("Nom (ex: Chrome)"), text: Binding(
                        get: { pairingName.isEmpty ? req.suggestedId : pairingName },
                        set: { pairingName = $0 }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .background(Color.white.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                    Button(tr("Autoriser")) {
                        manager.respondToAssociation(approved: true, customName: pairingName.isEmpty ? req.suggestedId : pairingName)
                        pairingName = ""
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Color(hex: "#0A0B0E"))
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Color(hex: "#F5F6F8"))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                    Button(tr("Refuser")) {
                        manager.respondToAssociation(approved: false)
                        pairingName = ""
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Color(hex: "#D1D5DB"))
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(Color.white.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }
        }
        .padding(12)
        .background(Color.black)
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func passkeyBanner(_ req: KeePassPendingPasskeyRequest) -> some View {
        let chosenUuid = req.resolvedUuid(preferred: selectedPasskeyUuid)
        return HStack(alignment: .top, spacing: 12) {
            if !narrow {
                Image(systemName: "person.badge.key.fill")
                    .font(.system(size: 18))
                    .foregroundColor(Color(hex: "#E5E7EB"))
                    .padding(.top, 2)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(req.isRegistration ? tr("Créer une Passkey") : tr("Connexion par Passkey"))
                    .font(.system(size: 13.5, weight: .bold))
                Text("\(req.rpId)\(req.username.isEmpty ? "" : " · \(req.username)")")
                    .font(.system(size: 12))
                    .foregroundColor(MarkTheme.textSecondary)

                if !req.isRegistration && req.candidates.count > 1 {
                    NotchPasskeyCandidateList(
                        candidates: req.candidates,
                        selectedUuid: chosenUuid,
                        maxListHeight: 112,
                        onSelect: { selectedPasskeyUuid = $0 },
                        onUseDirectly: { uuid in
                            selectedPasskeyUuid = ""
                            manager.respondToPasskey(approved: true, selectedUuid: uuid)
                        }
                    )
                }

                HStack(spacing: 8) {
                    Button(req.isRegistration ? (narrow ? tr("Enregistrer") : tr("Enregistrer Passkey")) : (narrow ? tr("Autoriser") : tr("Autoriser connexion"))) {
                        selectedPasskeyUuid = ""
                        manager.respondToPasskey(approved: true, selectedUuid: chosenUuid)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(Color(hex: "#0A0B0E"))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(Color(hex: "#F5F6F8"))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    Button(tr("Refuser")) {
                        selectedPasskeyUuid = ""
                        manager.respondToPasskey(approved: false)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(Color(hex: "#D1D5DB"))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(Color.white.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            Spacer()
        }
        .padding(12)
        .background(Color.black)
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onChange(of: req.requestId) { _, _ in
            selectedPasskeyUuid = req.resolvedUuid(preferred: selectedPasskeyUuid)
        }
    }
}

// MARK: - Dense 1-Line Password Row (aligned with ClipboardRowView)

private struct PasswordRowView: View {
    let entry: KeePassEntry
    let index: Int
    let totp: (code: String, remaining: Int, period: Int)?
    let isSelected: Bool
    let copiedTag: String?
    let onSelect: () -> Void
    let onCopyPrimary: () -> Void
    let onCopyUsername: () -> Void
    let onCopyPassword: () -> Void
    let onCopyTOTP: () -> Void
    let onOpenURL: () -> Void
    let onOpenInHub: () -> Void

    @State private var isHovered = false
    @Environment(\.notchSize) private var notchSize
    private var narrow: Bool { notchSize != .large }

    private var idTag: String { "id:\(entry.uuid)" }
    private var pwTag: String { "pw:\(entry.uuid)" }
    private var otpTag: String { "otp:\(entry.uuid)" }

    private var subtitleMeta: String {
        let base = entry.username.isEmpty ? entry.hostDisplay : entry.username
        var extras: [String] = []
        if totp != nil { extras.append("2FA") }
        if entry.isPasskey { extras.append("Passkey") }
        if extras.isEmpty { return base }
        if base.isEmpty { return extras.joined(separator: " · ") }
        return "\(base) · \(extras.joined(separator: " · "))"
    }

    var body: some View {
        HStack(spacing: 8) {
            leadingThumbnail

            Text(entry.name)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(MarkTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if !(isHovered || isSelected) && !subtitleMeta.isEmpty {
                Text(subtitleMeta)
                    .font(.system(size: 9.5))
                    .foregroundColor(.secondary.opacity(0.8))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            if index < 9, !(narrow && (isHovered || isSelected)) {
                Text("⌘\(index + 1)")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(.secondary.opacity(0.8))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.06))
                    .cornerRadius(4)
            }

            if isHovered || isSelected {
                HStack(spacing: 4) {
                    // The narrow notch keeps one button; the others are in the menu.
                    if let totp, !narrow {
                        let otpCopied = copiedTag == otpTag
                        Button(action: onCopyTOTP) {
                            Text(otpCopied ? "✓" : totp.code)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundColor(otpCopied ? Color(hex: "#0A0B0E") : Color(hex: "#D1D5DB"))
                                .padding(.horizontal, 6)
                                .frame(height: 22)
                                .background(otpCopied ? Color(hex: "#F5F6F8") : Color.white.opacity(0.07))
                                .cornerRadius(5)
                        }
                        .buttonStyle(.plain)
                        .help(tr("Copier code 2FA (%1$@)", totp.code))
                    }

                    if !entry.username.isEmpty, !narrow || entry.password.isEmpty {
                        let idCopied = copiedTag == idTag
                        let onlyUsername = entry.password.isEmpty
                        Button(action: onCopyUsername) {
                            Text(idCopied ? tr("Copié ✓") : tr("Identifiant"))
                                .lineLimit(1)
                                .fixedSize()
                                .font(.system(size: 10.5, weight: onlyUsername ? .semibold : .medium))
                                .foregroundColor((idCopied || onlyUsername) ? Color(hex: "#0A0B0E") : MarkTheme.textPrimary)
                                .padding(.horizontal, onlyUsername ? 10 : 7)
                                .frame(height: 22)
                                .background((idCopied || onlyUsername) ? Color(hex: "#F5F6F8") : Color.white.opacity(0.08))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(tr("Copier l’identifiant (⇧↩)"))
                    }

                    if !entry.password.isEmpty {
                        let pwCopied = copiedTag == pwTag
                        Button(action: onCopyPassword) {
                            Text(pwCopied ? tr("Copié ✓") : tr("Mot de passe"))
                                .lineLimit(1)
                                .fixedSize()
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(Color(hex: "#0A0B0E"))
                                .padding(.horizontal, 10)
                                .frame(height: 22)
                                .background(Color(hex: "#F5F6F8"))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(tr("Copier le mot de passe (↩)"))
                    }

                    Menu {
                        if !entry.password.isEmpty {
                            Button(tr("Copier mot de passe (↩)"), action: onCopyPassword)
                        }
                        if !entry.username.isEmpty {
                            Button(tr("Copier identifiant (⇧↩)"), action: onCopyUsername)
                        }
                        if let totp {
                            Button(tr("Copier code 2FA (%1$@)", totp.code), action: onCopyTOTP)
                        }
                        if !entry.url.isEmpty {
                            Divider()
                            Button(tr("Ouvrir le site"), action: onOpenURL)
                        }
                        #if !APPSTORE
                        Divider()
                        Button(tr("Modifier dans Nook Hub"), action: onOpenInHub)
                        #endif
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(MarkTheme.textSecondary)
                            .frame(width: 22, height: 22)
                            .background(Color.white.opacity(0.07))
                            .clipShape(Circle())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            isSelected
                ? Color(hex: "#0A0A0C")
                : (isHovered ? Color(hex: "#060607") : Color.black)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isSelected ? Color.white.opacity(0.18) : Color.white.opacity(0.05), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2) { onCopyPrimary() }
        .onTapGesture(count: 1) { onSelect() }
        .contextMenu {
            if !entry.password.isEmpty {
                Button(tr("Copier mot de passe"), action: onCopyPassword)
            }
            if !entry.username.isEmpty {
                Button(tr("Copier identifiant"), action: onCopyUsername)
            }
            if let totp {
                Button(tr("Copier code 2FA (%1$@)", totp.code), action: onCopyTOTP)
            }
            if !entry.url.isEmpty {
                Divider()
                Button(tr("Ouvrir le site"), action: onOpenURL)
            }
            #if !APPSTORE
            Divider()
            Button(tr("Modifier dans Mark Hub"), action: onOpenInHub)
            #endif
        }
    }

    @ViewBuilder
    private var leadingThumbnail: some View {
        if let img = entry.iconImage {
            Image(nsImage: img)
                .resizable()
                .scaledToFit()
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .frame(width: 24, height: 24)
        } else {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .frame(width: 24, height: 24)
                .overlay(
                    Text(String(entry.name.prefix(1)).uppercased())
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(Color(hex: "#D1D5DB"))
                )
        }
    }
}
