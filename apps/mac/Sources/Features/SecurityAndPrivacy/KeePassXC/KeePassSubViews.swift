import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1. Entry Inspector & Full Editor

struct KeePassEntryEditorView: View {
    @ObservedObject var manager: KeePassManager
    @Binding var draft: KeePassEntryDraft
    let existingEntry: KeePassEntry?
    let onClose: () -> Void

    @State private var editorTab: Int = 0 // 0=Général, 1=2FA/Auto-Type, 2=Attributs/Fichiers, 3=Historique
    @State private var revealPassword = false
    @State private var newAttrKey = ""
    @State private var newAttrVal = ""
    @State private var newAttrProtected = true

    private var activeGroups: [KeePassGroup] {
        manager.groups.filter { !$0.isRecycleBin }
    }

    private var passwordStrength: KeePassStrength {
        KeePassStrength.evaluate(draft.password)
    }

    private var passwordBits: Int {
        Int(round(KeePassStrength.entropyBits(for: draft.password)))
    }

    var body: some View {
        VStack(spacing: 0) {
            // Editor Top Bar
            HStack(spacing: 6) {
                if let iconImg = existingEntry?.iconImage {
                    Image(nsImage: iconImg)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 18, height: 18)
                        .cornerRadius(4)
                } else {
                    Image(systemName: "key.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.accentColor)
                }

                Text(draft.uuid == nil ? "Nouvelle entrée" : (draft.title.isEmpty ? "Modifier" : draft.title))
                    .font(.system(size: 12, weight: .bold))
                    .lineLimit(1)

                Spacer()

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.secondary)
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.06))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 6)

            // Inspector Sub-tabs
            HStack(spacing: 4) {
                subTabButton("Général", tag: 0)
                subTabButton("2FA / Auto-Type", tag: 1)
                subTabButton("Attributs", tag: 2)
                if !draft.history.isEmpty {
                    subTabButton("Histo (\(draft.history.count))", tag: 3)
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 6)

            Divider().opacity(0.2)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if editorTab == 0 {
                        generalSection
                    } else if editorTab == 1 {
                        totpAndAutoTypeSection
                    } else if editorTab == 2 {
                        attributesAndAttachmentsSection
                    } else {
                        historySection
                    }
                }
                .padding(10)
            }

            Divider().opacity(0.2)

            // Bottom Action Bar
            HStack(spacing: 6) {
                if let entry = existingEntry {
                    if entry.isTrashed {
                        Button("Restaurer") {
                            manager.restoreEntry(uuid: entry.uuid)
                            onClose()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button("Suppr. déf.") {
                            manager.deleteEntry(uuid: entry.uuid, permanent: true)
                            onClose()
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .controlSize(.mini)
                    } else {
                        Button(action: { manager.performAutoType(for: entry) }) {
                            Label("Auto-Type", systemImage: "keyboard")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button(action: { manager.duplicateEntry(uuid: entry.uuid) }) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Dupliquer l'entrée")

                        Button(action: {
                            manager.deleteEntry(uuid: entry.uuid, permanent: false)
                            onClose()
                        }) {
                            Image(systemName: "trash")
                                .font(.system(size: 10))
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .controlSize(.mini)
                        .help("Mettre à la corbeille")
                    }
                }

                Spacer()

                Button("Enregistrer") {
                    manager.saveEntry(draft: draft) { ok in
                        if ok && draft.uuid == nil {
                            onClose()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
        }
        .background(Color.white.opacity(0.03))
        .cornerRadius(10)
    }

    private func subTabButton(_ label: String, tag: Int) -> some View {
        Button(action: { editorTab = tag }) {
            Text(label)
                .font(.system(size: 10, weight: editorTab == tag ? .semibold : .medium))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(editorTab == tag ? Color.accentColor.opacity(0.28) : Color.white.opacity(0.06))
                .foregroundColor(editorTab == tag ? .white : .secondary)
                .cornerRadius(5)
        }
        .buttonStyle(.plain)
    }

    // MARK: - General Fields

    @ViewBuilder
    private var generalSection: some View {
        if let entry = existingEntry, entry.isPasskey {
            HStack(spacing: 7) {
                Image(systemName: "person.badge.key.fill")
                    .foregroundColor(Color(hex: "#60A5FA"))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Clé d'accès WebAuthn (Passkey)")
                        .font(.system(size: 11, weight: .bold))
                    Text("\(entry.passkeyRpId ?? entry.url) • \(entry.passkeyUsername ?? entry.username)")
                        .font(.system(size: 9.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(7)
            .background(Color(hex: "#60A5FA").opacity(0.14))
            .cornerRadius(7)
        }

        fieldGroup("Titre") {
            TextField("Ex: GitHub, Gmail…", text: $draft.title)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))
        }

        fieldGroup("Groupe") {
            Picker("", selection: $draft.groupUuid) {
                ForEach(activeGroups) { grp in
                    Text(grp.isRoot ? "Racine" : grp.path).tag(grp.uuid)
                }
            }
            .labelsHidden()
            .controlSize(.small)
        }

        fieldGroup("Identifiant / Email") {
            HStack(spacing: 4) {
                TextField("Nom d'utilisateur", text: $draft.username)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                Button(action: { manager.copySecret(draft.username, label: "Identifiant") }) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 10))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(draft.username.isEmpty)
            }
        }

        fieldGroup("Mot de passe (\(passwordStrength.label) • \(passwordBits) bits)") {
            HStack(spacing: 4) {
                Group {
                    if revealPassword {
                        TextField("Mot de passe", text: $draft.password)
                    } else {
                        SecureField("Mot de passe", text: $draft.password)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5, design: .monospaced))

                Button(action: { revealPassword.toggle() }) {
                    Image(systemName: revealPassword ? "eye.slash" : "eye")
                        .font(.system(size: 10))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Afficher / Masquer")

                Button(action: {
                    draft.password = manager.generateQuickPassword()
                    revealPassword = true
                }) {
                    Image(systemName: "die.face.5")
                        .font(.system(size: 10))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Générer un mot de passe fort")

                Button(action: { manager.copySecret(draft.password, label: "Mot de passe") }) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 10))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(draft.password.isEmpty)
            }

            // Strength indicator bar
            ProgressView(value: min(1.0, Double(passwordBits) / 100.0))
                .tint(Color(hex: passwordStrength.hexColor))
        }

        fieldGroup("URL") {
            HStack(spacing: 4) {
                TextField("https://…", text: $draft.url)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))

                if let entry = existingEntry, !draft.url.isEmpty {
                    Button(action: { manager.fetchFavicon(for: entry) }) {
                        Image(systemName: "photo")
                            .font(.system(size: 10))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Télécharger le favicon du site")

                    Button(action: { openEntryURL(draft.url) }) {
                        Image(systemName: "safari")
                            .font(.system(size: 10))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Ouvrir l'URL")
                }
            }
        }

        HStack(spacing: 8) {
            fieldGroup("Tags (virgules)") {
                TextField("dev, pro, banque…", text: $draft.tagsText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
            }

            VStack(alignment: .leading, spacing: 3) {
                Toggle("Expire", isOn: $draft.expires)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 10.5))
                if draft.expires {
                    DatePicker("", selection: $draft.expiryDate, displayedComponents: .date)
                        .labelsHidden()
                        .controlSize(.mini)
                }
            }
        }

        fieldGroup("Notes") {
            TextEditor(text: $draft.notes)
                .font(.system(size: 11))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 54, maxHeight: 90)
                .padding(4)
                .background(Color.white.opacity(0.05))
                .cornerRadius(6)
        }
    }

    // MARK: - 2FA TOTP & Auto-Type

    @ViewBuilder
    private var totpAndAutoTypeSection: some View {
        if let entry = existingEntry, let totp = manager.liveTOTP(for: entry, now: manager.totpTick) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Code 2FA actif")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                    Text(formatTOTP(totp.code))
                        .font(.system(size: 20, weight: .bold, design: .monospaced))
                        .foregroundColor(Color(hex: "#22C55E"))
                }
                Spacer()
                Text("\(totp.remaining)s")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(totp.remaining <= 5 ? .red : .secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Capsule())

                Button("Copier") {
                    manager.copySecret(totp.code, label: "Code 2FA")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
            .padding(9)
            .background(Color(hex: "#22C55E").opacity(0.10))
            .cornerRadius(8)
        }

        fieldGroup("Clé secrète TOTP ou URI (otpauth://)") {
            TextField("JBSWY3DPEHPK3PXP ou otpauth://totp/…", text: $draft.otpUri)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
        }

        Divider().opacity(0.15)

        Toggle("Activer Auto-Type pour cette entrée", isOn: $draft.autotypeEnabled)
            .toggleStyle(.switch)
            .controlSize(.small)
            .font(.system(size: 11.5))

        fieldGroup("Séquence Auto-Type (défaut : {USERNAME}{TAB}{PASSWORD}{ENTER})") {
            TextField("{USERNAME}{TAB}{PASSWORD}{ENTER}", text: $draft.autotypeSequence)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
        }

        Text("Jetons : {USERNAME}, {PASSWORD}, {TOTP}, {TAB}, {ENTER}, {DELAY 500}, {CLEARFIELD}")
            .font(.system(size: 9.5))
            .foregroundColor(.secondary)
    }

    // MARK: - Custom Attributes & Attachments (+ SSH Agent)

    @ViewBuilder
    private var attributesAndAttachmentsSection: some View {
        Text("Attributs personnalisés")
            .font(.system(size: 11, weight: .bold))

        ForEach($draft.customProperties) { $prop in
            HStack(spacing: 4) {
                TextField("Clé", text: $prop.key)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 10.5))
                    .frame(width: 90)
                Group {
                    if prop.isProtected {
                        SecureField("Valeur", text: $prop.value)
                    } else {
                        TextField("Valeur", text: $prop.value)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 10.5))

                Toggle("", isOn: $prop.isProtected)
                    .labelsHidden()
                    .controlSize(.mini)
                    .help("Protéger en mémoire")

                Button(action: { manager.copySecret(prop.value, label: prop.key) }) {
                    Image(systemName: "doc.on.doc").font(.system(size: 9.5))
                }
                .buttonStyle(.plain)

                Button(action: {
                    draft.customProperties.removeAll { $0.id == prop.id }
                }) {
                    Image(systemName: "minus.circle.fill").foregroundColor(.red).font(.system(size: 11))
                }
                .buttonStyle(.plain)
            }
        }

        HStack(spacing: 4) {
            TextField("Nouvelle clé", text: $newAttrKey)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 10.5))
                .frame(width: 90)
            TextField("Valeur", text: $newAttrVal)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 10.5))
            Button("+") {
                let k = newAttrKey.trimmingCharacters(in: .whitespaces)
                guard !k.isEmpty else { return }
                draft.customProperties.append(KeePassCustomField(key: k, value: newAttrVal, isProtected: newAttrProtected))
                newAttrKey = ""
                newAttrVal = ""
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }

        Divider().opacity(0.15)

        HStack {
            Text("Pièces jointes & Clés SSH")
                .font(.system(size: 11, weight: .bold))
            Spacer()
            if let entry = existingEntry {
                Button("+ Joindre un fichier") {
                    NSApp.activate(ignoringOtherApps: true)
                    let panel = NSOpenPanel()
                    panel.allowsMultipleSelection = false
                    if panel.runModal() == .OK, let url = panel.url {
                        manager.addAttachment(entryUuid: entry.uuid, fileURL: url)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }

        if let entry = existingEntry {
            if entry.attachments.isEmpty {
                Text("Aucune pièce jointe (enregistrez d'abord pour joindre une clé SSH ou document).")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            } else {
                ForEach(entry.attachments) { att in
                    HStack(spacing: 6) {
                        Image(systemName: "paperclip")
                            .font(.system(size: 10))
                            .foregroundColor(.accentColor)
                        Text(att.filename)
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                        Text("(\(att.formattedSize))")
                            .font(.system(size: 9.5))
                            .foregroundColor(.secondary)
                        Spacer()

                        if att.filename.contains("id_") || att.filename.hasSuffix(".pem") || att.filename.hasSuffix(".key") || att.filename.lowercased().contains("ssh") {
                            Button("SSH-Add") {
                                manager.loadSSHKeyIntoAgent(entryUuid: entry.uuid, attachment: att)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .help("Charger la clé dans ssh-agent")
                        }

                        Button(action: {
                            NSApp.activate(ignoringOtherApps: true)
                            let panel = NSSavePanel()
                            panel.nameFieldStringValue = att.filename
                            if panel.runModal() == .OK, let dest = panel.url {
                                manager.exportAttachment(entryUuid: entry.uuid, attachment: att, to: dest)
                            }
                        }) {
                            Image(systemName: "arrow.down.circle").font(.system(size: 10.5))
                        }
                        .buttonStyle(.plain)

                        Button(action: {
                            manager.deleteAttachment(entryUuid: entry.uuid, attachmentId: att.id)
                        }) {
                            Image(systemName: "trash").font(.system(size: 10)).foregroundColor(.red)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(6)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(6)
                }
            }
        }
    }

    // MARK: - Password History

    @ViewBuilder
    private var historySection: some View {
        Text("Historique des modifications")
            .font(.system(size: 11, weight: .bold))

        ForEach(draft.history.reversed()) { item in
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.mtime.isEmpty ? "Version #\(item.index + 1)" : String(item.mtime.prefix(19)).replacingOccurrences(of: "T", with: " "))
                        .font(.system(size: 10, weight: .semibold))
                    Text("\(item.username) • \(String(repeating: "•", count: min(10, max(4, item.password.count))))")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("Copier") {
                    manager.copySecret(item.password, label: "Ancien mot de passe")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                if let entry = existingEntry {
                    Button("Restaurer") {
                        manager.restoreHistory(entryUuid: entry.uuid, index: item.index)
                        onClose()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
            }
            .padding(7)
            .background(Color.white.opacity(0.05))
            .cornerRadius(7)
        }
    }

    private func fieldGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.secondary)
            content()
        }
    }

    private func formatTOTP(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return "\(code.prefix(3)) \(code.suffix(3))"
    }

    private func openEntryURL(_ raw: String) {
        let normalized = raw.contains("://") ? raw : "https://\(raw)"
        if let u = URL(string: normalized) {
            NSWorkspace.shared.open(u)
        }
    }
}

// MARK: - 2. Password & Passphrase Generator Tab

struct KeePassGeneratorTabView: View {
    @ObservedObject var manager: KeePassManager

    private var strength: KeePassStrength {
        KeePassStrength.evaluate(manager.generatedPassword)
    }

    private var entropyBits: Int {
        Int(round(KeePassStrength.entropyBits(for: manager.generatedPassword)))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                // Generated Output Card
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(manager.generatedPassword.isEmpty ? "…" : manager.generatedPassword)
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(2)
                        Spacer()
                        Button(action: { manager.regeneratePassword() }) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Copier") {
                            manager.copySecret(manager.generatedPassword, label: "Mot de passe généré")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    HStack(spacing: 8) {
                        ProgressView(value: min(1.0, Double(entropyBits) / 110.0))
                            .tint(Color(hex: strength.hexColor))
                        Text("\(strength.label) (\(entropyBits) bits)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color(hex: strength.hexColor))
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.06))
                .cornerRadius(10)

                Picker("Mode", selection: $manager.generatorConfig.isPassphrase) {
                    Text("Mot de passe").tag(false)
                    Text("Phrase secrète (Diceware)").tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: manager.generatorConfig.isPassphrase) { _, _ in
                    manager.regeneratePassword()
                }

                if manager.generatorConfig.isPassphrase {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Nombre de mots : \(manager.generatorConfig.wordCount)")
                                .font(.system(size: 11.5, weight: .medium))
                            Spacer()
                            Stepper("", value: $manager.generatorConfig.wordCount, in: 3...20)
                                .labelsHidden()
                        }

                        HStack {
                            Text("Séparateur :")
                                .font(.system(size: 11.5, weight: .medium))
                            Picker("", selection: $manager.generatorConfig.separator) {
                                Text("Tiret (-)").tag("-")
                                Text("Souligné (_)").tag("_")
                                Text("Point (.)").tag(".")
                                Text("Espace").tag(" ")
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                        }

                        Toggle("Majuscule à chaque mot", isOn: $manager.generatorConfig.capitalize)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    .padding(10)
                    .background(Color.white.opacity(0.04))
                    .cornerRadius(9)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Longueur : \(manager.generatorConfig.length) caractères")
                                .font(.system(size: 11.5, weight: .medium))
                            Slider(
                                value: Binding(
                                    get: { Double(manager.generatorConfig.length) },
                                    set: { manager.generatorConfig.length = Int($0) }
                                ),
                                in: 8...64,
                                step: 1
                            )
                        }

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                            Toggle("Majuscules (A-Z)", isOn: $manager.generatorConfig.useUpper).controlSize(.small)
                            Toggle("Minuscules (a-z)", isOn: $manager.generatorConfig.useLower).controlSize(.small)
                            Toggle("Chiffres (0-9)", isOn: $manager.generatorConfig.useDigits).controlSize(.small)
                            Toggle("Symboles (!@#…)", isOn: $manager.generatorConfig.useSpecial).controlSize(.small)
                            Toggle("Exclure similaires (Il1O0)", isOn: $manager.generatorConfig.excludeLookAlike).controlSize(.small)
                        }
                        .font(.system(size: 11))

                        HStack {
                            Text("Caractères exclus :")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                            TextField("Ex: \"'`\\", text: $manager.generatorConfig.excludedChars)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11, design: .monospaced))
                        }
                    }
                    .padding(10)
                    .background(Color.white.opacity(0.04))
                    .cornerRadius(9)
                }
            }
            .padding(12)
        }
        .onChange(of: manager.generatorConfig) { _, _ in
            manager.regeneratePassword()
        }
        .onAppear {
            if manager.generatedPassword.isEmpty {
                manager.regeneratePassword()
            }
        }
    }
}

