import AppKit
import SwiftUI
import UniformTypeIdentifiers

#if !APPSTORE

/// Full Coucou Hub redesign for Passwords, Passkeys, 2FA, Generator, Security Audit, and Browser Integration.
/// Keeps internal `.kdbx` compatibility while presenting a clean, universal Mark identity without legacy chrome.
struct HubKeePassPage: View {
    enum Tab: String, CaseIterable, HubTabItem {
        case vault     = "Identifiants"
        case totp      = "Codes 2FA"
        case generator = "Générateur"
        case audit     = "Sécurité"
        case settings  = "Coffres & Navigateurs"

        var id: String { rawValue }
        var label: String { tr(rawValue) }
        var symbol: String {
            switch self {
            case .vault:     return "key.fill"
            case .totp:      return "clock.badge.checkmark"
            case .generator: return "wand.and.stars"
            case .audit:     return "checkmark.shield.fill"
            case .settings:  return "puzzlepiece.extension.fill"
            }
        }
    }

    @ObservedObject private var manager = KeePassManager.shared

    @State private var tab: Tab = .vault
    @State private var sidebarFilter: KeePassSidebarFilter = .all
    @State private var searchText = ""
    @State private var selectedUUID: String? = nil
    @State private var editingDraft: KeePassEntryDraft? = nil

    // Locked / Add / Create vault state
    @State private var showAddVaultPanel = false
    @State private var createMode = false
    @State private var unlockPassword = ""
    @State private var showPasswordFallback = false
    @State private var addExistingPath = ""
    @State private var addExistingKeyfile = ""
    @State private var newDbName = "Mon Coffre"
    @State private var newDbDesc = ""
    @State private var newDbPassword = ""
    @State private var newDbConfirm = ""
    @State private var newDbPath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Documents/Coffre.kdbx").path
    @State private var createWithKeyfile = false

    // Inspector UI state
    @State private var revealPassword = false
    @State private var revealEditorPassword = false
    @State private var copiedFieldTag: String? = nil
    @State private var newAttrKey = ""
    @State private var newAttrVal = ""
    @State private var newAttrProtected = true
    @State private var showAddGroupAlert = false
    @State private var newGroupName = ""

    // Browser pairing / passkey
    @State private var pairingName = ""
    @State private var selectedPasskeyUuid = ""

    // Vault settings draft
    @State private var editDbName = ""
    @State private var editDbDesc = ""
    @State private var editDefaultUser = ""
    @State private var newMasterPass = ""
    @State private var confirmMasterPass = ""

    private let vaultPurple = Color(hex: "#E5E7EB")

