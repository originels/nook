#if !APPSTORE
import SwiftUI

/// Which icons the menu bar shows, and which wait behind the snowflake.
struct HubMenuBarPage: View {
    @ObservedObject private var manager = MenuBarManager.shared
    @Environment(\.controlActiveState) private var activity
    @State private var isShown = false

    var body: some View {
        HubPageScaffold(title: tr("Barre des menus"), subtitle: tr("Cache les icônes dont tu n’as pas besoin en haut de l’écran.")) {
            if MenuBarManager.program != nil {
                Toggle("", isOn: Binding(get: { manager.isOn }, set: { manager.set($0) })).toggleStyle(.switch).labelsHidden()
            }
        } content: {
            if MenuBarManager.program == nil {
                note(tr("Il faut macOS 26 pour cacher les icônes de la barre des menus."))
            } else if let failure = manager.failure {
                note(failure)
            } else if !manager.isOn {
                note(tr("Une fois activé, un flocon apparaît en haut de l’écran : clique dessus pour voir les icônes cachées. En désactivant, toutes les icônes reviennent."))
            } else if let report = manager.report {
                content(report)
            } else {
                note(tr("Démarrage…"))
            }
        }
        .onAppear { isShown = true; tell() }
        .onDisappear { isShown = false; tell() }
        .onChange(of: activity) { tell() }
    }

    private func tell() { manager.edit(visible: isShown, key: activity == .key) }

    private func note(_ text: String) -> some View {
        HubCard { Text(text).font(.system(size: 12.5)).foregroundColor(HubTheme.secondary) }
    }

    @ViewBuilder private func content(_ report: MenuBarReport) -> some View {
        if !report.accessibility {
            HubCard {
                HubRow(title: tr("Autorisation nécessaire"), detail: tr("Pour déplacer les icônes des autres apps, macOS demande l’accès Accessibilité.")) {
                    Button(tr("Autoriser")) { manager.send(.allowAccessibility) }.buttonStyle(HubButtonStyle(primary: true))
                }
            }
        } else {
            if let error = report.error { note(error) }
            if report.icons.isEmpty {
                note(report.phase == "failed" ? tr("La barre des menus n’a pas pu être lue. Nouvel essai en cours…") : tr("Lecture de la barre des menus…"))
            } else {
                MenuBarSectionBox(name: tr("Visibles"), hint: tr("Toujours en haut de l’écran"), section: "visible", report: report)
                MenuBarSectionBox(name: tr("Cachées"), hint: tr("Un clic sur le flocon les montre"), section: "hidden", report: report)
                MenuBarSectionBox(name: tr("Toujours cachées"), hint: tr("⌥ + clic sur le flocon les montre"), section: "alwaysHidden", report: report)
                Text(tr("Fais glisser une icône, ou fais un clic droit dessus, pour la changer de place."))
                    .font(.system(size: 11)).foregroundColor(HubTheme.muted)
            }
            if !report.screenRecording {
                HubCard {
                    HubRow(title: tr("Voir les vraies icônes"), detail: tr("Facultatif : sans l’enregistrement de l’écran, l’icône de l’app est affichée à la place.")) {
                        Button(tr("Autoriser")) { manager.send(.allowScreenRecording) }.buttonStyle(HubButtonStyle())
                    }
                }
            }
        }
        HubLabel(tr("Comportement"))
        HubCard {
            HubRow(title: tr("Montrer les icônes cachées"), detail: tr("Automatique : sous la barre quand il n’y a pas assez de place en haut.")) {
                Picker("", selection: setting(\.mode)) {
                    Text(tr("Automatique")).tag("automatic")
                    Text(tr("Dans la barre")).tag("inline")
                    Text(tr("En dessous")).tag("frostBar")
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 300)
            }
            HubDivider()
            HubRow(title: tr("Les cacher à nouveau tout seul")) {
                HStack(spacing: 10) {
                    if report.settings.autoRehide {
                        Picker("", selection: setting(\.delay)) {
                            ForEach(Array(Set([5, 10, 15, 30, 60, report.settings.delay])).sorted(), id: \.self) { Text(tr("après %1$@ s", Int($0))).tag($0) }
                        }
                        .labelsHidden().frame(width: 120)
                    }
                    Toggle("", isOn: setting(\.autoRehide)).toggleStyle(.switch).labelsHidden()
                }
            }
            HubDivider()
            HubRow(title: tr("Les cacher dès que tu as fini"), detail: tr("Après la fermeture d’un menu, ou quand tu changes d’app.")) {
                Toggle("", isOn: setting(\.smartRehide)).toggleStyle(.switch).labelsHidden()
                    .disabled(!report.settings.autoRehide)
            }
            HubDivider()
            HubRow(title: tr("Garder la place de chaque icône"), detail: tr("Quand une app redémarre, son icône retourne où tu l’avais mise.")) {
                Toggle("", isOn: setting(\.keepSections)).toggleStyle(.switch).labelsHidden()
            }
        }
    }

