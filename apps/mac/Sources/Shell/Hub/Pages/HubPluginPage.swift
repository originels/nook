import AppKit
import SwiftUI

/// The page of one plugin: what it is based on, its features (each can be turned off, and
/// says what it needs), and install / uninstall.
struct HubPluginPage: View {
    @ObservedObject var router: HubRouter
    /// Set when the page is shown as a window over the Explorer: a cross closes it.
    var onClose: (() -> Void)? = nil
    /// In the window: « Ouvrir » shows the plugin's tools there instead of leaving the Explorer.
    var onOpenTools: ((HubPage) -> Void)? = nil
    @ObservedObject private var plugins = PluginRegistry.shared
    #if !APPSTORE
    @ObservedObject private var store = PluginStore.shared
    #endif
    @State private var tab: Tab = .features
    @State private var confirmUninstall = false
    @State private var keepSettings = true
    @State private var freedKB: Int?

    enum Tab: Hashable { case features, plugin }

    private var manifest: PluginManifest? { PluginCatalog.manifest(router.pluginID) }

    var body: some View {
        if let m = manifest {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header(m)
                    if let freedKB {
                        uninstalled(m, freedKB)
                    } else {
                        if plugins.isInstalled(m.id) {
                            tabs
                            switch tab {
                            case .features: features(m)
                            case .plugin:   about(m)
                            }
                        } else {
                            features(m)
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .frame(maxWidth: 900, alignment: .leading)
            }
            .sheet(isPresented: $confirmUninstall) { uninstallSheet(m) }
            .onChange(of: router.pluginID) { freedKB = nil; tab = .features }
        } else {
            Text(tr("Ce plugin n’existe plus."))
                .foregroundColor(HubTheme.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Header

    private func header(_ m: PluginManifest) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: m.icon)
                .font(.system(size: 22, weight: .light))
                .frame(width: 52, height: 52)
                .background(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(HubTheme.line))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(m.name).font(.system(size: 20, weight: .bold))
                    if m.beta { BetaBadge() }
                }
                Text(m.summary)
                    .font(.system(size: 12.5))
                    .foregroundColor(HubTheme.secondary)
                Text(tr("Version %1$@ · %2$@", Self.version(m.id), Self.size(plugins.isInstalled(m.id) ? plugins.usedSizeKB(m.id) : m.sizeKB)))
                    .font(.system(size: 11))
                    .foregroundColor(HubTheme.muted)
                ForEach(m.basedOn, id: \.self) { base in
                    HStack(spacing: 6) {
                        Text(tr("Basé sur %1$@", base.name))
                            .font(.system(size: 11.5, weight: .medium))
                        if let url = base.url {
                            Button(tr("GitHub ↗")) { NSWorkspace.shared.open(url) }
                                .buttonStyle(.plain)
                                .font(.system(size: 11.5))
                                .foregroundColor(HubTheme.secondary)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 10)
            if freedKB == nil {
                if plugins.isInstalled(m.id) {
                    if let page = m.toolsPage {
                        Button(tr("Ouvrir")) {
                            if let onOpenTools { onOpenTools(page) } else { router.page = page }
                        }
                            .buttonStyle(HubButtonStyle(primary: true))
                    }
                    Button { confirmUninstall = true } label: {
                        Text(tr("Désinstaller"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(HubTheme.red)
                            .padding(.horizontal, 11)
                            .frame(height: 28)
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(HubTheme.red.opacity(0.45), lineWidth: 0.75))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Button(tr("Ajouter à Nook")) { plugins.install(m.id) }
                        .buttonStyle(HubButtonStyle(primary: true))
                }
            }
            if let onClose {
                HubIconButton(symbol: "xmark", help: tr("Fermer"), action: onClose)
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            tabButton(.features, tr("Fonctionnalités"))
            tabButton(.plugin, tr("Plugin"))
            Spacer()
        }
        .overlay(alignment: .bottom) { HubDivider() }
    }

    private func tabButton(_ value: Tab, _ title: String) -> some View {
        let selected = tab == value
        return Button { tab = value } label: {
            Text(title)
                .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                .foregroundColor(selected ? HubTheme.text : HubTheme.secondary)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .overlay(alignment: .bottom) { Rectangle().fill(selected ? HubTheme.text : .clear).frame(height: 2) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Features

    private func features(_ m: PluginManifest) -> some View {
        let installed = plugins.isInstalled(m.id)
        let _ = plugins.permissionsEpoch
        return VStack(alignment: .leading, spacing: 8) {
            HubCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(m.features.enumerated()), id: \.element.id) { index, f in
                        featureRow(m, f, installed: installed)
                        if index < m.features.count - 1 { HubDivider() }
                    }
                }
            }
            Text(installed
                 ? tr("Couper une fonctionnalité libère sa place et sa mémoire. Elle revient d’un clic.")
                 : tr("Chaque fonctionnalité dit ce qu’elle demande. Sans l’autorisation, elle reste éteinte."))
                .font(.system(size: 11))
                .foregroundColor(HubTheme.muted)
        }
    }

    private func featureRow(_ m: PluginManifest, _ f: PluginFeature, installed: Bool) -> some View {
        let missing = installed ? plugins.missingPermissions(m.id, f.id) : []
        let on = installed ? plugins.isOn(m.id, f.id) : f.onByDefault
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(f.name).font(.system(size: 12.5, weight: .medium))
                    Text(Self.size(f.sizeKB)).font(.system(size: 10.5)).foregroundColor(HubTheme.muted)
                }
                if !f.permissions.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(f.permissions, id: \.self) { p in
                            permissionChip(p, granted: !missing.contains(p), installed: installed)
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            if f.required {
                Text(tr("Toujours inclus"))
                    .font(.system(size: 11))
                    .foregroundColor(HubTheme.secondary)
            } else if installed {
                Toggle(f.name, isOn: Binding(get: { on }, set: { plugins.setFeature(m.id, f.id, on: $0) }))
                    .toggleStyle(PluginSwitchStyle())
                    .accessibilityLabel(f.name)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 50)
    }

    @ViewBuilder
    private func permissionChip(_ p: PluginPermission, granted: Bool, installed: Bool) -> some View {
        if !installed {
            chip(tr("Demande : %1$@", p.displayName), color: HubTheme.secondary)
        } else if granted {
            chip("✓ " + p.displayName, color: Color(hex: "#7EE2A8"))
        } else {
            HStack(spacing: 6) {
                chip(tr("%1$@ · pas encore autorisé", p.displayName), color: Color(hex: "#FFB38A"))
                Button(tr("Autoriser…")) {
                    Task {
                        await PluginPermissions.request(p)
                        plugins.refreshPermissions()
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
            }
        }
    }

    private func chip(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundColor(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(color.opacity(0.35)))
    }

    // MARK: Plugin tab

    private func about(_ m: PluginManifest) -> some View {
        HubCard(padding: 14) {
            versionRows(m)
            HubDivider()
            HubRow(title: tr("Place utilisée"), detail: tr("Seulement les fonctionnalités allumées.")) {
                Text(Self.size(plugins.usedSizeKB(m.id))).foregroundColor(HubTheme.secondary)
            }
            HubDivider()
            HubRow(title: tr("Où il apparaît"), detail: m.places.map(Self.placeName).joined(separator: " · ")) { EmptyView() }
        }
    }

    static func version(_ id: String) -> String {
        #if !APPSTORE
        return PluginStore.shared.version(id)
        #else
        return PluginCatalog.manifest(id)?.version ?? "1.0"
        #endif
    }

    /// The version here, where it comes from, a newer one on GitHub, and the way back.
    @ViewBuilder private func versionRows(_ m: PluginManifest) -> some View {
        #if !APPSTORE
        let downloaded = store.installed[m.id] != nil
        HubRow(title: tr("Version"), detail: nil) { Text(store.version(m.id)).foregroundColor(HubTheme.secondary) }
        HubDivider()
        HubRow(title: tr("Source"),
               detail: downloaded ? tr("Téléchargé depuis github.com/originels/nook.") : tr("Inclus dans Nook.")) {
            Text(downloaded ? tr("Signature vérifiée") : tr("Avec Nook")).foregroundColor(HubTheme.secondary)
        }
        if let e = store.update(for: m.id) {
            HubDivider()
            HubRow(title: tr("Version %1$@ disponible", e.version), detail: store.notes(e)) {
                PluginUpdateButton(id: m.id, entry: e)
            }
        }
        if let prev = store.previous(m.id) {
            HubDivider()
            HubRow(title: tr("Revenir à la version %1$@", prev),
                   detail: tr("Gardée sur ton Mac. Tu pourras remettre la nouvelle depuis Mises à jour.")) {
                Button(tr("Revenir")) { store.revert(m.id) }
                    .buttonStyle(HubButtonStyle())
            }
        }
        #else
        HubRow(title: tr("Version"), detail: nil) { Text(m.version).foregroundColor(HubTheme.secondary) }
        #endif
    }

    // MARK: Uninstall

    private func uninstallSheet(_ m: PluginManifest) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("Désinstaller %1$@ ?", m.name))
                .font(.system(size: 16, weight: .bold))
            VStack(alignment: .leading, spacing: 6) {
                HubLabel(tr("Disparaît de Nook"))
                Text(m.features.map(\.name).joined(separator: " · "))
                    .font(.system(size: 12))
                Text(m.places.map(Self.placeName).joined(separator: " · "))
                    .font(.system(size: 12))
                    .foregroundColor(HubTheme.secondary)
            }
            if let keep = Self.untouched(m) {
                Text(keep)
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: "#7EE2A8"))
            }
            Toggle(tr("Garder mes réglages, si je le réinstalle un jour"), isOn: $keepSettings)
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
            HStack {
                Spacer()
                Button(tr("Annuler")) { confirmUninstall = false }
                    .buttonStyle(HubButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(tr("Désinstaller")) {
                    let size = plugins.usedSizeKB(m.id)
                    plugins.uninstall(m.id, keepSettings: keepSettings)
                    confirmUninstall = false
                    freedKB = size
                }
                .buttonStyle(HubButtonStyle(primary: true))
            }
        }
        .padding(22)
        .frame(width: 440)
        .background(Color.black)
        .preferredColorScheme(.dark)
    }

    private func uninstalled(_ m: PluginManifest, _ kb: Int) -> some View {
        HubCard(padding: 18) {
            Text(tr("%1$@ est désinstallé · %2$@ libérés", m.name, Self.size(kb)))
                .font(.system(size: 13.5, weight: .semibold))
            HStack(spacing: 8) {
                Button(tr("Retour à Nook")) { if let onClose { onClose() } else { router.page = .explorer } }
                    .buttonStyle(HubButtonStyle(primary: true))
                Button(tr("Réinstaller")) {
                    plugins.install(m.id)
                    freedKB = nil
                }
                .buttonStyle(HubButtonStyle())
            }
        }
    }

    // MARK: Helpers

    static func size(_ kb: Int) -> String {
        kb >= 1000 ? tr("%1$@ Mo", String(format: "%.1f", Double(kb) / 1000).replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ","))
                   : tr("%1$@ Ko", kb)
    }

    static func placeName(_ p: PluginPlace) -> String {
        switch p {
        case .closedNotch: return tr("Encoche fermée")
        case .notchPage:   return tr("Page de l’encoche")
        case .homeCard:    return tr("Carte de l’accueil")
        case .hubCard:     return tr("Hub")
        case .menuBar:     return tr("Barre des menus")
        case .shortcut:    return tr("Raccourci")
        }
    }

    /// What uninstalling never touches, said in green.
    static func untouched(_ m: PluginManifest) -> String? {
        switch m.id {
        case "pass":  return tr("Ton fichier .kdbx n’est jamais touché.")
        case "clip":  return tr("Ce que tu as déjà collé ailleurs ne bouge pas.")
        case "music": return tr("Musique et Spotify ne sont pas touchés.")
        case "cal":   return tr("Ton calendrier et tes rappels restent dans macOS.")
        default:      return nil
        }
    }
}

/// On: white track, black knob. Off: dark track, grey knob. Clear at a glance on pure black.
struct PluginSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? HubTheme.text : Color.white.opacity(0.14))
                Circle()
                    .fill(configuration.isOn ? Color.black : HubTheme.secondary)
                    .frame(width: 16, height: 16)
                    .padding(3)
            }
            .frame(width: 40, height: 22)
            .animation(.easeOut(duration: 0.15), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? tr("Activé") : tr("Désactivé"))
        .accessibilityAddTraits(.isToggle)
    }
}

