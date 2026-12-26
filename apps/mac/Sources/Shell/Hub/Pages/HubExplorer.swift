import AppKit
import SwiftUI

// The Hub in Explorer mode: no sidebar, a search, your plugins with a live preview of
// each tool, the ones to discover, and a page per plugin with its features.

extension PluginManifest {
    /// The Hub page with the tools of this plugin, when Nook already has one.
    var toolsPage: HubPage? {
        switch id {
        case "screen", "colors", "camera": return .captures
        case "record", "replay":           return .markReplayClip
        case "clip":                       return .markClipboard
        case "ai":                         return .aiStats
        case "audio":                      return .markAudioMixer
        case "code":                       return .agents
        case "pass":                       return .vaultKeePass
        case "stocks":                     return .stocks
        case "shelf":                      return .shelf
        case "weather":                    return .weather
        case "profiles":                   return .profiles
        case "net":                        return .markSystem
        case "notes":                      return .markNotes
        case "menubar":                    return .menuBar
        case "touchbar":                   return .touchBar
        default:                           return nil
        }
    }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return true }
        let words = [name, summary] + tags + features.map(\.name) + basedOn.map(\.name)
        return words.contains { $0.localizedCaseInsensitiveContains(q) }
    }
}

// MARK: - Explorer

struct HubExplorerPage: View {
    @ObservedObject var router: HubRouter
    @ObservedObject private var plugins = PluginRegistry.shared
    @State private var query = ""
    @State private var tab: Tab = .mine
    @State private var tagFilter: String?
    @State private var pluginShown = false
    /// The plugin's tools, opened from its window with « Ouvrir ».
    @State private var toolsPage: HubPage?
    #if !APPSTORE
    @ObservedObject private var store = PluginStore.shared
    #endif
    @FocusState private var searchFocused: Bool

    enum Tab: Hashable { case mine, discover, updates }

    private let columns = [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)]

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 22)
                .padding(.top, 16)
                .padding(.bottom, 12)
            tabs
                .padding(.horizontal, 22)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch tab {
                    case .mine:     mine
                    case .discover: discover
                    case .updates:  updates
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
        }
        .sheet(isPresented: $pluginShown, onDismiss: { toolsPage = nil }) {
            PluginWindow(router: router, toolsPage: $toolsPage) { pluginShown = false }
        }
        .background(
            Button("") { searchFocused = true }
                .keyboardShortcut("k", modifiers: .command)
                .opacity(0)
        )
    }

    // MARK: Top

    private var topBar: some View {
        HStack(spacing: 10) {
            Text("Nook")
                .font(.system(size: 17, weight: .bold))
            Spacer(minLength: 12)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundColor(HubTheme.secondary)
                TextField(tr("Chercher un plugin, une fonction…"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .focused($searchFocused)
                Text("⌘K")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(HubTheme.muted)
            }
            .padding(.horizontal, 11)
            .frame(width: 340, height: 32)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(HubTheme.line))
            Spacer(minLength: 12)
            Button { router.page = .notchHome } label: {
                Label(tr("Personnaliser l’encoche"), systemImage: "rectangle.topthird.inset.filled")
            }
            .buttonStyle(HubButtonStyle())
            HubIconButton(symbol: "gearshape", help: tr("Réglages")) {
                router.page = router.lastSettings
            }
        }
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            tabButton(.mine, tr("Mes plugins · %1$@", plugins.installedManifests.count))
            tabButton(.discover, tr("Découvrir"))
            tabButton(.updates, updatesTitle)
            Spacer()
        }
        .overlay(alignment: .bottom) { HubDivider() }
    }

    private var updatesTitle: String {
        #if !APPSTORE
        let n = PluginStore.shared.updates.count
        return n > 0 ? tr("Mises à jour · %1$@", n) : tr("Mises à jour")
        #else
        return tr("Mises à jour")
        #endif
    }

    private func tabButton(_ value: Tab, _ title: String) -> some View {
        let selected = tab == value
        return Button { tab = value } label: {
            Text(title)
                .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                .foregroundColor(selected ? HubTheme.text : HubTheme.secondary)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(selected ? HubTheme.text : .clear).frame(height: 2)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Tabs

    private func filtered(_ list: [PluginManifest]) -> [PluginManifest] {
        list.filter { m in m.matches(query) && (tagFilter.map { m.tags.contains($0) } ?? true) }
    }

    @ViewBuilder private var mine: some View {
        let list = filtered(plugins.installedManifests)
        if let tip = plugins.suggestionsFromInstalledApps().first, query.isEmpty, tagFilter == nil {
            suggestion(tip)
        }
        tagBar(plugins.installedManifests)
        if list.isEmpty {
            empty(query.isEmpty && tagFilter == nil ? tr("Aucun plugin pour l’instant.") : tr("Aucun de tes plugins ne correspond."))
        } else {
            grid(list, adding: false)
        }
        if query.isEmpty, tagFilter == nil {
            Button { tab = .discover } label: {
                Label(tr("Ajouter un plugin"), systemImage: "plus")
            }
            .buttonStyle(HubButtonStyle())
        }
    }

    @ViewBuilder private var discover: some View {
        let list = filtered(plugins.availableManifests)
        tagBar(plugins.availableManifests)
        if list.isEmpty {
            empty(query.isEmpty && tagFilter == nil ? tr("Tu as déjà tous les plugins.") : tr("Aucun plugin ne correspond."))
        } else {
            grid(list, adding: true)
        }
    }

    private func grid(_ list: [PluginManifest], adding: Bool) -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 2) {
            ForEach(list) { m in
                PluginRow(manifest: m,
                          onAdd: adding ? { plugins.install(m.id) } : nil,
                          onOpen: { open(m) },
                          onTag: { tagFilter = $0 })
            }
        }
    }

    /// « Tout » and the tags of the plugins shown: a click keeps only the plugins with that tag.
    private func tagBar(_ list: [PluginManifest]) -> some View {
        var seen = Set<String>()
        let all = list.flatMap(\.tags).filter { seen.insert($0).inserted }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                filterChip(nil, tr("Tout"))
                ForEach(all, id: \.self) { t in filterChip(t, t) }
            }
        }
    }

    private func filterChip(_ value: String?, _ title: String) -> some View {
        let on = tagFilter == value
        return Button { tagFilter = value } label: {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 11.5, weight: on ? .semibold : .regular))
            }
            .foregroundColor(on ? .black : HubTheme.text)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(on ? HubTheme.text : Color.white.opacity(0.06)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var updates: some View {
        #if !APPSTORE
        PluginUpdatesView(router: router, onOpen: open)
        #else
        HubCard(padding: 16) {
            Text(tr("Les plugins se mettent à jour avec Nook, depuis l’App Store."))
                .font(.system(size: 12.5))
        }
        #endif
    }

    // MARK: Pieces

    private func suggestion(_ m: PluginManifest) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 15))
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 8).strokeBorder(HubTheme.line))
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Conseillé pour toi : %1$@", m.name))
                    .font(.system(size: 12.5, weight: .semibold))
                Text(tr("Une app qui va avec est installée sur ton Mac. Nook regarde seulement la liste de tes apps, rien ne sort de ton Mac."))
                    .font(.system(size: 11.5))
                    .foregroundColor(HubTheme.secondary)
            }
            Spacer(minLength: 8)
            Button(tr("Voir")) { open(m) }
                .buttonStyle(HubButtonStyle(primary: true))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(HubTheme.line))
    }

    private func empty(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundColor(HubTheme.secondary)
            .frame(maxWidth: .infinity, minHeight: 120)
    }

    private func open(_ m: PluginManifest) {
        router.pluginID = m.id
        pluginShown = true
    }
}