    private func setting<Value>(_ path: WritableKeyPath<MenuBarSettings, Value>) -> Binding<Value> {
        Binding(get: { (manager.report?.settings ?? MenuBarSettings())[keyPath: path] }, set: { value in
            var settings = manager.report?.settings ?? MenuBarSettings()
            settings[keyPath: path] = value
            manager.send(.settings(settings))
        })
    }
}

/// One of the three groups: its icons in the order of the menu bar.
private struct MenuBarSectionBox: View {
    let name: String, hint: String, section: String
    let report: MenuBarReport
    @State private var isTarget = false

    private var icons: [MenuBarIcon] { report.icons.filter { $0.section == section } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HubLabel(name)
                Text(hint).font(.system(size: 10.5)).foregroundColor(HubTheme.muted)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(icons.enumerated()), id: \.element.id) { index, icon in
                        MenuBarIconTile(icon: icon)
                            .draggable("nook-menubar:\(icon.id)") { MenuBarIconTile(icon: icon) }
                            .dropDestination(for: String.self) { dropped, place in drop(dropped, at: index + (place.x > 22 ? 1 : 0)) }
                            .contextMenu { if icon.isMovable { menu(icon, at: index) } }
                    }
                    if icons.isEmpty {
                        Text(tr("Glisse une icône ici")).font(.system(size: 11.5)).foregroundColor(HubTheme.muted).padding(.leading, 4)
                    }
                }
                .padding(10)
            }
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(isTarget ? 0.08 : 0)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(isTarget ? 0.3 : 0.09), lineWidth: 0.75))
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { dropped, _ in drop(dropped, at: icons.count) } isTargeted: { isTarget = $0 }
        }
    }

    @ViewBuilder private func menu(_ icon: MenuBarIcon, at index: Int) -> some View {
        if section != "visible" { Button(tr("Afficher")) { move(icon.id, to: "visible", at: 0) } }
        if section != "hidden" { Button(tr("Cacher")) { move(icon.id, to: "hidden", at: 0) } }
        if section != "alwaysHidden" { Button(tr("Toujours cacher")) { move(icon.id, to: "alwaysHidden", at: 0) } }
        Divider()
        Button(tr("Vers la gauche")) { move(icon.id, to: section, at: index - 1) }.disabled(index == 0)
        Button(tr("Vers la droite")) { move(icon.id, to: section, at: index + 1) }
            .disabled(index + 1 >= icons.count || !icons[index + 1].isMovable)
    }

    /// `index` counts the icons as shown: the one that moves is taken out first.
    private func drop(_ dropped: [String], at index: Int) -> Bool {
        guard let text = dropped.first, text.hasPrefix("nook-menubar:"), let id = UInt32(text.dropFirst(13)),
              let icon = report.icons.first(where: { $0.id == id }), icon.isMovable else { return false }
        let from = icons.firstIndex { $0.id == id }
        let to = from.map { $0 < index ? index - 1 : index } ?? index
        guard to != from else { return false }
        move(id, to: section, at: to)
        return true
    }

    private func move(_ id: UInt32, to section: String, at index: Int) {
        MenuBarManager.shared.send(.move(id, section: section, index: max(0, index)))
    }
}

private struct MenuBarIconTile: View {
    let icon: MenuBarIcon

    private var picture: NSImage? {
        if let data = icon.image, let image = NSImage(data: data) {
            image.isTemplate = icon.isTemplate
            return image
        }
        guard let bundle = icon.bundle, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return nil }
        return NSWorkspace.shared.icon(forFile: app.path)
    }

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let picture {
                    Image(nsImage: picture).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "app.dashed")
                }
            }
            .frame(height: 20)
            Text(icon.name).font(.system(size: 9)).lineLimit(1).foregroundColor(HubTheme.secondary)
        }
        .padding(.horizontal, 5)
        .frame(width: 64, height: 44)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
        .opacity(icon.isMoving ? 0.4 : icon.isMovable ? 1 : 0.6)
        .help(icon.isMovable ? icon.name : tr("%1$@ : macOS la garde à sa place", icon.name))
    }
}
#endif
