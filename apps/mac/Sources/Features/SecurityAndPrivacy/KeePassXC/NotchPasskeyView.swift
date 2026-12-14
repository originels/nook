import AppKit
import SwiftUI

/// Dedicated Notch Passkey prompt & candidate selector aligned with ClipboardView & NotchPasswordsView:
/// centered minimal OLED Touch ID lock screen, single unified top toolbar (Search / RP context + Cancel + Primary CTA),
/// dense 1-line Passkey rows (`24x24` icon, ⌘1-9 shortcuts, hover/selected white Capsule CTA), and ↑↓ / ↩ keyboard navigation.
struct NotchPasskeyView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var manager = KeePassManager.shared

    @State private var searchText = ""
    @State private var masterPassword = ""
    @State private var selectedPasskeyUuid = ""
    @State private var pairingName = ""
    @State private var showPasswordFallback = false
    @State private var keyMonitor: Any? = nil
    @FocusState private var searchFocused: Bool

    private static let quickDigitKeyCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
    private static let azertyTopRowChars: [String] = ["&", "é", "\"", "'", "(", "-", "è", "_", "ç"]

    private var filteredCandidates: [KeePassPasskeyCandidate] {
        guard let pk = manager.pendingPasskey else { return [] }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return pk.candidates }
        return pk.candidates.filter {
            $0.displayName.lowercased().contains(q)
            || ($0.secondaryLabel ?? "").lowercased().contains(q)
            || $0.title.lowercased().contains(q)
            || $0.username.lowercased().contains(q)
        }
    }

    private var selectedIndex: Int {
        guard let idx = filteredCandidates.firstIndex(where: { $0.uuid == selectedPasskeyUuid }) else {
            return 0
        }
        return idx
    }

    var body: some View {
        ZStack {
            if !manager.isUnlocked {
                lockedPasskeyCard
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let pk = manager.pendingPasskey {
                passkeyConfirmCard(pk)
                    .padding(.horizontal, 10)
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let assoc = manager.pendingAssociation {
                browserAssocCard(assoc)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if manager.isAwaitingBrowserFollowup {
                awaitingFollowupCard
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                resolvedCard
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            manager.bootstrapRuntime()
            syncPasskeySelection()
            notifyResize()
            installKeyMonitorIfNeeded()
            focusSearchIfNeeded()
        }
        .onDisappear {
            searchFocused = false
            removeKeyMonitor()
        }
        .onChange(of: manager.pendingPasskey?.requestId) { _, _ in
            searchText = ""
            syncPasskeySelection()
            notifyResize()
            focusSearchIfNeeded()
        }
        .onChange(of: manager.isUnlocked) { _, unlocked in
            if unlocked {
                masterPassword = ""
                showPasswordFallback = false
                syncPasskeySelection()
                focusSearchIfNeeded()
            } else {
                searchFocused = false
            }
            notifyResize()
        }
        .onChange(of: manager.pendingAssociation?.requestId) { _, _ in
            notifyResize()
        }
        .onChange(of: manager.isAwaitingBrowserFollowup) { _, _ in
            notifyResize()
        }
        .onChange(of: filteredCandidates.map(\.uuid)) { _, uuids in
            if uuids.contains(selectedPasskeyUuid) { return }
            selectedPasskeyUuid = uuids.first ?? ""
        }
    }

    private func syncPasskeySelection() {
        guard let pk = manager.pendingPasskey else {
            selectedPasskeyUuid = ""
            return
        }
        selectedPasskeyUuid = pk.resolvedUuid(preferred: selectedPasskeyUuid)
    }

    private func focusSearchIfNeeded() {
        guard manager.isUnlocked,
              let pk = manager.pendingPasskey,
              !pk.isRegistration,
              pk.candidates.count > 1 else {
            searchFocused = false
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            if state.mode == .expanded && state.view == .passkeyPrompt {
                searchFocused = true
            }
        }
    }

    private func notifyResize() {
        NotificationCenter.default.post(name: .islandResize, object: nil)
    }

    // MARK: - 1. Locked Vault (minimal OLED Touch ID UI matching Clipboard / Passwords)

    @ViewBuilder
    private var lockedPasskeyCard: some View {
        let hasVault = !manager.dbPath.isEmpty && FileManager.default.fileExists(atPath: manager.dbPath)
        let bioReady = hasVault
            && manager.unlockMode == .touchID
            && manager.touchIDAvailable
            && manager.hasSavedBiometricSecret(for: manager.dbPath)
        let showPasswordEntry = hasVault && (!bioReady || showPasswordFallback || manager.biometricFallbackRequested)

        ZStack(alignment: .topTrailing) {
            VStack(spacing: 11) {
                Spacer(minLength: 0)

                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.06))
                        .frame(width: 40, height: 40)
                    Circle()
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
                        .frame(width: 40, height: 40)
                    Image(systemName: bioReady ? "touchid" : "person.badge.key.fill")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundColor(MarkTheme.textPrimary)
                }

                VStack(spacing: 3) {
                    Text(manager.browserUnlockReason ?? tr("Déverrouiller pour continuer"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(MarkTheme.textPrimary)
                        .lineLimit(1)

                    if let err = manager.errorMessage, !err.isEmpty {
                        Text(err)
                            .font(.system(size: 10))
                            .foregroundColor(Color(hex: "#D1D5DB"))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                    } else if !hasVault {
                        Text(tr("Aucun coffre de mots de passe configuré."))
                            .font(.system(size: 10.5))
                            .foregroundColor(MarkTheme.textMuted)
                    } else if let rp = manager.pendingPasskey?.rpId, !rp.isEmpty {
                        Text("Passkey · \(rp)")
                            .font(.system(size: 10.5))
                            .foregroundColor(MarkTheme.textMuted)
                    } else {
                        Text(tr("Validez avec Touch ID pour autoriser l’accès Passkey."))
                            .font(.system(size: 10.5))
                            .foregroundColor(MarkTheme.textMuted)
                    }
                }

                if hasVault {
                    if showPasswordEntry {
                        VStack(spacing: 7) {
                            HStack(spacing: 7) {
                                SecureField(tr("Mot de passe maître…"), text: $masterPassword)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12))
                                    .foregroundColor(MarkTheme.textPrimary)
                                    .padding(.horizontal, 12)
                                    .frame(height: 28)
                                    .background(Color.black)
                                    .overlay(
                                        Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                                    )
                                    .clipShape(Capsule())
                                    .onSubmit {
                                        guard !masterPassword.isEmpty, !manager.isBusy else { return }
                                        manager.unlock(password: masterPassword, saveForTouchID: manager.unlockMode == .touchID)
                                        masterPassword = ""
                                    }

                                Button {
                                    manager.unlock(password: masterPassword, saveForTouchID: manager.unlockMode == .touchID)
                                    masterPassword = ""
                                } label: {
                                    Text(manager.isBusy ? tr("Ouverture…") : tr("Déverrouiller"))
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .padding(.horizontal, 14)
                                        .frame(height: 28)
                                        .background(Color(hex: "#F5F6F8"))
                                        .foregroundColor(Color(hex: "#0A0B0E"))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .disabled(masterPassword.isEmpty || manager.isBusy)

                                Button(tr("Refuser")) {
                                    manager.cancelBrowserPrompts()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 11)
                                .frame(height: 28)
                                .background(Color.white.opacity(0.07))
                                .foregroundColor(MarkTheme.textSecondary)
                                .clipShape(Capsule())
                            }
                            .frame(maxWidth: 420)

                            if bioReady {
                                Button(tr("Utiliser Touch ID")) {
                                    showPasswordFallback = false
                                    manager.biometricFallbackRequested = false
                                    manager.unlockWithTouchID()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(MarkTheme.textMuted)
                            }
                        }
                    } else {
                        HStack(spacing: 8) {
                            Button(tr("Refuser")) {
                                manager.cancelBrowserPrompts()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 14)
                            .frame(height: 30)
                            .background(Color.white.opacity(0.07))
                            .foregroundColor(MarkTheme.textSecondary)
                            .clipShape(Capsule())

                            Button {
                                manager.unlockWithTouchID()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "touchid")
                                        .font(.system(size: 11.5, weight: .semibold))
                                    Text(manager.isBusy ? tr("Vérification…") : tr("Touch ID & Autoriser"))
                                        .font(.system(size: 12, weight: .semibold))
                                }
                                .padding(.horizontal, 18)
                                .frame(height: 30)
                                .background(Color(hex: "#F5F6F8"))
                                .foregroundColor(Color(hex: "#0A0B0E"))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(manager.isBusy || !manager.isRuntimeReady)

                            Button(tr("Mot de passe")) {
                                showPasswordFallback = true
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(MarkTheme.textMuted)
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        Button(tr("Fermer")) {
                            manager.cancelBrowserPrompts()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .background(Color.white.opacity(0.07))
                        .foregroundColor(MarkTheme.textSecondary)
                        .clipShape(Capsule())

                        #if !APPSTORE
                        Button {
                            manager.cancelBrowserPrompts()
                            FlowHubController.shared.show(.vaultKeePass)
                        } label: {
                            Text(tr("Configurer dans Hub"))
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
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - 2. Passkey Selection / Confirmation (Clipboard & Passwords Layout)

    @ViewBuilder
    private func passkeyConfirmCard(_ req: KeePassPendingPasskeyRequest) -> some View {
        let isMulti = !req.isRegistration && req.candidates.count > 1
        let shown = filteredCandidates
        let chosenUuid = isMulti
            ? (shown.contains(where: { $0.uuid == selectedPasskeyUuid }) ? selectedPasskeyUuid : (shown.first?.uuid ?? req.resolvedUuid(preferred: selectedPasskeyUuid)))
            : req.resolvedUuid(preferred: selectedPasskeyUuid)
        let chosenCand = req.candidates.first(where: { $0.uuid == chosenUuid }) ?? req.candidates.first

        VStack(spacing: 6) {
            // Unified 27pt top toolbar (matches ClipboardView & NotchPasswordsView)
            HStack(spacing: 6) {
                if isMulti {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(MarkTheme.textSecondary)
                        TextField(tr("Choisir une passkey pour %1$@…", req.rpId), text: $searchText)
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

                    HStack(spacing: 4) {
                        Image(systemName: "person.badge.key.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(MarkTheme.textSecondary)
                        Text("\(shown.count)")
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundColor(MarkTheme.textPrimary)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 27)
                    .background(Color.black)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .help(tr("%1$@ passkeys disponibles pour %2$@", req.candidates.count, req.rpId))
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "person.badge.key.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(MarkTheme.textSecondary)
                        Text(req.isRegistration ? tr("Créer une Passkey") : tr("Connexion par Passkey"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(MarkTheme.textPrimary)
                        Text("·")
                            .foregroundColor(MarkTheme.textMuted)
                        Text(req.rpId)
                            .font(.system(size: 11))
                            .foregroundColor(MarkTheme.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 27)
                    .background(Color.black)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                Button {
                    selectedPasskeyUuid = ""
                    manager.respondToPasskey(approved: false)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(MarkTheme.textSecondary)
                        .frame(width: 27, height: 27)
                        .background(Color.black)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(tr("Refuser (⎋)"))

                Button {
                    selectedPasskeyUuid = ""
                    manager.respondToPasskey(approved: true, selectedUuid: chosenUuid)
                } label: {
                    Text(req.isRegistration ? tr("Enregistrer") : tr("Utiliser"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(Color(hex: "#0A0B0E"))
                        .padding(.horizontal, 11)
                        .frame(height: 27)
                        .background(Color(hex: "#F5F6F8"))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isMulti && shown.isEmpty)
                .help(req.isRegistration ? tr("Enregistrer la Passkey (↩)") : tr("Autoriser avec la sélection (↩)"))
            }

            if isMulti {
                if shown.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "person.badge.key.fill")
                            .font(.system(size: 18))
                            .foregroundColor(MarkTheme.textMuted)
                        Text(tr("Aucune passkey trouvée."))
                            .font(.system(size: 11))
                            .foregroundColor(MarkTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    NotchPasskeyCandidateList(
                        candidates: shown,
                        selectedUuid: chosenUuid,
                        maxListHeight: 165,
                        onSelect: { uuid in
                            selectedPasskeyUuid = uuid
                        },
                        onUseDirectly: { uuid in
                            selectedPasskeyUuid = ""
                            manager.respondToPasskey(approved: true, selectedUuid: uuid)
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                // Single Passkey / Registration dense 1-line row matching Clipboard & Passwords rows
                let primary = req.username.isEmpty ? (chosenCand?.displayName ?? req.rpName) : req.username
                let secondary = req.isRegistration ? tr("Enregistrement dans Nook Mots de passe") : (chosenCand?.title ?? req.origin)

                VStack(spacing: 4) {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                            .frame(width: 24, height: 24)
                            .overlay(
                                Image(systemName: req.isRegistration ? "key.badge.plus" : "person.badge.key.fill")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(Color(hex: "#D1D5DB"))
                            )

                        Text(primary.isEmpty ? req.rpId : primary)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(MarkTheme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 4)

                        Text(secondary)
                            .font(.system(size: 9.5))
                            .foregroundColor(.secondary.opacity(0.8))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Button(req.isRegistration ? tr("Enregistrer") : tr("Confirmer")) {
                            selectedPasskeyUuid = ""
                            manager.respondToPasskey(approved: true, selectedUuid: chosenUuid)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(Color(hex: "#0A0B0E"))
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .background(Color(hex: "#F5F6F8"))
                        .clipShape(Capsule())
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.095))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.white.opacity(0.16), lineWidth: 0.75)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        selectedPasskeyUuid = ""
                        manager.respondToPasskey(approved: true, selectedUuid: chosenUuid)
                    }

                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: - 3. Browser Association Request

    @ViewBuilder
    private func browserAssocCard(_ req: KeePassPendingAssociation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(Color(hex: "#E5E7EB"))
                Text(tr("Associer l’extension navigateur"))
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(MarkTheme.textPrimary)
                Spacer()
            }

            TextField(tr("Nom connexion (ex: Chrome)"), text: Binding(
                get: { pairingName.isEmpty ? req.suggestedId : pairingName },
                set: { pairingName = $0 }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .foregroundColor(MarkTheme.textPrimary)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Color.white.opacity(0.06))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Button(tr("Refuser")) {
                    pairingName = ""
                    manager.respondToAssociation(approved: false)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(Color.white.opacity(0.08))
                .foregroundColor(MarkTheme.textSecondary)
                .clipShape(Capsule())

                Button(tr("Autoriser")) {
                    let assigned = pairingName.isEmpty ? req.suggestedId : pairingName
                    pairingName = ""
                    manager.respondToAssociation(approved: true, customName: assigned)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .padding(.horizontal, 16)
                .frame(height: 28)
                .background(Color(hex: "#F5F6F8"))
                .foregroundColor(Color(hex: "#0A0B0E"))
                .clipShape(Capsule())

                Spacer()
            }
        }
    }

    // MARK: - 4. Smooth Unlock Follow-up & Resolved State

    private var awaitingFollowupCard: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
                .tint(Color(hex: "#F5F6F8"))
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Coffre déverrouillé"))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(MarkTheme.textPrimary)
                Text(tr("Préparation de la sélection Passkey…"))
                    .font(.system(size: 11.5))
                    .foregroundColor(MarkTheme.textSecondary)
            }
            Spacer()
            SecondaryButton(tr("Annuler")) {
                manager.cancelBrowserPrompts()
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var resolvedCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16))
                .foregroundColor(Color(hex: "#F5F6F8"))
            Text(tr("Coffre prêt pour le navigateur"))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(MarkTheme.textPrimary)
            Spacer()
            SecondaryButton(tr("Fermer")) {
                manager.cancelBrowserPrompts()
            }
        }
        .frame(maxHeight: .infinity)
    }

    // MARK: - Keyboard Navigation (matching ClipboardView & NotchPasswordsView)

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
        guard state.mode == .expanded && state.view == .passkeyPrompt else { return false }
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
            if event.keyCode == 53 && mods.isEmpty {
                manager.cancelBrowserPrompts()
                return true
            }
            return false
        }

        guard let pk = manager.pendingPasskey else { return false }

        if event.keyCode == 53 && mods.isEmpty {
            if !searchText.isEmpty {
                searchText = ""
            } else {
                selectedPasskeyUuid = ""
                manager.respondToPasskey(approved: false)
            }
            return true
        }

        let items = filteredCandidates
        if !pk.isRegistration && mods.contains(.command) && !mods.contains(.option) && !mods.contains(.control) {
            if let digitIdx = Self.quickDigitKeyCodes.firstIndex(of: event.keyCode), items.indices.contains(digitIdx) {
                selectedPasskeyUuid = ""
                manager.respondToPasskey(approved: true, selectedUuid: items[digitIdx].uuid)
                return true
            }
            if let ch = event.charactersIgnoringModifiers?.lowercased(),
               let idx = Self.azertyTopRowChars.firstIndex(of: ch) ?? ["1", "2", "3", "4", "5", "6", "7", "8", "9"].firstIndex(of: ch),
               items.indices.contains(idx) {
                selectedPasskeyUuid = ""
                manager.respondToPasskey(approved: true, selectedUuid: items[idx].uuid)
                return true
            }
        }

        if event.keyCode == 125 && mods.isEmpty && !items.isEmpty {
            let next = min(items.count - 1, selectedIndex + 1)
            selectedPasskeyUuid = items[next].uuid
            return true
        }

        if event.keyCode == 126 && mods.isEmpty && !items.isEmpty {
            let prev = max(0, selectedIndex - 1)
            selectedPasskeyUuid = items[prev].uuid
            return true
        }

        if event.keyCode == 36 && mods.isEmpty {
            let chosenUuid: String = {
                if !pk.isRegistration, items.indices.contains(selectedIndex) {
                    return items[selectedIndex].uuid
                }
                return pk.resolvedUuid(preferred: selectedPasskeyUuid)
            }()
            selectedPasskeyUuid = ""
            manager.respondToPasskey(approved: true, selectedUuid: chosenUuid)
            return true
        }

        return false
    }
}

/// Shared dense 1-line Passkey candidate list aligned with ClipboardRowView & PasswordRowView,
/// used by both NotchPasskeyView (.passkeyPrompt) and NotchPasswordsView (inline banner).
struct NotchPasskeyCandidateList: View {
    let candidates: [KeePassPasskeyCandidate]
    let selectedUuid: String
    var maxListHeight: CGFloat = 156
    let onSelect: (String) -> Void
    let onUseDirectly: (String) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: candidates.count > 4) {
                LazyVStack(spacing: 4) {
                    ForEach(Array(candidates.enumerated()), id: \.element.uuid) { index, cand in
                        PasskeyCandidateRowView(
                            candidate: cand,
                            index: index,
                            isSelected: cand.uuid == selectedUuid,
                            onSelect: { onSelect(cand.uuid) },
                            onUse: { onUseDirectly(cand.uuid) }
                        )
                        .id(cand.uuid)
                    }
                }
                .padding(.vertical, 1)
            }
            .onChange(of: selectedUuid) { _, newId in
                guard !newId.isEmpty else { return }
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo(newId, anchor: .center)
                }
            }
        }
        .frame(maxHeight: maxListHeight)
    }
}

private struct PasskeyCandidateRowView: View {
    let candidate: KeePassPasskeyCandidate
    let index: Int
    let isSelected: Bool
    let onSelect: () -> Void
    let onUse: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.white.opacity(0.08))
                .frame(width: 24, height: 24)
                .overlay(
                    Text(String(candidate.displayName.prefix(1)).uppercased())
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(Color(hex: "#D1D5DB"))
                )

            Text(candidate.displayName)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(MarkTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if !(isHovered || isSelected), let secondary = candidate.secondaryLabel {
                Text(secondary)
                    .font(.system(size: 9.5))
                    .foregroundColor(.secondary.opacity(0.8))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            if index < 9 {
                Text("⌘\(index + 1)")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(.secondary.opacity(0.8))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.06))
                    .cornerRadius(4)
            }

            if isHovered || isSelected {
                Button(tr("Utiliser")) {
                    onUse()
                }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(Color(hex: "#0A0B0E"))
                .padding(.horizontal, 10)
                .frame(height: 22)
                .background(Color(hex: "#F5F6F8"))
                .clipShape(Capsule())
                .help(tr("Connexion avec cette Passkey (↩)"))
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
        .onTapGesture(count: 2) { onUse() }
        .onTapGesture(count: 1) { onSelect() }
    }
}
