import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Complete KeePassXC View

struct KeePassView: View {
    @ObservedObject var state: AppState
    var embeddedInHub: Bool = false
    @ObservedObject private var manager = KeePassManager.shared
    @ObservedObject private var floating = FloatingWindowManager.shared

    @State private var workspaceTab: KeePassWorkspaceTab = .vault
    @State private var sidebarFilter: KeePassSidebarFilter = .all
    @State private var searchText = ""
    @State private var showSidebar = true

    @State private var activeDraft: KeePassEntryDraft? = nil
    @State private var editingUUID: String? = nil

    // Locked / Add / Create DB state
    @State private var showAddVaultPanel = false
    @State private var createMode = false
    @State private var unlockPassword = ""
    @State private var saveBioOnUnlock = false
    @State private var addExistingPath = ""
    @State private var addExistingKeyfile = ""
    @State private var newDbName = "Mon Coffre"
    @State private var newDbDesc = ""
    @State private var newDbPassword = ""
    @State private var newDbConfirm = ""
    @State private var newDbPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Coffre.kdbx").path
    @State private var createWithKeyfile = false

    // Group creation sheet
    @State private var showAddGroup = false
    @State private var newGroupName = ""

    // Pending browser pairing alias & Passkey candidate selection
    @State private var pairingName = ""
    @State private var selectedPasskeyUuid = ""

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
            base = manager.entries.filter { $0.isTrashed }
        }

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { e in
            e.title.lowercased().contains(q)
                || e.username.lowercased().contains(q)
                || e.url.lowercased().contains(q)
                || e.notes.lowercased().contains(q)
                || e.groupPath.lowercased().contains(q)
                || e.tags.contains { $0.lowercased().contains(q) }
        }
    }

    private var selectedExistingEntry: KeePassEntry? {
        guard let uuid = editingUUID else { return nil }
        return manager.entries.first { $0.uuid == uuid }
    }

    var body: some View {
        VStack(spacing: 0) {
            topHeaderBar

            if let pending = manager.pendingAssociation {
                pairingBanner(pending)
            }

            if let pk = manager.pendingPasskey {
                passkeyBanner(pk)
            }

            if let status = manager.statusMessage, !status.isEmpty {
                HStack(spacing: 6) {
                    Text(status)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.green)
                        .lineLimit(1)
                    Spacer()
                    Button(action: { manager.statusMessage = nil }) {
                        Image(systemName: "xmark").font(.system(size: 8.5)).foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
            }

            if let err = manager.errorMessage, !err.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.red)
                    Text(err)
                        .font(.system(size: 10))
                        .foregroundColor(.red)
                        .lineLimit(2)
                    Spacer()
                    Button(action: { manager.errorMessage = nil }) {
                        Image(systemName: "xmark").font(.system(size: 8.5)).foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
            }

            if !manager.isUnlocked {
                lockedOrCreateContent
            } else {
                unlockedWorkspace
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            manager.setTotpTickerActive(true)
            manager.refreshBrowserStatuses()
            if manager.generatedPassword.isEmpty {
                manager.regeneratePassword()
            }
        }
        .onDisappear {
            manager.setTotpTickerActive(false)
        }
    }

    // MARK: - Top Header

    private var topHeaderBar: some View {
        HStack(spacing: 8) {
            if !embeddedInHub {
                Label("KeePassXC", systemImage: "lock.shield.fill")
                    .font(.system(size: 13, weight: .bold))
            }

            if let info = manager.databaseInfo, manager.isUnlocked {
                Menu {
                    ForEach(manager.recentDatabases, id: \.self) { path in
                        Button(action: {
                            unlockPassword = ""
                            activeDraft = nil
                            editingUUID = nil
                            manager.lock()
                            manager.selectExistingDatabase(path: path)
                        }) {
                            HStack {
                                Text(URL(fileURLWithPath: path).lastPathComponent)
                                if path == manager.dbPath {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    Divider()
                    Button("Ajouter ou créer un coffre…") {
                        unlockPassword = ""
                        activeDraft = nil
                        editingUUID = nil
                        addExistingPath = ""
                        addExistingKeyfile = ""
                        manager.lock()
                        showAddVaultPanel = true
                    }
                    Button("Afficher la mini-liste des coffres") {
                        unlockPassword = ""
                        activeDraft = nil
                        editingUUID = nil
                        manager.lock()
                        showAddVaultPanel = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("\(info.name) • \(info.version)")
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8))
                    }
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.07))
                    .clipShape(Capsule())
                    .lineLimit(1)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Changer de coffre ou en ajouter un nouveau")
            } else {
                let anyBrowserConfigured = manager.browserStatuses.contains { $0.appInstalled && $0.isConfigured }
                HStack(spacing: 4) {
                    Circle()
                        .fill(manager.isRuntimeReady && anyBrowserConfigured ? Color(hex: "#22C55E") : Color.orange)
                        .frame(width: 6, height: 6)
                    Text(anyBrowserConfigured ? "Extensions prêtes" : "Extensions")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.white.opacity(0.06))
                .clipShape(Capsule())
            }

            Spacer()

            if manager.isUnlocked {
                ForEach(KeePassWorkspaceTab.allCases) { tab in
                    Button(tab.rawValue) {
                        workspaceTab = tab
                        manager.markActivity()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: workspaceTab == tab ? .bold : .medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(workspaceTab == tab ? Color.accentColor.opacity(0.28) : Color.white.opacity(0.05))
                    .foregroundColor(workspaceTab == tab ? .white : .secondary)
                    .cornerRadius(6)
                }

                Button(action: {
                    unlockPassword = ""
                    activeDraft = nil
                    editingUUID = nil
                    manager.lock()
                }) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10.5))
                        .foregroundColor(.orange)
                        .frame(width: 22, height: 22)
                        .background(Color.orange.opacity(0.14))
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)
                .help("Verrouiller le coffre")
            }

            Button(action: { floating.openPopout(for: .keepass) }) {
                Image(systemName: "macwindow.badge.plus")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Color.white.opacity(0.06))
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help("Détacher dans une grande fenêtre KeePassXC")
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 6)
    }

    // MARK: - Live Browser Extension Pairing Banner

    private func pairingBanner(_ req: KeePassPendingAssociation) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "puzzlepiece.extension.fill")
                .font(.system(size: 13))
                .foregroundColor(.accentColor)

            VStack(alignment: .leading, spacing: 2) {
                Text("Demande d'association d'extension navigateur")
                    .font(.system(size: 11, weight: .bold))
                HStack(spacing: 6) {
                    TextField("Nom connexion (ex: Chrome-Nook)", text: Binding(
                        get: { pairingName.isEmpty ? req.suggestedId : pairingName },
                        set: { pairingName = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 10.5))
                    .frame(width: 170)

                    Button("Autoriser") {
                        manager.respondToAssociation(approved: true, customName: pairingName.isEmpty ? req.suggestedId : pairingName)
                        pairingName = ""
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: "#22C55E"))
                    .controlSize(.mini)

                    Button("Refuser") {
                        manager.respondToAssociation(approved: false)
                        pairingName = ""
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .controlSize(.mini)
                }
            }
            Spacer()
        }
        .padding(8)
        .background(Color.accentColor.opacity(0.14))
        .cornerRadius(8)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    // MARK: - Live Passkeys (WebAuthn) Prompt Banner

    private func passkeyBanner(_ req: KeePassPendingPasskeyRequest) -> some View {
        let chosenUuid = req.resolvedUuid(preferred: selectedPasskeyUuid)
        return HStack(spacing: 8) {
            Image(systemName: "person.badge.key.fill")
                .font(.system(size: 14))
                .foregroundColor(Color(hex: "#60A5FA"))

            VStack(alignment: .leading, spacing: 3) {
                Text(req.isRegistration ? "Créer une clé d'accès (Passkey)" : "Connexion par clé d'accès (Passkey)")
                    .font(.system(size: 11, weight: .bold))

                Text("\(req.rpId)\(req.username.isEmpty ? "" : " • \(req.username)")")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.secondary)
                    .lineLimit(1)

                if !req.isRegistration && req.candidates.count > 1 {
                    Picker("Compte", selection: Binding(
                        get: { chosenUuid },
                        set: { selectedPasskeyUuid = $0 }
                    )) {
                        ForEach(req.candidates) { cand in
                            Text("\(cand.username.isEmpty ? cand.title : cand.username) (\(cand.title))")
                                .tag(cand.uuid)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.mini)
                    .frame(maxWidth: 260)
                }

                HStack(spacing: 6) {
                    Button(req.isRegistration ? "Enregistrer la Passkey" : "Autoriser la connexion") {
                        manager.respondToPasskey(approved: true, selectedUuid: chosenUuid)
                        selectedPasskeyUuid = ""
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: "#22C55E"))
                    .controlSize(.mini)

                    Button("Refuser") {
                        manager.respondToPasskey(approved: false)
                        selectedPasskeyUuid = ""
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .controlSize(.mini)
                }
            }
            Spacer()
        }
        .padding(8)
        .background(Color(hex: "#60A5FA").opacity(0.15))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color(hex: "#60A5FA").opacity(0.45), lineWidth: 1)
        )
        .cornerRadius(8)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    // MARK: - First-Run Onboarding + Compact Vault Mini-List + Add/Create Vault

    private var lockedOrCreateContent: some View {
        ScrollView {
            VStack(spacing: 8) {
                if let reason = manager.browserUnlockReason, !reason.isEmpty {
                    HStack(spacing: 7) {
                        Image(systemName: "puzzlepiece.extension.fill")
                            .font(.system(size: 12))
                            .foregroundColor(Color(hex: "#60A5FA"))
                        Text(reason)
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(2)
                        Spacer()
                    }
                    .padding(8)
                    .background(Color(hex: "#60A5FA").opacity(0.16))
                    .cornerRadius(8)
                }

                if !manager.isRuntimeReady {
                    HStack(spacing: 8) {
                        Image(systemName: "wrench.and.screwdriver.fill")
                            .foregroundColor(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Moteur chiffré (.kdbx) + Passkeys requis")
                                .font(.system(size: 11.5, weight: .bold))
                            Text(manager.runtimeStatusText.isEmpty ? "Installe PyKeePass, PyNaCl, CBOR2 et Cryptography." : manager.runtimeStatusText)
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button(manager.isInstallingRuntime ? "Installation…" : "Installer") {
                            manager.installRuntimeIfNeeded()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(manager.isInstallingRuntime)
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.14))
                    .cornerRadius(9)
                }

                let hasSavedVaults = manager.hasConfiguredVault && !manager.recentDatabases.isEmpty

                if showAddVaultPanel {
                    addOrCreateVaultPanel(canReturnToList: hasSavedVaults)
                } else if !hasSavedVaults {
                    vaultOnboardingView
                } else {
                    compactVaultMiniList
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
    }

    private var compactVaultMiniList: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Compact mini-list header
            HStack(spacing: 6) {
                Label("Coffres (\(manager.recentDatabases.count))", systemImage: "externaldrive.badge.checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.secondary)

                Spacer()

                Button(action: {
                    addExistingPath = ""
                    addExistingKeyfile = ""
                    createMode = false
                    showAddVaultPanel = true
                }) {
                    Label("Ajouter", systemImage: "plus")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.22))
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Ajouter un fichier .kdbx existant ou créer un nouveau coffre")
            }

            // Compact clickable vault rows
            VStack(spacing: 4) {
                ForEach(manager.recentDatabases, id: \.self) { path in
                    compactVaultRow(path: path)
                }
            }

            // Inline compact unlock controls for the selected vault
            if !manager.dbPath.isEmpty {
                compactSelectedUnlockBar
            }
        }
        .padding(9)
        .background(Color.white.opacity(0.04))
        .cornerRadius(10)
    }

    private func compactVaultRow(path: String) -> some View {
        let isSelected = (manager.dbPath == path)
        let exists = FileManager.default.fileExists(atPath: path)
        let filename = URL(fileURLWithPath: path).lastPathComponent
        let folder = shortenedFolder(for: path)
        let bioReady = manager.unlockMode == .touchID && manager.touchIDAvailable && manager.hasSavedBiometricSecret(for: path)

        return HStack(spacing: 8) {
            Image(systemName: isSelected ? "lock.open.trianglebadge.exclamationmark" : "lock.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(!exists ? .red : (isSelected ? Color(hex: "#22C55E") : .secondary))
                .frame(width: 18, height: 18)
                .background((isSelected ? Color(hex: "#22C55E") : Color.white).opacity(0.10))
                .cornerRadius(5)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(filename)
                        .font(.system(size: 11, weight: isSelected ? .bold : .semibold))
                        .lineLimit(1)
                    if !exists {
                        Text("Introuvable")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundColor(.red)
                    } else if bioReady {
                        Image(systemName: "touchid")
                            .font(.system(size: 9.5))
                            .foregroundColor(Color(hex: "#22C55E"))
                            .help("Touch ID configuré")
                    }
                }
                Text(folder)
                    .font(.system(size: 9))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            if exists && bioReady {
                Button(action: {
                    unlockPassword = ""
                    manager.selectExistingDatabase(path: path)
                    manager.unlockWithTouchID()
                }) {
                    Label("Touch ID", systemImage: "touchid")
                        .font(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.accentColor)
                .controlSize(.mini)
                .disabled(manager.isBusy || !manager.isRuntimeReady)
            } else if !isSelected {
                Text("Sélectionner")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(.secondary)
            }

            Button(action: {
                if manager.dbPath == path { unlockPassword = "" }
                manager.removeRecentDatabase(path)
            }) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundColor(.secondary.opacity(0.75))
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.plain)
            .help("Retirer de la liste (le fichier reste sur le disque)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(isSelected ? Color.accentColor.opacity(0.16) : Color.white.opacity(0.03))
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(isSelected ? Color.accentColor.opacity(0.45) : Color.white.opacity(0.06), lineWidth: 1)
        )
        .cornerRadius(7)
        .contentShape(Rectangle())
        .onTapGesture {
            if !isSelected {
                unlockPassword = ""
                manager.selectExistingDatabase(path: path)
            }
            if exists && bioReady {
                manager.unlockWithTouchID()
            }
        }
    }

    private var compactSelectedUnlockBar: some View {
        let filename = URL(fileURLWithPath: manager.dbPath).lastPathComponent
        return VStack(alignment: .leading, spacing: 6) {
            Divider().opacity(0.18)

            HStack(spacing: 6) {
                Text("Accéder à « \(filename) »")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.secondary)
                    .lineLimit(1)

                Spacer()

                if !manager.keyfilePath.isEmpty {
                    HStack(spacing: 3) {
                        Image(systemName: "key.fill").font(.system(size: 8.5))
                        Text(URL(fileURLWithPath: manager.keyfilePath).lastPathComponent)
                            .lineLimit(1)
                        Button(action: { manager.keyfilePath = "" }) {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 9))
                        }
                        .buttonStyle(.plain)
                    }
                    .font(.system(size: 9))
                    .foregroundColor(.orange)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.12))
                    .clipShape(Capsule())
                }

                Button(manager.keyfilePath.isEmpty ? "+ Fichier clé" : "Changer clé") {
                    NSApp.activate(ignoringOtherApps: true)
                    let p = NSOpenPanel()
                    p.allowsMultipleSelection = false
                    if p.runModal() == .OK, let url = p.url {
                        manager.keyfilePath = url.path
                    }
                }
                .buttonStyle(.borderless)
                .font(.system(size: 9.5))
            }

            HStack(spacing: 6) {
                SecureField("Mot de passe maître…", text: $unlockPassword)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .onSubmit { performUnlock() }

                Button(action: { performUnlock() }) {
                    HStack(spacing: 4) {
                        if manager.isBusy {
                            ProgressView().controlSize(.mini)
                        }
                        Text("Déverrouiller")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: "#22C55E"))
                .controlSize(.small)
                .disabled(manager.isBusy || !manager.isRuntimeReady || manager.dbPath.isEmpty)
            }

            HStack(spacing: 8) {
                Picker("", selection: $manager.unlockMode) {
                    Text("Touch ID (1× code)").tag(KeePassUnlockMode.touchID)
                    Text("Mot de passe complet").tag(KeePassUnlockMode.fullPassword)
                }
                .pickerStyle(.segmented)
                .controlSize(.mini)
                .frame(maxWidth: 260)

                Spacer()

                Button("Réparer extension") {
                    manager.repairBrowserIntegration()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 9.5))
            }

            if manager.unlockMode == .touchID && manager.touchIDAvailable && !manager.hasSavedBiometricSecret(for: manager.dbPath) {
                Text("Entrez votre mot de passe 1 fois pour activer Touch ID sur ce coffre.")
                    .font(.system(size: 9))
                    .foregroundColor(.secondary)
            }
        }
    }

    private func addOrCreateVaultPanel(canReturnToList: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if canReturnToList {
                    Button(action: {
                        showAddVaultPanel = false
                        createMode = false
                    }) {
                        Label("Liste", systemImage: "chevron.left")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                } else {
                    Button(action: {
                        showAddVaultPanel = false
                        createMode = false
                    }) {
                        Label("Retour", systemImage: "chevron.left")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Picker("", selection: $createMode) {
                    Text("Ajouter un .kdbx existant").tag(false)
                    Text("Créer un nouveau coffre KDBX 4").tag(true)
                }
                .pickerStyle(.segmented)
            }

            if !createMode {
                existingVaultUnlockCard
            } else {
                createVaultCard
            }
        }
    }

    private func shortenedFolder(for path: String) -> String {
        let dir = URL(fileURLWithPath: path).deletingLastPathComponent().path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if dir.hasPrefix(home) {
            return "~" + dir.dropFirst(home.count)
        }
        return dir
    }

    private var vaultOnboardingView: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Configurer votre coffre d’identifiants")
                    .font(.system(size: 12.5, weight: .bold))
                Text("Avez-vous déjà un fichier .kdbx ou souhaitez-vous créer un nouveau coffre ? Votre choix sera mémorisé dans une mini-liste rapide.")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }

            // Unlock method preference
            VStack(alignment: .leading, spacing: 5) {
                Text("Méthode de déverrouillage souhaitée :")
                    .font(.system(size: 10.5, weight: .semibold))
                Picker("", selection: $manager.unlockMode) {
                    Text("Touch ID (1× code mémorisé)").tag(KeePassUnlockMode.touchID)
                    Text("Mot de passe complet à chaque fois").tag(KeePassUnlockMode.fullPassword)
                }
                .pickerStyle(.segmented)
            }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 6) {
                    Label("J'ai déjà un fichier .kdbx", systemImage: "folder.badge.person.crop")
                        .font(.system(size: 11.5, weight: .bold))

                    if let detected = manager.detectedDefaultVaultPath {
                        Button(action: {
                            manager.selectExistingDatabase(path: detected)
                        }) {
                            HStack(spacing: 5) {
                                Image(systemName: "doc.badge.gearshape.fill")
                                Text("Ouvrir « \(URL(fileURLWithPath: detected).lastPathComponent) »")
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: "#22C55E"))
                        .controlSize(.small)
                    }

                    Button(action: {
                        NSApp.activate(ignoringOtherApps: true)
                        let p = NSOpenPanel()
                        if let kdbx = UTType(filenameExtension: "kdbx") {
                            p.allowedContentTypes = [kdbx, .data]
                        }
                        p.allowsMultipleSelection = false
                        if p.runModal() == .OK, let url = p.url {
                            manager.selectExistingDatabase(path: url.path)
                        }
                    }) {
                        Text(manager.detectedDefaultVaultPath == nil ? "Parcourir un fichier .kdbx…" : "Choisir un autre fichier…")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.05))
                .cornerRadius(9)

                VStack(alignment: .leading, spacing: 6) {
                    Label("Créer un nouveau coffre", systemImage: "plus.rectangle.on.folder.fill")
                        .font(.system(size: 11.5, weight: .bold))
                    Text("Génère un coffre chiffré KDBX 4 (Argon2 + AES/ChaCha20) prêt pour Chrome & Passkeys.")
                        .font(.system(size: 9.5))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 2)
                    Button("Nouveau coffre KDBX 4") {
                        createMode = true
                        showAddVaultPanel = true
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.05))
                .cornerRadius(9)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.04))
        .cornerRadius(10)
    }

    private var existingVaultUnlockCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let detected = manager.detectedDefaultVaultPath, !manager.recentDatabases.contains(detected) {
                Button(action: {
                    manager.selectExistingDatabase(path: detected)
                    showAddVaultPanel = false
                }) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                        Text("Ajouter « \(URL(fileURLWithPath: detected).lastPathComponent) » détecté")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: "#22C55E"))
                .controlSize(.small)
            }

            HStack(spacing: 6) {
                TextField("Chemin vers un fichier .kdbx", text: $addExistingPath)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))

                Button("Parcourir…") {
                    NSApp.activate(ignoringOtherApps: true)
                    let p = NSOpenPanel()
                    if let kdbx = UTType(filenameExtension: "kdbx") {
                        p.allowedContentTypes = [kdbx, .data]
                    }
                    p.allowsMultipleSelection = false
                    if p.runModal() == .OK, let url = p.url {
                        addExistingPath = url.path
                        manager.selectExistingDatabase(path: url.path, keyfile: addExistingKeyfile.isEmpty ? nil : addExistingKeyfile)
                        showAddVaultPanel = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            // Optional Key File
            HStack(spacing: 6) {
                TextField("Fichier clé optionnel (.keyx / .key)", text: $addExistingKeyfile)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 10.5))

                Button("Fichier clé…") {
                    NSApp.activate(ignoringOtherApps: true)
                    let p = NSOpenPanel()
                    p.allowsMultipleSelection = false
                    if p.runModal() == .OK, let url = p.url {
                        addExistingKeyfile = url.path
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            HStack {
                Spacer()
                Button("Ajouter à la liste") {
                    let trimmed = addExistingPath.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    manager.selectExistingDatabase(path: trimmed, keyfile: addExistingKeyfile.isEmpty ? nil : addExistingKeyfile)
                    addExistingPath = ""
                    addExistingKeyfile = ""
                    showAddVaultPanel = false
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: "#22C55E"))
                .controlSize(.small)
                .disabled(addExistingPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.04))
        .cornerRadius(10)
    }

    private var createVaultCard: some View {
        // Create New KDBX 4 Database
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                TextField("Nom du coffre", text: $newDbName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                TextField("Description (optionnel)", text: $newDbDesc)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
            }

            HStack(spacing: 6) {
                TextField("Emplacement .kdbx", text: $newDbPath)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 10.5))
                Button("Choisir…") {
                    NSApp.activate(ignoringOtherApps: true)
                    let p = NSSavePanel()
                    p.nameFieldStringValue = "Coffre.kdbx"
                    if p.runModal() == .OK, let url = p.url {
                        newDbPath = url.path
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            HStack(spacing: 6) {
                SecureField("Mot de passe maître", text: $newDbPassword)
                    .textFieldStyle(.roundedBorder)
                SecureField("Confirmer", text: $newDbConfirm)
                    .textFieldStyle(.roundedBorder)
                Button(action: {
                    let pw = manager.generateQuickPassword()
                    newDbPassword = pw
                    newDbConfirm = pw
                    manager.copySecret(pw, label: "Nouveau mot de passe maître")
                }) {
                    Image(systemName: "die.face.5")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Générer & copier un mot de passe maître fort")
            }

            HStack {
                Toggle("Générer aussi un fichier clé (.keyx)", isOn: $createWithKeyfile)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 10.5))
                Spacer()
                Button("Créer & Déverrouiller") {
                    let keyPath: String?
                    if createWithKeyfile {
                        let kf = (newDbPath as NSString).deletingPathExtension + ".keyx"
                        manager.createKeyfile(at: kf)
                        keyPath = kf
                    } else {
                        keyPath = nil
                    }
                    manager.createDatabase(
                        path: newDbPath,
                        name: newDbName,
                        description: newDbDesc,
                        password: newDbPassword,
                        keyfile: keyPath
                    )
                    showAddVaultPanel = false
                    createMode = false
                }
                .buttonStyle(.borderedProminent)
                .disabled(newDbPassword.isEmpty || newDbPassword != newDbConfirm || !manager.isRuntimeReady)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.04))
        .cornerRadius(10)
    }

    private func performUnlock() {
        manager.unlock(password: unlockPassword, saveForTouchID: manager.unlockMode == .touchID)
    }

    // MARK: - Unlocked Multi-Tab Workspace

    @ViewBuilder
    private var unlockedWorkspace: some View {
        switch workspaceTab {
        case .vault:
            vaultSplitWorkspace
        case .generator:
            KeePassGeneratorTabView(manager: manager)
        case .health:
            KeePassHealthTabView(manager: manager) { entry in
                workspaceTab = .vault
                editingUUID = entry.uuid
                activeDraft = KeePassEntryDraft(from: entry)
            }
        case .extensions:
            KeePassExtensionsTabView(manager: manager)
        }
    }

    // MARK: - Vault Split Workspace (Sidebar + Entries + Inspector)

    private var vaultSplitWorkspace: some View {
        HStack(spacing: 8) {
            if showSidebar {
                groupsSidebar
                    .frame(width: 138)
            }

            VStack(spacing: 6) {
                // Search & Add Toolbar
                HStack(spacing: 6) {
                    Button(action: { showSidebar.toggle() }) {
                        Image(systemName: "sidebar.left")
                            .font(.system(size: 10.5))
                            .foregroundColor(showSidebar ? .white : .secondary)
                            .frame(width: 22, height: 22)
                            .background(Color.white.opacity(0.06))
                            .cornerRadius(5)
                    }
                    .buttonStyle(.plain)

                    TextField("Rechercher (titre, URL, login, tag…)", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))

                    Button(action: {
                        let grp: String
                        if case .group(let gu) = sidebarFilter {
                            grp = gu
                        } else {
                            grp = manager.databaseInfo?.rootGroupUuid ?? manager.groups.first?.uuid ?? ""
                        }
                        editingUUID = nil
                        activeDraft = KeePassEntryDraft(
                            groupUuid: grp,
                            defaultUsername: manager.databaseInfo?.defaultUsername ?? ""
                        )
                    }) {
                        Label("Entrée", systemImage: "plus")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color.accentColor)
                            .foregroundColor(.white)
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }

                if sidebarFilter == .recycleBin && !filteredEntries.isEmpty {
                    HStack {
                        Text("Corbeille (\(filteredEntries.count))")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                        Button("Vider la corbeille") {
                            manager.emptyRecycleBin()
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .controlSize(.mini)
                    }
                }

                ScrollView {
                    LazyVStack(spacing: 5) {
                        if filteredEntries.isEmpty {
                            Text("Aucune entrée dans cette vue.")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .padding(.top, 24)
                        } else {
                            ForEach(filteredEntries) { entry in
                                entryRow(entry)
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if activeDraft != nil {
                KeePassEntryEditorView(
                    manager: manager,
                    draft: Binding(
                        get: { activeDraft ?? KeePassEntryDraft(groupUuid: manager.databaseInfo?.rootGroupUuid ?? "") },
                        set: { if activeDraft != nil { activeDraft = $0 } }
                    ),
                    existingEntry: selectedExistingEntry,
                    onClose: {
                        activeDraft = nil
                        editingUUID = nil
                    }
                )
                .frame(minWidth: 255, maxWidth: 340, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert("Nouveau groupe", isPresented: $showAddGroup) {
            TextField("Nom du dossier", text: $newGroupName)
            Button("Créer") {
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
            Button("Annuler", role: .cancel) { newGroupName = "" }
        }
    }

    // MARK: - Left Groups Sidebar

    private var groupsSidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    sidebarRow(title: "Toutes", icon: "tray.full.fill", count: manager.entries.filter { !$0.isTrashed }.count, filter: .all)
                    sidebarRow(title: "Clés d'accès", icon: "person.badge.key.fill", count: manager.entries.filter { !$0.isTrashed && $0.isPasskey }.count, filter: .passkeys)
                    sidebarRow(title: "2FA (TOTP)", icon: "clock.badge.checkmark", count: manager.entries.filter { !$0.isTrashed && !($0.otpUri ?? "").isEmpty }.count, filter: .withTotp)
                    sidebarRow(title: "Faibles", icon: "exclamationmark.shield", count: manager.entries.filter { !$0.isTrashed && !$0.password.isEmpty && $0.strength == .weak }.count, filter: .weak)

                    Divider().opacity(0.18).padding(.vertical, 3)

                    HStack {
                        Text("GROUPES")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundColor(.secondary)
                        Spacer()
                        Button(action: { showAddGroup = true }) {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Nouveau groupe")
                    }
                    .padding(.horizontal, 4)

                    ForEach(manager.groups.filter { !$0.isRoot && !$0.isRecycleBin }) { grp in
                        sidebarRow(title: grp.name, icon: "folder.fill", count: grp.entryCount, filter: .group(grp.uuid))
                            .contextMenu {
                                Button("Supprimer vers corbeille") {
                                    manager.deleteGroup(uuid: grp.uuid, permanent: false)
                                }
                            }
                    }

                    Divider().opacity(0.18).padding(.vertical, 3)

                    sidebarRow(title: "Corbeille", icon: "trash.fill", count: manager.entries.filter(\.isTrashed).count, filter: .recycleBin)
                }
                .padding(4)
            }
        }
        .background(Color.white.opacity(0.03))
        .cornerRadius(8)
    }

    private func sidebarRow(title: String, icon: String, count: Int, filter: KeePassSidebarFilter) -> some View {
        let selected = sidebarFilter == filter
        return Button(action: { sidebarFilter = filter }) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 9.5))
                    .foregroundColor(selected ? .accentColor : .secondary)
                    .frame(width: 13)
                Text(title)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(selected ? Color.accentColor.opacity(0.22) : Color.clear)
            .cornerRadius(5)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Entry Row

    private func entryRow(_ entry: KeePassEntry) -> some View {
        let selected = editingUUID == entry.uuid
        let totp = manager.liveTOTP(for: entry, now: manager.totpTick)

        return HStack(spacing: 8) {
            Group {
                if let img = entry.iconImage {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(systemName: entry.isExpired ? "exclamationmark.triangle.fill" : "key.fill")
                        .font(.system(size: 11))
                        .foregroundColor(entry.isExpired ? .orange : Color(hex: entry.strength.hexColor))
                }
            }
            .frame(width: 20, height: 20)
            .background(Color.white.opacity(0.06))
            .cornerRadius(5)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(entry.name)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    if entry.isPasskey {
                        Text("Passkey")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundColor(Color(hex: "#60A5FA"))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color(hex: "#60A5FA").opacity(0.16))
                            .clipShape(Capsule())
                    }
                    if let totp {
                        Button(action: { manager.copyTOTP(for: entry) }) {
                            Text("\(totp.code) · \(totp.remaining)s")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundColor(Color(hex: "#22C55E"))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color(hex: "#22C55E").opacity(0.15))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("Copier code 2FA")
                    }
                }

                HStack(spacing: 5) {
                    if !entry.username.isEmpty {
                        Text(entry.username)
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    if !entry.hostDisplay.isEmpty {
                        Text("· \(entry.hostDisplay)")
                            .font(.system(size: 9.5))
                            .foregroundColor(.secondary.opacity(0.7))
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 4)

            if !entry.username.isEmpty {
                Button(action: { manager.copySecret(entry.username, label: "Identifiant") }) {
                    Image(systemName: "person.crop.square")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.06))
                        .cornerRadius(5)
                }
                .buttonStyle(.plain)
                .help("Copier l'identifiant")
            }

            if !entry.password.isEmpty {
                Button(action: { manager.copySecret(entry.password, label: "Mot de passe") }) {
                    Image(systemName: "key")
                        .font(.system(size: 10.5))
                        .foregroundColor(.white)
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.09))
                        .cornerRadius(5)
                }
                .buttonStyle(.plain)
                .help("Copier le mot de passe")
            }

            Button(action: { manager.performAutoType(for: entry) }) {
                Image(systemName: "keyboard")
                    .font(.system(size: 10))
                    .foregroundColor(.accentColor)
                    .frame(width: 22, height: 22)
                    .background(Color.accentColor.opacity(0.14))
                    .cornerRadius(5)
            }
            .buttonStyle(.plain)
            .help("Auto-Type dans l'application active")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(selected ? Color.accentColor.opacity(0.18) : Color.white.opacity(0.05))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(selected ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
        )
        .cornerRadius(8)
        .contentShape(Rectangle())
        .onTapGesture {
            editingUUID = entry.uuid
            activeDraft = KeePassEntryDraft(from: entry)
            manager.markActivity()
        }
    }
}