// MARK: - Rows

/// A plugin on one line: its icon, its name, what it is doing now (or what it does), its
/// labels, then its size. No box around it: a thin line under each one.
struct PluginRowContent: View {
    let manifest: PluginManifest
    var showsLive = true

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: manifest.icon)
                .font(.system(size: 15, weight: .regular))
                .foregroundColor(HubTheme.text)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.07)))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(manifest.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if manifest.beta { BetaBadge() }
                    ForEach(manifest.tags.prefix(3), id: \.self) { t in
                        TagChip(text: t)
                    }
                }
                if showsLive {
                    PluginLiveLine(manifest: manifest)
                } else {
                    Text(manifest.summary)
                        .font(.system(size: 11.5))
                        .foregroundColor(HubTheme.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
        }
    }
}

/// What the plugin is doing right now when it can say it, else what it does.
private struct PluginLiveLine: View {
    let manifest: PluginManifest
    @ObservedObject private var media = NotchMediaCenter.shared
    @ObservedObject private var clip = ClipboardManager.shared

    var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundColor(HubTheme.secondary)
            .lineLimit(1)
    }

    private var text: String {
        guard PluginRegistry.shared.isInstalled(manifest.id) else { return manifest.summary }
        switch manifest.id {
        case "music":
            let st = media.currentState
            return st.hasTrack ? "\(st.isPlaying ? "▶︎" : "❚❚")  \(st.title) · \(st.artist)" : tr("Rien ne joue")
        case "clip":
            return tr("%1$@ éléments copiés · %2$@ épinglés", clip.history.count, clip.history.filter(\.isPinned).count)
        default:
            return manifest.summary
        }
    }
}

/// A plugin's tag, written like a small code word: ‹audio›.
struct TagChip: View {
    let text: String
    var on = false
    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundColor(on ? .black : HubTheme.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(on ? HubTheme.text : Color.white.opacity(0.07)))
    }
}