    private var filteredEntries: [KeePassEntry] {
        let base: [KeePassEntry]
        switch sidebarFilter {
        case .all:
            base = manager.entries.filter { !$0.isTrashed }
        case .group(let gUUID):
            base = manager.entries.filter { !$0.isTrashed && $0.groupUuid == gUUID }
        case .withTotp:
            base = manager.entries.filter { !$0.isTrashed && !($0.otpUri ?? "").isEmpty }
        case .passkeys:
            base = manager.entries.filter { !$0.isTrashed && $0.isPasskey }
        case .expired:
            base = manager.entries.filter { !$0.isTrashed && $0.isExpired }
        case .weak:
            base = manager.entries.filter { !$0.isTrashed && !$0.password.isEmpty && $0.strength == .weak }
        case .recycleBin:
            base = manager.entries.filter(\.isTrashed)
        }

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.title.lowercased().contains(q)
            || $0.username.lowercased().contains(q)
            || $0.url.lowercased().contains(q)
            || $0.notes.lowercased().contains(q)
            || $0.tags.contains(where: { $0.lowercased().contains(q) })
        }
    }

    private var selectedEntry: KeePassEntry? {
        guard let selectedUUID else { return filteredEntries.first }
        return manager.entries.first(where: { $0.uuid == selectedUUID }) ?? filteredEntries.first
    }

    var body: some View {
        HubPageScaffold(
            title: tr("Mots de passe"),
            subtitle: tr("Coffre chiffré d’identifiants, Passkeys, codes 2FA et remplissage automatique dans vos navigateurs.")
        ) {
            if manager.isUnlocked {
                HStack(spacing: 8) {
                    Button {
                        startNewEntry()
                    } label: {
                        Label(tr("Nouvel identifiant"), systemImage: "plus")
                    }
                    .buttonStyle(HubButtonStyle(primary: true))

                    Button {
                        unlockPassword = ""
                        editingDraft = nil
                        selectedUUID = nil
                        manager.lock()
                    } label: {
                        Label(tr("Verrouiller"), systemImage: "lock.fill")
                    }
                    .buttonStyle(HubButtonStyle())
                }
            } else if manager.hasConfiguredVault && !manager.recentDatabases.isEmpty {
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        showAddVaultPanel.toggle()
                        createMode = false
                    }
                } label: {
                    Label(showAddVaultPanel ? tr("Mes coffres") : tr("Ajouter / Créer un coffre"),
                          systemImage: showAddVaultPanel ? "list.bullet" : "plus")
                }
                .buttonStyle(HubButtonStyle())
            }
        } content: {
            if let pending = manager.pendingAssociation {
                pairingCard(pending)
            }
            if let passkey = manager.pendingPasskey {
                passkeyCard(passkey)
            }
            if let err = manager.errorMessage, !err.isEmpty, manager.isUnlocked || showAddVaultPanel {
                HubCard(padding: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(HubTheme.red)
                        Text(err)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(HubTheme.text)
                        Spacer()
                        Button(tr("Fermer")) { manager.errorMessage = nil }
                            .buttonStyle(HubButtonStyle())
                    }
                }
            }

            if !manager.isUnlocked {
                lockedHubContent
            } else {
                HubSegmentedTabs(tabs: Tab.allCases, selection: $tab)

                switch tab {
                case .vault:     vaultHubContent
                case .totp:      totpHubContent
                case .generator: generatorHubContent
                case .audit:     auditHubContent
                case .settings:  vaultSettingsHubContent
                }
            }
        }
        .onAppear {
            manager.setTotpTickerActive(true)
            manager.checkBiometricAvailability()
            showPasswordFallback = false
            manager.biometricFallbackRequested = false
            manager.refreshBrowserStatuses()
            manager.refreshSSHKeys()
            if !manager.isRuntimeReady && !manager.isInstallingRuntime {
                manager.installRuntimeIfNeeded()
            }
            if manager.generatedPassword.isEmpty {
                manager.regeneratePassword()
            }
            syncVaultSettingsDraft()
        }
        .onDisappear {
            manager.setTotpTickerActive(false)
        }
        .onChange(of: manager.databaseInfo) { _, _ in
            syncVaultSettingsDraft()
        }
        .onChange(of: manager.isUnlocked) { _, unlocked in
            if unlocked {
                unlockPassword = ""
                showPasswordFallback = false
            }
        }
        .alert(tr("Nouveau dossier"), isPresented: $showAddGroupAlert) {
            TextField(tr("Nom du dossier"), text: $newGroupName)
            Button(tr("Créer")) {
                let trimmed = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    let parent: String? = {
                        if case .group(let gu) = sidebarFilter { return gu }
                        return manager.databaseInfo?.rootGroupUuid
                    }()
                    manager.addGroup(name: trimmed, parentUuid: parent)
                }
                newGroupName = ""
            }
            Button(tr("Annuler"), role: .cancel) { newGroupName = "" }
        }
    }

    // MARK: - Locked / Onboarding Content

    @ViewBuilder
    private var lockedHubContent: some View {
        if !manager.isRuntimeReady {
            HubCard(padding: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(HubTheme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("Préparation du moteur de chiffrement local…"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(HubTheme.text)
                        Text(manager.runtimeStatusText.isEmpty ? tr("Installation automatique des composants de sécurité.") : manager.runtimeStatusText)
                            .font(.system(size: 12.5))
                            .foregroundColor(HubTheme.secondary)
                    }
                    Spacer()
                    if manager.isInstallingRuntime {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(tr("Relancer")) { manager.installRuntimeIfNeeded() }
                            .buttonStyle(HubButtonStyle(primary: true))
                    }
                }
            }
        }

        let hasSaved = manager.hasConfiguredVault && !manager.recentDatabases.isEmpty

        if showAddVaultPanel || !hasSaved {
            addOrCreateVaultSection(hasSaved: hasSaved)
        } else {
            savedVaultsSection
        }
    }

    private var savedVaultsSection: some View {
        let bioReady = !manager.dbPath.isEmpty
            && manager.unlockMode == .touchID
            && manager.touchIDAvailable
            && manager.hasSavedBiometricSecret(for: manager.dbPath)
        let showPasswordField = manager.dbPath.isEmpty || !bioReady || showPasswordFallback || manager.biometricFallbackRequested
        let activeVaultTitle = manager.dbPath.isEmpty
            ? tr("Aucun coffre sélectionné")
            : URL(fileURLWithPath: manager.dbPath).deletingPathExtension().lastPathComponent
        let autoLockLabel = manager.autoLockMinutes == 0 ? tr("Jamais") : "\(manager.autoLockMinutes) min"

        return HubCard(padding: 34) {
            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(HubTheme.field)
                        .frame(width: 56, height: 56)
                    Circle()
                        .strokeBorder(HubTheme.line, lineWidth: 1)
                        .frame(width: 56, height: 56)
                    Image(systemName: bioReady ? "touchid" : "lock.fill")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundColor(HubTheme.text)
                }

                VStack(spacing: 5) {
                    Text(tr("Mots de passe verrouillés"))
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(HubTheme.text)
                    Text(tr("Déverrouillez votre coffre avec Touch ID ou le mot de passe maître."))
                        .font(.system(size: 13))
                        .foregroundColor(HubTheme.secondary)
                        .multilineTextAlignment(.center)
                }

                Menu {
                    if !manager.recentDatabases.isEmpty {
                        ForEach(manager.recentDatabases, id: \.self) { path in
                            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                            Button {
                                unlockPassword = ""
                                manager.selectExistingDatabase(path: path)
                            } label: {
                                if manager.dbPath == path {
                                    Label(name, systemImage: "checkmark")
                                } else {
                                    Text(name)
                                }
                            }
                        }
                        Divider()
                    }
                    if manager.touchIDAvailable {
                        Toggle(tr("Déverrouillage Touch ID"), isOn: Binding(
                            get: { manager.unlockMode == .touchID },
                            set: { manager.unlockMode = $0 ? .touchID : .fullPassword }
                        ))
                    }
                    Button {
                        addExistingPath = ""
                        addExistingKeyfile = ""
                        createMode = false
                        showAddVaultPanel = true
                    } label: {
                        Label(tr("Ajouter ou créer un coffre…"), systemImage: "plus")
                    }
                    if !manager.dbPath.isEmpty {
                        Divider()
                        Button(tr("Retirer ce coffre de la liste"), role: .destructive) {
                            let target = manager.dbPath
                            unlockPassword = ""
                            manager.removeRecentDatabase(target)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "externaldrive.badge.checkmark")
                            .font(.system(size: 10.5))
                        Text(activeVaultTitle)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(HubTheme.muted)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(HubTheme.field))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                if let err = manager.errorMessage, !err.isEmpty {
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundColor(HubTheme.red)
                        .multilineTextAlignment(.center)
                }

                if showPasswordField {
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            SecureField(tr("Mot de passe maître…"), text: $unlockPassword)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13.5))
                                .padding(.horizontal, 13)
                                .frame(height: 36)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(HubTheme.field))
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.09)))
                                .onSubmit {
                                    guard !unlockPassword.isEmpty else { return }
                                    manager.unlock(password: unlockPassword, saveForTouchID: manager.unlockMode == .touchID)
                                }

                            Button {
                                manager.unlock(password: unlockPassword, saveForTouchID: manager.unlockMode == .touchID)
                            } label: {
                                Label(
                                    manager.isBusy ? tr("Ouverture…") : tr("Déverrouiller"),
                                    systemImage: "lock.open.fill"
                                )
                            }
                            .buttonStyle(HubButtonStyle(primary: true))
                            .disabled(unlockPassword.isEmpty || manager.isBusy || !manager.isRuntimeReady || manager.dbPath.isEmpty)
                        }
                        .frame(maxWidth: 420)

                        if bioReady {
                            Button(tr("Déverrouiller avec Touch ID")) {
                                showPasswordFallback = false
                                manager.biometricFallbackRequested = false
                                manager.unlockWithTouchID()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(HubTheme.secondary)
                        } else if !manager.dbPath.isEmpty && manager.unlockMode == .touchID && manager.touchIDAvailable {
                            Text(tr("Saisissez votre mot de passe 1× pour mémoriser Touch ID sur cette version."))
                                .font(.system(size: 11.5))
                                .foregroundColor(HubTheme.muted)
                        }
                    }
                } else {
                    VStack(spacing: 9) {
                        Button {
                            manager.unlockWithTouchID()
                        } label: {
                            Label(
                                (manager.isBusy || manager.isAuthenticatingTouchID) ? tr("Vérification…") : tr("Déverrouiller avec Touch ID"),
                                systemImage: "touchid"
                            )
                        }
                        .buttonStyle(HubButtonStyle(primary: true))
                        .disabled(manager.isBusy || manager.isAuthenticatingTouchID || !manager.isRuntimeReady)

                        Button(tr("Saisir le mot de passe maître")) {
                            showPasswordFallback = true
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(HubTheme.secondary)
                    }
                }

                Text(tr("Verrouillage automatique (comme Presse-papier) : %1$@", autoLockLabel))
                    .font(.system(size: 11.5))
                    .foregroundColor(HubTheme.muted)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func addOrCreateVaultSection(hasSaved: Bool) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Button {
                    createMode = false
                } label: {
                    Text(tr("Ouvrir un coffre (.kdbx)"))
                }
                .buttonStyle(HubButtonStyle(primary: !createMode))

                Button {
                    createMode = true
                } label: {
                    Text(tr("Créer un nouveau coffre"))
                }
                .buttonStyle(HubButtonStyle(primary: createMode))

                Spacer()
            }

            if !createMode {
                HubCard(padding: 20) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(tr("Importer un coffre existant"))
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(HubTheme.text)
                        Text(tr("Compatible avec vos fichiers .kdbx existants, Passkeys, codes TOTP et extensions navigateur."))
                            .font(.system(size: 13))
                            .foregroundColor(HubTheme.secondary)

                        if let detected = manager.detectedDefaultVaultPath {
                            HStack {
                                Text(tr("Coffre détecté : %1$@", URL(fileURLWithPath: detected).lastPathComponent))
                                    .font(.system(size: 13, weight: .medium))
                                Spacer()
                                Button(tr("Ouvrir ce coffre")) {
                                    manager.selectExistingDatabase(path: detected)
                                    showAddVaultPanel = false
                                }
                                .buttonStyle(HubButtonStyle(primary: true))
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
                        }

                        HStack(spacing: 10) {
                            HubField(placeholder: tr("Chemin vers votre fichier .kdbx…"), text: $addExistingPath)
                            Button(tr("Parcourir…")) {
                                NSApp.activate(ignoringOtherApps: true)
                                let p = NSOpenPanel()
                                if let kdbx = UTType(filenameExtension: "kdbx") {
                                    p.allowedContentTypes = [kdbx, .data]
                                }
                                if p.runModal() == .OK, let url = p.url {
                                    addExistingPath = url.path
                                }
                            }
                            .buttonStyle(HubButtonStyle())
                        }

                        HStack(spacing: 10) {
                            HubField(placeholder: tr("Fichier clé optionnel (.keyx / .key)…"), text: $addExistingKeyfile)
                            Button(tr("Choisir clé…")) {
                                NSApp.activate(ignoringOtherApps: true)
                                let p = NSOpenPanel()
                                if p.runModal() == .OK, let url = p.url {
                                    addExistingKeyfile = url.path
                                }
                            }
                            .buttonStyle(HubButtonStyle())
                        }

                        HStack {
                            Spacer()
                            Button(tr("Ajouter ce coffre")) {
                                let trimmed = addExistingPath.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty else { return }
                                manager.selectExistingDatabase(path: trimmed, keyfile: addExistingKeyfile.isEmpty ? nil : addExistingKeyfile)
                                addExistingPath = ""
                                addExistingKeyfile = ""
                                showAddVaultPanel = false
                            }
                            .buttonStyle(HubButtonStyle(primary: true))
                            .disabled(addExistingPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            } else {
                HubCard(padding: 20) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(tr("Créer un nouveau coffre chiffré"))
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(HubTheme.text)

                        HStack(spacing: 10) {
                            HubField(placeholder: tr("Nom du coffre"), text: $newDbName)
                            HubField(placeholder: tr("Description (optionnel)"), text: $newDbDesc)
                        }

                        HStack(spacing: 10) {
                            HubField(placeholder: tr("Emplacement du fichier .kdbx"), text: $newDbPath)
                            Button(tr("Choisir…")) {
                                NSApp.activate(ignoringOtherApps: true)
                                let p = NSSavePanel()
                                p.nameFieldStringValue = "Coffre.kdbx"
                                if p.runModal() == .OK, let url = p.url {
                                    newDbPath = url.path
                                }
                            }
                            .buttonStyle(HubButtonStyle())
                        }

                        HStack(spacing: 10) {
                            SecureField(tr("Mot de passe maître"), text: $newDbPassword)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .padding(.horizontal, 12)
                                .frame(height: 36)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(HubTheme.field))
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.1)))

                            SecureField(tr("Confirmer"), text: $newDbConfirm)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .padding(.horizontal, 12)
                                .frame(height: 36)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(HubTheme.field))
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.1)))

                            Button {
                                let pw = manager.generateQuickPassword()
                                newDbPassword = pw
                                newDbConfirm = pw
                                manager.copySecret(pw, label: tr("Mot de passe maître"))
                            } label: {
                                Label(tr("Générer"), systemImage: "die.face.5")
                            }
                            .buttonStyle(HubButtonStyle())
                        }

                        HStack {
                            Toggle(tr("Créer aussi un fichier clé associé (.keyx)"), isOn: $createWithKeyfile)
                                .toggleStyle(.switch)
                                .font(.system(size: 13))
                            Spacer()
                            Button(tr("Créer & Déverrouiller")) {
                                let kf: String?
                                if createWithKeyfile {
                                    let p = (newDbPath as NSString).deletingPathExtension + ".keyx"
                                    manager.createKeyfile(at: p)
                                    kf = p
                                } else {
                                    kf = nil
                                }
                                manager.createDatabase(
                                    path: newDbPath,
                                    name: newDbName,
                                    description: newDbDesc,
                                    password: newDbPassword,
                                    keyfile: kf
                                )
                                showAddVaultPanel = false
                                createMode = false
                            }
                            .buttonStyle(HubButtonStyle(primary: true))
                            .disabled(newDbPassword.isEmpty || newDbPassword != newDbConfirm || !manager.isRuntimeReady)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 1. Vault Split Workspace

    @ViewBuilder
    private var vaultHubContent: some View {
        // Toolbar: Search + Filter pills (aligned with Notch Passwords & Clipboard)
        HubCard(padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    HubField(placeholder: tr("Rechercher un site, identifiant, note ou tag…"), text: $searchText)
                    Button {
                        showAddGroupAlert = true
                    } label: {
                        Label(tr("Nouveau dossier"), systemImage: "folder.badge.plus")
                    }
                    .buttonStyle(HubButtonStyle())
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        filterChip(tr("Tous"), count: manager.entries.filter { !$0.isTrashed }.count, filter: .all)
                        filterChip("Passkeys", count: manager.entries.filter { !$0.isTrashed && $0.isPasskey }.count, filter: .passkeys)
                        filterChip("2FA", count: manager.entries.filter { !$0.isTrashed && !($0.otpUri ?? "").isEmpty }.count, filter: .withTotp)
                        filterChip(tr("Faibles"), count: manager.entries.filter { !$0.isTrashed && !$0.password.isEmpty && $0.strength == .weak }.count, filter: .weak)
                        ForEach(manager.groups.filter { !$0.isRoot && !$0.isRecycleBin }) { grp in
                            filterChip(grp.name, count: grp.entryCount, filter: .group(grp.uuid))
                        }
                        filterChip(tr("Corbeille"), count: manager.entries.filter(\.isTrashed).count, filter: .recycleBin)
                    }
                }
            }
        }

        HStack(alignment: .top, spacing: 12) {
            // Left Entries List
            HubCard(padding: 0) {
                if sidebarFilter == .recycleBin && !filteredEntries.isEmpty {
                    HStack {
                        Text(tr("Corbeille (%1$@)", filteredEntries.count))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(HubTheme.secondary)
                        Spacer()
                        Button(tr("Vider la corbeille")) { manager.emptyRecycleBin() }
                            .buttonStyle(HubButtonStyle())
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    HubDivider()
                }

                if filteredEntries.isEmpty {
                    HubEmptyState(text: tr("Aucun identifiant dans cette vue."))
                        .frame(minHeight: 320)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(filteredEntries.enumerated()), id: \.element.id) { idx, entry in
                                if idx > 0 { HubDivider() }
                                hubEntryRow(entry)
                            }
                        }
                    }
                    .frame(minHeight: 340, maxHeight: 560)
                }
            }
            .frame(width: 310)

            // Right Inspector / Editor
            if editingDraft != nil {
                entryEditorCard
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            } else if let entry = selectedEntry {
                entryInspectorCard(entry)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            } else {
                HubCard(padding: 24) {
                    VStack(spacing: 12) {
                        Image(systemName: "key.shield.fill")
                            .font(.system(size: 30, weight: .light))
                            .foregroundColor(vaultPurple)
                        Text(tr("Sélectionne un identifiant ou crée-en un nouveau"))
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundColor(HubTheme.text)
                    }
                    .frame(maxWidth: .infinity, minHeight: 280)
                }
            }
        }
    }

    private func filterChip(_ title: String, count: Int, filter: KeePassSidebarFilter) -> some View {
        let active = sidebarFilter == filter
        return Button {
            sidebarFilter = filter
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10, design: .monospaced))
                        .opacity(0.75)
                }
            }
            .foregroundColor(active ? Color(hex: "#0A0B0E") : HubTheme.body)
            .padding(.horizontal, 9)
            .frame(height: 25)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(active ? Color(hex: "#F5F6F8") : Color.white.opacity(0.055)))
        }
        .buttonStyle(.plain)
    }

    private func hubEntryRow(_ entry: KeePassEntry) -> some View {
        let isSelected = editingDraft == nil && selectedEntry?.uuid == entry.uuid
        return Button {
            editingDraft = nil
            revealPassword = false
            selectedUUID = entry.uuid
            manager.markActivity()
        } label: {
            HStack(spacing: 9) {
                Group {
                    if let img = entry.iconImage {
                        Image(nsImage: img).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    } else {
                        Text(String(entry.name.prefix(1)).uppercased())
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(Color(hex: "#D1D5DB"))
                    }
                }
                .frame(width: 24, height: 24)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(entry.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(HubTheme.text)
                            .lineLimit(1)
                        if entry.isPasskey {
                            Text("Passkey")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(Color(hex: "#D1D5DB"))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.white.opacity(0.09))
                                .clipShape(Capsule())
                        }
                    }
                    Text(entry.username.isEmpty ? entry.hostDisplay : entry.username)
                        .font(.system(size: 10.5))
                        .foregroundColor(HubTheme.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isSelected ? Color.white.opacity(0.095) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Inspector Card

    private func entryInspectorCard(_ entry: KeePassEntry) -> some View {
        let totp = manager.liveTOTP(for: entry, now: manager.totpTick)
        return HubCard(padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                // Header
                HStack(spacing: 14) {
                    Group {
                        if let img = entry.iconImage {
                            Image(nsImage: img).resizable().scaledToFit()
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        } else {
                            Text(String(entry.name.prefix(1)).uppercased())
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(vaultPurple)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .background(vaultPurple.opacity(0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.name)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(HubTheme.text)
                        Text(entry.hostDisplay.isEmpty ? entry.groupPath : entry.hostDisplay)
                            .font(.system(size: 13))
                            .foregroundColor(HubTheme.secondary)
                    }

                    Spacer()

                    Button {
                        manager.performAutoType(for: entry)
                    } label: {
                        Label(tr("Saisie auto"), systemImage: "keyboard")
                    }
                    .buttonStyle(HubButtonStyle())

                    Button {
                        revealEditorPassword = false
                        editingDraft = KeePassEntryDraft(from: entry)
                    } label: {
                        Label(tr("Modifier"), systemImage: "pencil")
                    }
                    .buttonStyle(HubButtonStyle(primary: true))
                }

                HubDivider()

                // Username
                if !entry.username.isEmpty {
                    inspectorFieldRow(
                        label: tr("Identifiant"),
                        value: entry.username,
                        tag: "u:\(entry.uuid)"
                    ) {
                        manager.copySecret(entry.username, label: tr("Identifiant"))
                        flashField("u:\(entry.uuid)")
                    }
                    HubDivider()
                }

                // Password
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tr("MOT DE PASSE"))
                            .font(.system(size: 11, weight: .bold))
                            .tracking(0.6)
                            .foregroundColor(HubTheme.secondary)
                        Text(entry.password.isEmpty ? "—" : (revealPassword ? entry.password : String(repeating: "•", count: min(18, max(8, entry.password.count)))))
                            .font(.system(size: 14, weight: .medium, design: .monospaced))
                            .foregroundColor(HubTheme.text)
                            .textSelection(.enabled)
                        HStack(spacing: 6) {
                            Circle().fill(Color.white.opacity(0.5)).frame(width: 6, height: 6)
                            Text("\(entry.strength.label) · \(Int(round(entry.entropyBits))) bits")
                                .font(.system(size: 11))
                                .foregroundColor(HubTheme.secondary)
                        }
                    }
                    Spacer()
                    HubIconButton(symbol: revealPassword ? "eye.slash" : "eye", help: revealPassword ? tr("Masquer") : tr("Afficher")) {
                        revealPassword.toggle()
                    }
                    Button(copiedFieldTag == "p:\(entry.uuid)" ? tr("Copié ✓") : tr("Copier")) {
                        manager.copySecret(entry.password, label: tr("Mot de passe"))
                        flashField("p:\(entry.uuid)")
                    }
                    .buttonStyle(HubButtonStyle(primary: true))
                    .disabled(entry.password.isEmpty)
                }

                // 2FA TOTP
                if let totp {
                    HubDivider()
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tr("CODE 2FA EN DIRECT"))
                                .font(.system(size: 11, weight: .bold))
                                .tracking(0.6)
                                .foregroundColor(HubTheme.secondary)
                            HStack(spacing: 10) {
                                Text(totp.code)
                                    .font(.system(size: 22, weight: .bold, design: .monospaced))
                                    .foregroundColor(HubTheme.green)
                                Text(tr("Expire dans %1$@s", totp.remaining))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(totp.remaining <= 6 ? HubTheme.accent : HubTheme.secondary)
                            }
                        }
                        Spacer()
                        Button(copiedFieldTag == "t:\(entry.uuid)" ? tr("Copié ✓") : tr("Copier 2FA")) {
                            manager.copyTOTP(for: entry)
                            flashField("t:\(entry.uuid)")
                        }
                        .buttonStyle(HubButtonStyle())
                    }
                }

                // URL
                if !entry.url.isEmpty {
                    HubDivider()
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(tr("SITE WEB"))
                                .font(.system(size: 11, weight: .bold))
                                .tracking(0.6)
                                .foregroundColor(HubTheme.secondary)
                            Text(entry.url)
                                .font(.system(size: 13.5))
                                .foregroundColor(HubTheme.accent)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button(tr("Ouvrir")) {
                            let s = entry.url.contains("://") ? entry.url : "https://\(entry.url)"
                            if let url = URL(string: s) { NSWorkspace.shared.open(url) }
                        }
                        .buttonStyle(HubButtonStyle())
                    }
                }

                // Passkey info
                if entry.isPasskey {
                    HubDivider()
                    HStack(spacing: 10) {
                        Image(systemName: "person.badge.key.fill")
                            .foregroundColor(Color(hex: "#E5E7EB"))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("Clé d’accès (Passkey WebAuthn)"))
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("\(entry.passkeyRpId ?? "")\(entry.passkeyUsername.map { " · \($0)" } ?? "")")
                                .font(.system(size: 11.5))
                                .foregroundColor(HubTheme.secondary)
                        }
                        Spacer()
                    }
                }

                // Notes
                if !entry.notes.isEmpty {
                    HubDivider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("NOTES")
                            .font(.system(size: 11, weight: .bold))
                            .tracking(0.6)
                            .foregroundColor(HubTheme.secondary)
                        Text(entry.notes)
                            .font(.system(size: 13.5))
                            .foregroundColor(HubTheme.body)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                // Footer Actions
                HubDivider()
                HStack(spacing: 10) {
                    if entry.isTrashed {
                        Button(tr("Restaurer")) {
                            manager.restoreEntry(uuid: entry.uuid)
                        }
                        .buttonStyle(HubButtonStyle())
                        Spacer()
                        Button(tr("Supprimer définitivement")) {
                            manager.deleteEntry(uuid: entry.uuid, permanent: true)
                            selectedUUID = nil
                        }
                        .buttonStyle(HubButtonStyle())
                        .foregroundColor(HubTheme.red)
                    } else {
                        Button(tr("Dupliquer")) {
                            manager.duplicateEntry(uuid: entry.uuid)
                        }
                        .buttonStyle(HubButtonStyle())
                        Spacer()
                        Button(tr("Mettre à la corbeille")) {
                            manager.deleteEntry(uuid: entry.uuid, permanent: false)
                            selectedUUID = nil
                        }
                        .buttonStyle(HubButtonStyle())
                        .foregroundColor(HubTheme.red)
                    }
                }
            }
        }
    }

    private func inspectorFieldRow(label: String, value: String, tag: String, onCopy: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(label.uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.6)
                    .foregroundColor(HubTheme.secondary)
                Text(value)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(HubTheme.text)
                    .textSelection(.enabled)
            }
            Spacer()
            Button(copiedFieldTag == tag ? tr("Copié ✓") : tr("Copier"), action: onCopy)
                .buttonStyle(HubButtonStyle())
        }
    }

    // MARK: - Native Entry Editor

    private var entryEditorCard: some View {
        let draftBinding = Binding<KeePassEntryDraft>(
            get: { editingDraft ?? KeePassEntryDraft(groupUuid: manager.databaseInfo?.rootGroupUuid ?? "") },
            set: { editingDraft = $0 }
        )
        let isNew = editingDraft?.uuid == nil
        let activeGroups = manager.groups.filter { !$0.isRecycleBin }

        return HubCard(padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(isNew ? tr("Nouvel identifiant") : tr("Modifier l’identifiant"))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(HubTheme.text)
                    Spacer()
                    Button(tr("Annuler")) { editingDraft = nil }
                        .buttonStyle(HubButtonStyle())
                    Button(tr("Enregistrer")) {
                        guard let draft = editingDraft else { return }
                        manager.saveEntry(draft: draft) { ok in
                            if ok { editingDraft = nil }
                        }
                    }
                    .buttonStyle(HubButtonStyle(primary: true))
                    .disabled(draftBinding.wrappedValue.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                HubDivider()

                VStack(alignment: .leading, spacing: 12) {
                    editorRow(tr("Titre")) {
                        HubField(placeholder: tr("Ex : Google, GitHub, Banque…"), text: draftBinding.title)
                    }
                    editorRow(tr("Identifiant / Email")) {
                        HubField(placeholder: tr("nom@domaine.com"), text: draftBinding.username)
                    }
                    editorRow(tr("Mot de passe")) {
                        HStack(spacing: 8) {
                            Group {
                                if revealEditorPassword {
                                    HubField(placeholder: tr("Mot de passe"), text: draftBinding.password)
                                } else {
                                    SecureField(tr("Mot de passe"), text: draftBinding.password)
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 13))
                                        .padding(.horizontal, 12)
                                        .frame(height: 34)
                                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(HubTheme.field))
                                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.1)))
                                }
                            }
                            HubIconButton(symbol: revealEditorPassword ? "eye.slash" : "eye", help: tr("Afficher / Masquer")) {
                                revealEditorPassword.toggle()
                            }
                            Button(tr("Générer")) {
                                draftBinding.password.wrappedValue = manager.generateQuickPassword()
                            }
                            .buttonStyle(HubButtonStyle())
                        }
                    }
                    editorRow(tr("Site web (URL)")) {
                        HubField(placeholder: "https://…", text: draftBinding.url)
                    }
                    editorRow(tr("Dossier")) {
                        Picker(tr("Dossier"), selection: draftBinding.groupUuid) {
                            ForEach(activeGroups) { g in
                                Text(g.name).tag(g.uuid)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    editorRow(tr("Clé 2FA / otpauth://")) {
                        HubField(placeholder: tr("otpauth://totp/... ou clé Base32"), text: draftBinding.otpUri)
                    }
                    editorRow("Tags") {
                        HubField(placeholder: tr("perso, travail, dev…"), text: draftBinding.tagsText)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Notes")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(HubTheme.secondary)
                        TextEditor(text: draftBinding.notes)
                            .font(.system(size: 13.5))
                            .scrollContentBackground(.hidden)
                            .padding(10)
                            .frame(minHeight: 90)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(HubTheme.field))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(HubTheme.line))
                    }
                }
            }
        }
    }

    private func editorRow<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 14) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(HubTheme.secondary)
                .frame(width: 145, alignment: .leading)
            control()
        }
    }

    // MARK: - 2. 2FA Codes Tab

    @ViewBuilder
    private var totpHubContent: some View {
        let entriesWithTotp = manager.entries.filter { !$0.isTrashed && !($0.otpUri ?? "").isEmpty }
        if entriesWithTotp.isEmpty {
            HubCard {
                HubEmptyState(text: tr("Aucun code 2FA configuré dans ce coffre."))
            }
        } else {
            HubCard(padding: 0) {
                ForEach(Array(entriesWithTotp.enumerated()), id: \.element.id) { idx, entry in
                    if idx > 0 { HubDivider() }
                    let totp = manager.liveTOTP(for: entry, now: manager.totpTick)
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.name)
                                .font(.system(size: 12.5, weight: .semibold))
                            Text(entry.username.isEmpty ? entry.hostDisplay : entry.username)
                                .font(.system(size: 11))
                                .foregroundColor(HubTheme.secondary)
                        }
                        Spacer()
                        if let totp {
                            Text(totp.code)
                                .font(.system(size: 16, weight: .bold, design: .monospaced))
                                .foregroundColor(Color(hex: "#F5F6F8"))
                            Text("\(totp.remaining)s")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundColor(totp.remaining <= 6 ? HubTheme.text : HubTheme.secondary)
                                .frame(width: 30)
                            Button(copiedFieldTag == "tab2fa:\(entry.uuid)" ? tr("Copié ✓") : tr("Copier")) {
                                manager.copyTOTP(for: entry)
                                flashField("tab2fa:\(entry.uuid)")
                            }
                            .buttonStyle(HubButtonStyle(primary: true))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    // MARK: - 3. Generator Tab

    private var generatorHubContent: some View {
        let strength = KeePassStrength.evaluate(manager.generatedPassword)
        let bits = Int(round(KeePassStrength.entropyBits(for: manager.generatedPassword)))
        return VStack(alignment: .leading, spacing: 18) {
            HubCard(padding: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Text(manager.generatedPassword.isEmpty ? "…" : manager.generatedPassword)
                            .font(.system(size: 18, weight: .bold, design: .monospaced))
                            .foregroundColor(HubTheme.text)
                            .textSelection(.enabled)
                        Spacer()
                        Button {
                            manager.regeneratePassword()
                        } label: {
                            Label(tr("Régénérer"), systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(HubButtonStyle())

                        Button(copiedFieldTag == "gen" ? tr("Copié ✓") : tr("Copier")) {
                            manager.copySecret(manager.generatedPassword, label: tr("Mot de passe généré"))
                            flashField("gen")
                        }
                        .buttonStyle(HubButtonStyle(primary: true))
                    }

                    HStack(spacing: 10) {
                        ProgressView(value: min(1.0, Double(bits) / 110.0))
                            .tint(Color(hex: "#F5F6F8"))
                        Text("\(strength.label) · \(bits) bits")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color(hex: "#D1D5DB"))
                    }
                }
            }

            HubCard(padding: 20) {
                VStack(alignment: .leading, spacing: 14) {
                    Picker(tr("Mode"), selection: $manager.generatorConfig.isPassphrase) {
                        Text(tr("Mot de passe aléatoire")).tag(false)
                        Text(tr("Phrase secrète (mots)")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: manager.generatorConfig.isPassphrase) { _, _ in
                        manager.regeneratePassword()
                    }

                    HubDivider()

                    if manager.generatorConfig.isPassphrase {
                        HubRow(title: tr("Nombre de mots"), detail: tr("%1$@ mots", manager.generatorConfig.wordCount)) {
                            Stepper("", value: $manager.generatorConfig.wordCount, in: 3...20)
                                .labelsHidden()
                                .onChange(of: manager.generatorConfig.wordCount) { _, _ in manager.regeneratePassword() }
                        }
                        HubDivider()
                        HubRow(title: tr("Majuscule sur chaque mot"), detail: tr("Améliore la lisibilité")) {
                            Toggle("", isOn: $manager.generatorConfig.capitalize)
                                .toggleStyle(.switch).labelsHidden()
                                .onChange(of: manager.generatorConfig.capitalize) { _, _ in manager.regeneratePassword() }
                        }
                    } else {
                        HubRow(title: tr("Longueur"), detail: tr("%1$@ caractères", manager.generatorConfig.length)) {
                            Slider(value: Binding(
                                get: { Double(manager.generatorConfig.length) },
                                set: {
                                    manager.generatorConfig.length = Int($0.rounded())
                                    manager.regeneratePassword()
                                }
                            ), in: 8...64, step: 1)
                            .frame(width: 220)
                        }
                        HubDivider()
                        HubRow(title: tr("Majuscules (A–Z)")) {
                            Toggle("", isOn: $manager.generatorConfig.useUpper)
                                .toggleStyle(.switch).labelsHidden()
                                .onChange(of: manager.generatorConfig.useUpper) { _, _ in manager.regeneratePassword() }
                        }
                        HubDivider()
                        HubRow(title: tr("Chiffres (0–9)")) {
                            Toggle("", isOn: $manager.generatorConfig.useDigits)
                                .toggleStyle(.switch).labelsHidden()
                                .onChange(of: manager.generatorConfig.useDigits) { _, _ in manager.regeneratePassword() }
                        }
                        HubDivider()
                        HubRow(title: tr("Symboles (!@#…)")) {
                            Toggle("", isOn: $manager.generatorConfig.useSpecial)
                                .toggleStyle(.switch).labelsHidden()
                                .onChange(of: manager.generatorConfig.useSpecial) { _, _ in manager.regeneratePassword() }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 4. Security Audit Tab

    @ViewBuilder
    private var auditHubContent: some View {
        let report = manager.computeHealthReport()
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                auditMetric("Total", "\(report.totalCount)", "#F5F6F8")
                auditMetric(tr("Faibles"), "\(report.weakEntries.count)", report.weakEntries.isEmpty ? "#D1D5DB" : "#FF453A")
                auditMetric(tr("Réutilisés"), "\(report.reusedGroups.flatMap { $0 }.count)", report.reusedGroups.isEmpty ? "#D1D5DB" : "#FF453A")
                auditMetric(tr("Expirés"), "\(report.expiredEntries.count)", report.expiredEntries.isEmpty ? "#D1D5DB" : "#FF453A")
                auditMetric(tr("Fuites"), "\(report.pwnedCounts.count)", report.pwnedCounts.isEmpty ? "#D1D5DB" : "#FF453A")
            }

            HubCard(padding: 18) {
                HubRow(
                    title: tr("Vérification des fuites de données (HIBP)"),
                    detail: tr("Vérifie les mots de passe compromis de façon anonyme via empreinte SHA-1 partielle.")
                ) {
                    Button(manager.isCheckingHIBP ? tr("Analyse…") : tr("Lancer l’audit")) {
                        manager.runHIBPAudit()
                    }
                    .buttonStyle(HubButtonStyle(primary: true))
                    .disabled(manager.isCheckingHIBP)
                }
            }

            if !report.weakEntries.isEmpty || !report.reusedGroups.isEmpty || !report.pwnedCounts.isEmpty {
                HubCard(padding: 0) {
                    let flagged = (report.weakEntries + report.reusedGroups.flatMap { $0 })
                    ForEach(Array(flagged.prefix(30).enumerated()), id: \.offset) { idx, entry in
                        if idx > 0 { HubDivider() }
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name).font(.system(size: 13.5, weight: .semibold))
                                Text(entry.username.isEmpty ? entry.hostDisplay : entry.username)
                                    .font(.system(size: 12)).foregroundColor(HubTheme.secondary)
                            }
                            Spacer()
                            Button(tr("Corriger")) {
                                selectedUUID = entry.uuid
                                editingDraft = KeePassEntryDraft(from: entry)
                                tab = .vault
                            }
                            .buttonStyle(HubButtonStyle())
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                    }
                }
            } else {
                HubCard(padding: 18) {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 20))
                            .foregroundColor(HubTheme.green)
                        Text(tr("Excellente hygiène : aucun mot de passe faible ou réutilisé détecté."))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(HubTheme.text)
                    }
                }
            }
        }
    }

    private func auditMetric(_ label: String, _ value: String, _ hex: String) -> some View {
        HubCard(padding: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(value)
                    .font(.system(size: 24, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(hex: hex))
                Text(label)
                    .font(.system(size: 12.5))
                    .foregroundColor(HubTheme.secondary)
            }
        }
    }

    // MARK: - 5. Vaults & Browser Settings Tab

    private var vaultSettingsHubContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            HubCard(padding: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HubRow(
                        title: tr("Extensions Navigateur (Passkeys & Remplissage auto)"),
                        detail: tr("Relie Chrome, Brave, Arc, Edge, Vivaldi et Firefox directement à votre coffre.")
                    ) {
                        Toggle("", isOn: Binding(
                            get: { manager.browserEnabled },
                            set: { manager.setBrowserIntegrationEnabled($0) }
                        ))
                        .toggleStyle(.switch).labelsHidden()
                    }

                    HubDivider()

                    HStack(spacing: 8) {
                        ForEach(manager.browserStatuses.filter(\.appInstalled)) { st in
                            HStack(spacing: 6) {
                                Circle().fill(st.isConfigured ? HubTheme.green : HubTheme.accent).frame(width: 7, height: 7)
                                Text(st.name).font(.system(size: 12.5, weight: .medium))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.white.opacity(0.06)))
                        }
                        Spacer()
                        Button(tr("Configurer navigateurs")) {
                            manager.repairBrowserIntegration()
                        }
                        .buttonStyle(HubButtonStyle(primary: true))
                    }

                    if !manager.browserKeys.isEmpty {
                        HubDivider()
                        ForEach(manager.browserKeys) { bk in
                            HStack {
                                Text(bk.id).font(.system(size: 13, weight: .medium))
                                Spacer()
                                Button(tr("Révoquer")) { manager.removeBrowserKey(id: bk.id) }
                                    .buttonStyle(HubButtonStyle())
                                    .foregroundColor(HubTheme.red)
                            }
                        }
                    }
                }
            }

            HubCard(padding: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HubRow(title: tr("Verrouillage automatique"), detail: tr("Temps d’inactivité avant fermeture")) {
                        Picker("", selection: $manager.autoLockMinutes) {
                            Text("5 min").tag(5)
                            Text("15 min").tag(15)
                            Text("30 min").tag(30)
                            Text(tr("Jamais")).tag(0)
                        }
                        .labelsHidden()
                        .frame(width: 120)
                    }
                    HubDivider()
                    HubRow(title: tr("Effacer le presse-papier"), detail: tr("Nettoyage auto des secrets copiés")) {
                        Picker("", selection: $manager.clipboardClearSeconds) {
                            Text(tr("15 secondes")).tag(15)
                            Text(tr("30 secondes")).tag(30)
                            Text(tr("60 secondes")).tag(60)
                        }
                        .labelsHidden()
                        .frame(width: 140)
                    }
                    HubDivider()
                    HStack(spacing: 10) {
                        Button(tr("Importer CSV")) {
                            NSApp.activate(ignoringOtherApps: true)
                            let p = NSOpenPanel()
                            p.allowedContentTypes = [.commaSeparatedText, .plainText]
                            if p.runModal() == .OK, let u = p.url { manager.importCSV(from: u) }
                        }
                        .buttonStyle(HubButtonStyle())

                        Button(tr("Exporter CSV")) {
                            NSApp.activate(ignoringOtherApps: true)
                            let p = NSSavePanel()
                            p.nameFieldStringValue = "mots_de_passe.csv"
                            if p.runModal() == .OK, let u = p.url { manager.exportCSV(to: u) }
                        }
                        .buttonStyle(HubButtonStyle())

                        Button(tr("Sauvegarder (.kdbx)")) {
                            NSApp.activate(ignoringOtherApps: true)
                            let p = NSSavePanel()
                            p.nameFieldStringValue = "sauvegarde_coffre.kdbx"
                            if p.runModal() == .OK, let u = p.url { manager.backupDatabase(to: u.path) }
                        }
                        .buttonStyle(HubButtonStyle())

                        Spacer()

                        Button(tr("Changer de coffre")) {
                            unlockPassword = ""
                            editingDraft = nil
                            selectedUUID = nil
                            showAddVaultPanel = true
                            manager.lock()
                        }
                        .buttonStyle(HubButtonStyle())
                    }
                }
            }
        }
    }

    // MARK: - Browser Pairing / Passkey Cards

    private func pairingCard(_ req: KeePassPendingAssociation) -> some View {
        HubCard(padding: 18) {
            HStack(spacing: 14) {
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.system(size: 20))
                    .foregroundColor(vaultPurple)
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("Associer une extension navigateur"))
                        .font(.system(size: 14.5, weight: .bold))
                    Text(tr("Autorisez cet identifiant de connexion pour le remplissage automatique."))
                        .font(.system(size: 12.5))
                        .foregroundColor(HubTheme.secondary)
                }
                Spacer()
                HubField(placeholder: req.suggestedId, text: $pairingName)
                    .frame(width: 180)
                Button(tr("Autoriser")) {
                    manager.respondToAssociation(approved: true, customName: pairingName.isEmpty ? req.suggestedId : pairingName)
                    pairingName = ""
                }
                .buttonStyle(HubButtonStyle(primary: true))
                Button(tr("Refuser")) {
                    manager.respondToAssociation(approved: false)
                    pairingName = ""
                }
                .buttonStyle(HubButtonStyle())
            }
        }
    }

    private func passkeyCard(_ req: KeePassPendingPasskeyRequest) -> some View {
        let chosenUuid = req.resolvedUuid(preferred: selectedPasskeyUuid)
        return HubCard(padding: 18) {
            HStack(spacing: 12) {
                Image(systemName: "person.badge.key.fill")
                    .font(.system(size: 16))
                    .foregroundColor(Color(hex: "#E5E7EB"))
                VStack(alignment: .leading, spacing: 4) {
                    Text(req.isRegistration ? tr("Créer une clé d’accès (Passkey)") : tr("Connexion par Passkey"))
                        .font(.system(size: 14.5, weight: .bold))
                    Text("\(req.rpId)\(req.username.isEmpty ? "" : " · \(req.username)")")
                        .font(.system(size: 12.5))
                        .foregroundColor(HubTheme.secondary)
                }
                Spacer()
                if !req.isRegistration && req.candidates.count > 1 {
                    Picker(tr("Compte"), selection: Binding(
                        get: { chosenUuid },
                        set: { selectedPasskeyUuid = $0 }
                    )) {
                        ForEach(req.candidates) { cand in
                            Text(cand.username.isEmpty ? cand.title : cand.username).tag(cand.uuid)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
                Button(req.isRegistration ? tr("Enregistrer Passkey") : tr("Autoriser")) {
                    manager.respondToPasskey(approved: true, selectedUuid: chosenUuid)
                    selectedPasskeyUuid = ""
                }
                .buttonStyle(HubButtonStyle(primary: true))
                Button(tr("Refuser")) {
                    manager.respondToPasskey(approved: false)
                    selectedPasskeyUuid = ""
                }
                .buttonStyle(HubButtonStyle())
            }
        }
    }

    // MARK: - Helpers

    private func startNewEntry() {
        let grp: String
        if case .group(let gu) = sidebarFilter {
            grp = gu
        } else {
            grp = manager.databaseInfo?.rootGroupUuid ?? manager.groups.first?.uuid ?? ""
        }
        revealEditorPassword = false
        editingDraft = KeePassEntryDraft(
            groupUuid: grp,
            defaultUsername: manager.databaseInfo?.defaultUsername ?? ""
        )
        tab = .vault
    }

    private func flashField(_ tag: String) {
        copiedFieldTag = tag
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            if copiedFieldTag == tag { copiedFieldTag = nil }
        }
    }

    private func syncVaultSettingsDraft() {
        if let info = manager.databaseInfo {
            editDbName = info.name
            editDbDesc = info.description
            editDefaultUser = info.defaultUsername
        }
    }
}

#endif
