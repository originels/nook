import SwiftUI

/// The Profils plugin: what Nook changes for each mode Concentration of macOS.
struct HubProfilesPage: View {
    @ObservedObject private var store = ProfileStore.shared
    @ObservedObject private var layout = NotchLayout.shared
    @State private var selected: String?

    var body: some View {
        HubPageScaffold(title: tr("Profils"), subtitle: tr("Nook change avec tes modes Concentration : Travail, Sommeil, Personnel et les tiens.")) {
            if !store.canRead {
                access
            } else if store.modes.isEmpty {
                HubCard {
                    Text(tr("Aucun mode Concentration trouvé. Crée-en un dans Réglages Système › Concentration."))
                        .font(.system(size: 12)).foregroundColor(HubTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(tr("Ouvrir Concentration")) { openFocusSettings() }.buttonStyle(HubButtonStyle())
                }
            } else {
                now
                HubLabel(tr("Tes modes"))
                HubCard {
                    ForEach(Array(store.modes.enumerated()), id: \.element.id) { i, mode in
                        if i > 0 { HubDivider() }
                        modeRow(mode)
                    }
                }
                if let id = current, let mode = store.mode(id) {
                    editor(mode)
                }
            }

            Text(tr("Nook lit tes modes Concentration sur ton Mac, rien ne sort. Tes réglages habituels ne sont jamais modifiés : quand le mode s’arrête, Nook redevient comme avant."))
                .font(.system(size: 11)).foregroundColor(HubTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { store.reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in store.reload() }
    }

    private var current: String? { selected ?? store.focus ?? store.modes.first?.id }

    // MARK: Access

    private var access: some View {
        HubCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lock.shield").font(.system(size: 20)).foregroundColor(HubTheme.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("Nook a besoin de l’Accès complet au disque")).font(.system(size: 13, weight: .semibold))
                    Text(tr("macOS range tes modes Concentration dans un dossier protégé. Coche Nook dans Réglages Système › Confidentialité et sécurité › Accès complet au disque, puis reviens ici."))
                        .font(.system(size: 11.5)).foregroundColor(HubTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                Button(tr("Ouvrir les réglages")) { PluginPermissions.openSettings(.fullDiskAccess) }
                    .buttonStyle(HubButtonStyle(primary: true))
                Button(tr("Vérifier")) { store.reload() }.buttonStyle(HubButtonStyle())
            }
        }
    }

    // MARK: Now

    private var now: some View {
        HubCard {
            HStack(spacing: 10) {
                Image(systemName: store.activeMode?.symbol ?? "moon")
                    .font(.system(size: 15)).foregroundColor(store.activeMode == nil ? HubTheme.muted : HubTheme.accent)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    if let mode = store.activeMode {
                        Text(store.trying != nil ? tr("Essai : %1$@", mode.name) : tr("Profil actif : %1$@", mode.name))
                            .font(.system(size: 12.5, weight: .medium))
                    } else if let focus = store.focus, let mode = store.mode(focus) {
                        Text(tr("%1$@ est activé, sans profil", mode.name)).font(.system(size: 12.5, weight: .medium))
                    } else {
                        Text(tr("Aucun mode Concentration activé")).font(.system(size: 12.5, weight: .medium))
                    }
                    Text(tr("Nook suit le mode actif tout seul."))
                        .font(.system(size: 11)).foregroundColor(HubTheme.secondary)
                }
                Spacer(minLength: 8)
                if store.trying != nil {
                    Button(tr("Arrêter l’essai")) { store.trying = nil }.buttonStyle(HubButtonStyle())
                }
            }
        }
    }

    private func modeRow(_ mode: FocusMode) -> some View {
        let p = store.profile(mode.id)
        return HStack(spacing: 10) {
            Image(systemName: mode.symbol).font(.system(size: 13)).frame(width: 20)
                .foregroundColor(current == mode.id ? HubTheme.accent : HubTheme.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(mode.name).font(.system(size: 12.5, weight: .medium))
                Text(summary(p)).font(.system(size: 11)).foregroundColor(HubTheme.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if store.focus == mode.id {
                Text(tr("Activé")).font(.system(size: 10.5, weight: .semibold))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(HubTheme.accent.opacity(0.18)))
                    .foregroundColor(HubTheme.accent)
            }
            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                .foregroundColor(current == mode.id ? HubTheme.text : HubTheme.muted)
        }
        .contentShape(Rectangle())
        .onTapGesture { selected = mode.id }
    }

    private func summary(_ p: NookProfile) -> String {
        guard p.on, p.changesSomething else { return p.on ? tr("Ne change rien") : tr("Profil coupé") }
        var parts: [String] = []
        if !p.hiddenPages.isEmpty { parts.append(p.hiddenPages.count == 1 ? tr("1 page cachée") : tr("%1$@ pages cachées", "\(p.hiddenPages.count)")) }
        if p.mutesSounds { parts.append(tr("sons coupés")) }
        if p.markSleeps { parts.append(tr("Mark dort")) }
        if p.closedNotch != .usual { parts.append(tr("encoche fermée : %1$@", p.closedNotch.title.lowercased())) }
        if p.silencesAgents { parts.append(tr("IA en silence")) }
        return parts.joined(separator: " · ")
    }

    // MARK: One profile

    @ViewBuilder
    private func editor(_ mode: FocusMode) -> some View {
        let id = mode.id
        let p = store.profile(id)
        HStack {
            HubLabel(tr("Quand « %1$@ » est activé", mode.name))
            Spacer()
            Button(store.trying == id ? tr("Arrêter l’essai") : tr("Essayer")) {
                store.trying = store.trying == id ? nil : id
            }
            .buttonStyle(HubButtonStyle())
        }
        HubCard {
            HubRow(title: tr("Utiliser ce profil"), detail: tr("Coupé, ce mode ne change rien dans Nook.")) {
                toggle(p.on) { v in store.update(id) { $0.on = v } }
            }
        }

        HubLabel(tr("Pages de l’encoche"))
        HubCard {
            let pages = layout.tabs.filter { $0.pluginID.map(PluginRegistry.shared.isInstalled) ?? true }
            ForEach(Array(pages.enumerated()), id: \.element) { i, view in
                if i > 0 { HubDivider() }
                HStack(spacing: 10) {
                    Image(systemName: view.systemIcon).font(.system(size: 12)).frame(width: 20).foregroundColor(HubTheme.secondary)
                    Text(view.displayTitle).font(.system(size: 12.5))
                    Spacer()
                    toggle(!p.hiddenPages.contains(view.rawValue)) { _ in store.togglePage(view, in: id) }
                }
            }
            Text(tr("Une page coupée ici est cachée seulement pendant ce mode."))
                .font(.system(size: 11)).foregroundColor(HubTheme.muted)
        }

        HubLabel(tr("Sons et Mark"))
        HubCard {
            HubRow(title: tr("Couper les sons de Nook"), detail: nil) {
                toggle(p.mutesSounds) { v in store.update(id) { $0.mutesSounds = v } }
            }
            HubDivider()
            HubRow(title: tr("Mark dort"), detail: tr("Mark laisse place à une petite lune dans l’encoche fermée.")) {
                toggle(p.markSleeps) { v in store.update(id) { $0.markSleeps = v } }
            }
        }

        HubLabel(tr("Encoche fermée"))
        HubCard {
            HubRow(title: tr("À droite"), detail: tr("Ce que l’encoche fermée montre pendant ce mode.")) {
                Picker("", selection: Binding(get: { p.closedNotch }, set: { v in store.update(id) { $0.closedNotch = v } })) {
                    ForEach(ProfileClosedNotch.allCases) { c in Text(c.title).tag(c) }
                }
                .labelsHidden().frame(width: 170)
            }
        }

        HubLabel(tr("Demandes de Claude"))
        HubCard {
            HubRow(title: tr("Mettre les IA en silence"),
                   detail: tr("Les demandes et les fins de tâche n’ouvrent plus l’encoche et ne sonnent plus. Elles t’attendent dans la page du code.")) {
                toggle(p.silencesAgents) { v in store.update(id) { $0.silencesAgents = v } }
            }
        }
    }

    private func toggle(_ value: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Toggle("", isOn: Binding(get: { value }, set: set)).toggleStyle(.switch).labelsHidden()
    }

    private func openFocusSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension") { NSWorkspace.shared.open(url) }
    }
}