/// A row of the Explorer: opens the plugin, « Ajouter » when not installed.
private struct PluginRow: View {
    let manifest: PluginManifest
    var onAdd: (() -> Void)? = nil
    let onOpen: () -> Void
    let onTag: (String) -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onOpen) {
                HStack(spacing: 8) {
                    PluginRowContent(manifest: manifest)
                    Text(HubPluginPage.size(PluginRegistry.shared.isInstalled(manifest.id)
                                            ? PluginRegistry.shared.usedSizeKB(manifest.id) : manifest.sizeKB))
                        .font(.system(size: 11))
                        .foregroundColor(HubTheme.muted)
                        .monospacedDigit()
                    if onAdd == nil {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(HubTheme.muted)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(manifest.name)
            if let onAdd {
                Button(tr("Ajouter"), action: onAdd)
                    .buttonStyle(HubButtonStyle(primary: true))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 60)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hover ? 0.04 : 0)))
        .overlay(alignment: .bottom) { Rectangle().fill(HubTheme.line).frame(height: 1).padding(.horizontal, 10) }
        .onHover { hover = $0 }
        .contextMenu {
            Section(tr("Voir les plugins")) {
                ForEach(manifest.tags, id: \.self) { t in Button(t) { onTag(t) } }
            }
        }
    }

}

struct BetaBadge: View {
    var body: some View {
        Text(tr("BÊTA"))
            .font(.system(size: 8.5, weight: .bold))
            .tracking(0.4)
            .foregroundColor(HubTheme.body)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.3)))
    }
}


#if !APPSTORE
/// The plugins with a newer version on GitHub, « Tout mettre à jour », and when Nook last looked.
private struct PluginUpdatesView: View {
    @ObservedObject var router: HubRouter
    let onOpen: (PluginManifest) -> Void
    @ObservedObject private var store = PluginStore.shared
    @ObservedObject private var plugins = PluginRegistry.shared

    var body: some View {
        let list = store.updates
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(list.isEmpty ? tr("Tous tes plugins sont à jour")
                                      : tr("%1$@ mises à jour", list.count))
                        .font(.system(size: 14, weight: .semibold))
                    Text(status)
                        .font(.system(size: 11.5))
                        .foregroundColor(HubTheme.secondary)
                }
                Spacer()
                Button {
                    Task { await store.check() }
                } label: {
                    if store.checking {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text(tr("Recherche…")) }
                    } else {
                        Text(tr("Rechercher"))
                    }
                }
                .buttonStyle(HubButtonStyle())
                .disabled(store.checking)
                if list.count > 1 {
                    Button(tr("Tout mettre à jour")) {
                        Task { for m in list { await store.install(m.id) } }
                    }
                    .buttonStyle(HubButtonStyle(primary: true))
                }
            }
            VStack(spacing: 0) {
                ForEach(list) { m in
                    if let e = store.update(for: m.id) {
                        HStack(spacing: 10) {
                            Button { onOpen(m) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: m.icon)
                                        .font(.system(size: 15))
                                        .frame(width: 36, height: 36)
                                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.07)))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("\(m.name)  \(store.version(m.id)) → \(e.version)")
                                            .font(.system(size: 13, weight: .semibold))
                                        Text(store.notes(e) ?? tr("Corrections et améliorations."))
                                            .font(.system(size: 11.5))
                                            .foregroundColor(HubTheme.secondary)
                                            .lineLimit(2)
                                    }
                                    Spacer(minLength: 8)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            PluginUpdateButton(id: m.id, entry: e)
                        }
                        .padding(.horizontal, 10)
                        .frame(minHeight: 62)
                        .overlay(alignment: .bottom) { Rectangle().fill(HubTheme.line).frame(height: 1) }
                    }
                }
            }
            Text(tr("Chaque version vient de github.com/originels/nook et n’est installée que si sa signature est celle de Nook. La version d’avant reste sur ton Mac pour revenir en arrière."))
                .font(.system(size: 11))
                .foregroundColor(HubTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var status: String {
        if store.checkFailed { return tr("GitHub n’a pas répondu. Nook réessaiera plus tard.") }
        guard let last = store.lastCheck else { return tr("Nook n’a pas encore regardé.") }
        let f = RelativeDateTimeFormatter()
        f.locale = LiveLanguage.shared.locale
        return tr("Vérifié %1$@", f.localizedString(for: last, relativeTo: Date()))
    }
}
#endif

/// The window over the Explorer: the plugin's page, then its tools with « Ouvrir », a way back
/// to the plugin and a cross to close.
private struct PluginWindow: View {
    @ObservedObject var router: HubRouter
    @Binding var toolsPage: HubPage?
    let onClose: () -> Void

    var body: some View {
        Group {
            if let page = toolsPage {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Button { toolsPage = nil } label: {
                            Label(PluginCatalog.manifest(router.pluginID)?.name ?? tr("Plugin"), systemImage: "chevron.left")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(HubTheme.secondary)
                        .keyboardShortcut("[", modifiers: .command)
                        Spacer()
                        HubIconButton(symbol: "xmark", help: tr("Fermer"), action: onClose)
                            .keyboardShortcut(.cancelAction)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 40)
                    .overlay(alignment: .bottom) { HubDivider() }
                    HubPageView(page: page, router: router)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .frame(width: 1000, height: 660)
            } else {
                HubPluginPage(router: router, onClose: onClose, onOpenTools: { toolsPage = $0 })
                    .frame(width: 780, height: 580)
            }
        }
        .background(HubTheme.panel)
        .preferredColorScheme(.dark)
    }
}