// MARK: - 3. Security Audit & HIBP Report Tab

struct KeePassHealthTabView: View {
    @ObservedObject var manager: KeePassManager
    let onInspectEntry: (KeePassEntry) -> Void

    var body: some View {
        let report = manager.computeHealthReport()

        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    statBadge("Total", "\(report.totalCount)", "#38BDF8")
                    statBadge("Faibles", "\(report.weakEntries.count)", report.weakEntries.isEmpty ? "#22C55E" : "#EF4444")
                    statBadge("Réutilisés", "\(report.reusedGroups.flatMap { $0 }.count)", report.reusedGroups.isEmpty ? "#22C55E" : "#F59E0B")
                    statBadge("Expirés", "\(report.expiredEntries.count)", report.expiredEntries.isEmpty ? "#22C55E" : "#F97316")
                    statBadge("Fuites HIBP", "\(report.pwnedCounts.count)", report.pwnedCounts.isEmpty ? "#22C55E" : "#EF4444")
                }

                HStack {
                    Text("Vérifier les fuites connues (Have I Been Pwned, k-anonymat SHA-1 local)")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button(manager.isCheckingHIBP ? "Analyse…" : "Scanner HIBP") {
                        manager.runHIBPAudit()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    .disabled(manager.isCheckingHIBP)
                }
                .padding(8)
                .background(Color.white.opacity(0.04))
                .cornerRadius(8)

                if !report.pwnedCounts.isEmpty {
                    auditGroupHeader("Compromis dans des fuites (HIBP)", color: .red)
                    ForEach(manager.entries.filter { (report.pwnedCounts[$0.uuid] ?? 0) > 0 }) { entry in
                        auditEntryRow(entry, detail: "\(report.pwnedCounts[entry.uuid] ?? 0)× exposé")
                    }
                }

                if !report.weakEntries.isEmpty {
                    auditGroupHeader("Mots de passe faibles (< 40 bits)", color: .orange)
                    ForEach(report.weakEntries) { entry in
                        auditEntryRow(entry, detail: "\(Int(round(entry.entropyBits))) bits")
                    }
                }

                if !report.reusedGroups.isEmpty {
                    auditGroupHeader("Mots de passe réutilisés", color: .yellow)
                    ForEach(Array(report.reusedGroups.enumerated()), id: \.offset) { _, group in
                        ForEach(group) { entry in
                            auditEntryRow(entry, detail: "Partagé par \(group.count) entrées")
                        }
                    }
                }

                if !report.expiredEntries.isEmpty {
                    auditGroupHeader("Entrées expirées", color: .pink)
                    ForEach(report.expiredEntries) { entry in
                        auditEntryRow(entry, detail: "Expiré")
                    }
                }

                if report.weakEntries.isEmpty && report.reusedGroups.isEmpty && report.expiredEntries.isEmpty && report.pwnedCounts.isEmpty {
                    HStack {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundColor(Color(hex: "#22C55E"))
                        Text("Excellente hygiène ! Aucun mot de passe faible, réutilisé ou expiré détecté.")
                            .font(.system(size: 11.5))
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(hex: "#22C55E").opacity(0.10))
                    .cornerRadius(8)
                }
            }
            .padding(12)
        }
    }

    private func statBadge(_ title: String, _ val: String, _ hex: String) -> some View {
        VStack(spacing: 2) {
            Text(val)
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundColor(Color(hex: hex))
            Text(title)
                .font(.system(size: 9.5))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.05))
        .cornerRadius(8)
    }

    private func auditGroupHeader(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(color)
            .padding(.top, 4)
    }

    private func auditEntryRow(_ entry: KeePassEntry, detail: String) -> some View {
        Button(action: { onInspectEntry(entry) }) {
            HStack {
                Text(entry.name)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(entry.username)
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                Spacer()
                Text(detail)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.orange)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5))
                    .foregroundColor(.secondary)
            }
            .padding(7)
            .background(Color.white.opacity(0.04))
            .cornerRadius(7)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 4. Extensions, Import/Export, SSH Agent & DB Settings Tab