#if !APPSTORE
/// « Mettre à jour », then the progress, the check, or why it failed.
struct PluginUpdateButton: View {
    let id: String
    let entry: PluginIndex.Entry
    @ObservedObject private var store = PluginStore.shared

    var body: some View {
        switch store.work[id] {
        case .downloading(let f):
            HStack(spacing: 6) {
                ProgressView(value: f).frame(width: 70)
                Text("\(Int(f * 100)) %").font(.system(size: 11)).foregroundColor(HubTheme.secondary).monospacedDigit()
            }
        case .verifying:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(tr("Vérification…")).font(.system(size: 11)).foregroundColor(HubTheme.secondary)
            }
        case .failed(let why):
            HStack(spacing: 8) {
                Text(why).font(.system(size: 11)).foregroundColor(HubTheme.red).lineLimit(2)
                Button(tr("Réessayer")) { Task { await store.install(id) } }.buttonStyle(HubButtonStyle())
            }
        case nil:
            if store.fits(entry) {
                Button(tr("Mettre à jour")) { Task { await store.install(id) } }
                    .buttonStyle(HubButtonStyle(primary: true))
            } else {
                Text(tr("Demande Nook %1$@", entry.minNook ?? ""))
                    .font(.system(size: 11)).foregroundColor(HubTheme.secondary)
            }
        }
    }
}
#endif