struct KeePassExtensionsTabView: View {
    @ObservedObject var manager: KeePassManager
    @State private var editDbName = ""
    @State private var editDbDesc = ""
    @State private var editDefaultUser = ""
    @State private var newMasterPass = ""
    @State private var confirmMasterPass = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Browser Extension Protocol Section
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Label("Extensions Navigateur", systemImage: "puzzlepiece.extension.fill")
                            .font(.system(size: 12, weight: .bold))
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { manager.browserEnabled },
                            set: { manager.setBrowserIntegrationEnabled($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                    }

                    Text("Socket macOS actif : \(KeePassDaemonBridge.browserServerSocketPath())")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: 6) {
                        ForEach(manager.browserStatuses.filter(\.appInstalled)) { st in
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(st.isConfigured ? Color.green : Color.orange)
                                    .frame(width: 6, height: 6)
                                Text(st.name)
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.06))
                            .clipShape(Capsule())
                        }
                        Spacer()
                        Button("Configurer navigateurs") {
                            manager.repairBrowserIntegration()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }

                    if !manager.browserKeys.isEmpty {
                        Text("Navigateurs associés (\(manager.browserKeys.count)) :")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.secondary)
                        ForEach(manager.browserKeys) { bk in
                            HStack {
                                Image(systemName: "key.radiowaves.forward")
                                    .font(.system(size: 10))
                                    .foregroundColor(.green)
                                Text(bk.id)
                                    .font(.system(size: 11, weight: .medium))
                                Spacer()
                                if !bk.created.isEmpty {
                                    Text(bk.created)
                                        .font(.system(size: 9.5))
                                        .foregroundColor(.secondary)
                                }
                                Button("Révoquer") {
                                    manager.removeBrowserKey(id: bk.id)
                                }
                                .buttonStyle(.bordered)
                                .tint(.red)
                                .controlSize(.mini)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.04))
                            .cornerRadius(6)
                        }
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.04))
                .cornerRadius(9)

                // Security & SSH Agent
                VStack(alignment: .leading, spacing: 7) {
                    Text("Sécurité & Presse-papier")
                        .font(.system(size: 12, weight: .bold))

                    HStack {
                        Text("Verrouillage auto :")
                            .font(.system(size: 11))
                        Picker("", selection: $manager.autoLockMinutes) {
                            Text("5 min").tag(5)
                            Text("15 min").tag(15)
                            Text("30 min").tag(30)
                            Text("Jamais").tag(0)
                        }
                        .labelsHidden()
                        .controlSize(.mini)

                        Spacer()

                        Text("Effacer presse-papier :")
                            .font(.system(size: 11))
                        Picker("", selection: $manager.clipboardClearSeconds) {
                            Text("15s").tag(15)
                            Text("30s").tag(30)
                            Text("60s").tag(60)
                        }
                        .labelsHidden()
                        .controlSize(.mini)
                    }

                    if manager.touchIDAvailable {
                        HStack {
                            Text("Déverrouillage :")
                                .font(.system(size: 11))
                            Spacer()
                            Picker("", selection: $manager.unlockMode) {
                                Text("Touch ID (1× code)").tag(KeePassUnlockMode.touchID)
                                Text("Mot de passe complet").tag(KeePassUnlockMode.fullPassword)
                            }
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 260)
                        }
                    }

                    HStack {
                        Text("Agent SSH macOS :")
                            .font(.system(size: 11, weight: .semibold))
                        Spacer()
                        Button("Actualiser ssh-add") { manager.refreshSSHKeys() }
                            .buttonStyle(.bordered).controlSize(.mini)
                        Button("Vider SSH-Agent") { manager.flushSSHAgent() }
                            .buttonStyle(.bordered).tint(.red).controlSize(.mini)
                    }
                    if !manager.sshLoadedKeys.isEmpty {
                        Text(manager.sshLoadedKeys)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.04))
                .cornerRadius(9)

                // Import / Export / Backup
                VStack(alignment: .leading, spacing: 7) {
                    Text("Import, Export & Sauvegarde")
                        .font(.system(size: 12, weight: .bold))

                    HStack(spacing: 6) {
                        Button("Importer CSV") {
                            NSApp.activate(ignoringOtherApps: true)
                            let p = NSOpenPanel()
                            p.allowedContentTypes = [.commaSeparatedText, .plainText]
                            if p.runModal() == .OK, let url = p.url { manager.importCSV(from: url) }
                        }
                        .buttonStyle(.bordered).controlSize(.mini)

                        Button("Exporter CSV") {
                            NSApp.activate(ignoringOtherApps: true)
                            let p = NSSavePanel()
                            p.nameFieldStringValue = "keepass_export.csv"
                            if p.runModal() == .OK, let url = p.url { manager.exportCSV(to: url) }
                        }
                        .buttonStyle(.bordered).controlSize(.mini)

                        Button("Exporter XML") {
                            NSApp.activate(ignoringOtherApps: true)
                            let p = NSSavePanel()
                            p.nameFieldStringValue = "keepass_export.xml"
                            if p.runModal() == .OK, let url = p.url { manager.exportXML(to: url) }
                        }
                        .buttonStyle(.bordered).controlSize(.mini)

                        Button("Sauvegarder .kdbx") {
                            NSApp.activate(ignoringOtherApps: true)
                            let p = NSSavePanel()
                            p.nameFieldStringValue = "backup_\(DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .none).replacingOccurrences(of: "/", with: "-")).kdbx"
                            if p.runModal() == .OK, let url = p.url { manager.backupDatabase(to: url.path) }
                        }
                        .buttonStyle(.bordered).controlSize(.mini)
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.04))
                .cornerRadius(9)

                // Database Properties & Master Key Change
                VStack(alignment: .leading, spacing: 7) {
                    Text("Paramètres du coffre KDBX")
                        .font(.system(size: 12, weight: .bold))

                    TextField("Nom du coffre", text: $editDbName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                    TextField("Identifiant par défaut", text: $editDefaultUser)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))

                    HStack(spacing: 6) {
                        SecureField("Nouveau mot de passe maître (optionnel)", text: $newMasterPass)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                        SecureField("Confirmer", text: $confirmMasterPass)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                    }

                    HStack {
                        Spacer()
                        Button("Appliquer modifications") {
                            let pwUpdate: String? = (!newMasterPass.isEmpty && newMasterPass == confirmMasterPass) ? newMasterPass : nil
                            manager.changeDatabaseSettings(
                                name: editDbName,
                                description: editDbDesc,
                                defaultUser: editDefaultUser,
                                newPassword: pwUpdate,
                                newKeyfile: nil
                            )
                            newMasterPass = ""
                            confirmMasterPass = ""
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                        .disabled(!newMasterPass.isEmpty && newMasterPass != confirmMasterPass)
                    }
                }
                .padding(10)
                .background(Color.white.opacity(0.04))
                .cornerRadius(9)
            }
            .padding(12)
        }
        .onAppear {
            manager.refreshBrowserStatuses()
            manager.refreshSSHKeys()
            if let info = manager.databaseInfo {
                editDbName = info.name
                editDbDesc = info.description
                editDefaultUser = info.defaultUsername
            }
        }
    }
}
