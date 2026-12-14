#if !APPSTORE
import SwiftUI
import UniformTypeIdentifiers

/// The round buttons under the open notch: on or off, where they are, what each one does.
struct HubFloatingButtons: View {
    @ObservedObject private var floating = FloatingButtons.shared
    @State private var shortcuts: [String] = []
    @State private var isAddingLink = false
    @State private var link = ""

    private static let pages: [IslandView] = IslandView.notchMainTabs + [.notes, .quickTranslate]

    var body: some View {
        HubLabel(tr("Boutons sous l’encoche"))
        HubCard {
            HubRow(title: tr("Petits boutons ronds qui flottent sous l’encoche ouverte")) {
                Toggle("", isOn: $floating.isOn.animation()).toggleStyle(.switch).labelsHidden()
            }
            if floating.isOn {
                HubDivider()
                HubRow(title: tr("Place")) {
                    Picker("", selection: $floating.place) { ForEach(FloatingButtons.Place.allCases) { Text($0.title).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                }
                ForEach(Array(floating.buttons.enumerated()), id: \.element.id) { index, button in
                    HubDivider()
                    HStack(spacing: 8) {
                        icon(button)
                        Text(button.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 8)
                        Menu(tr("Changer")) { choices { floating.buttons[index] = $0 } }.menuStyle(.borderlessButton).fixedSize().font(.system(size: 11.5))
                        HubIconButton(symbol: "chevron.up", help: tr("Avancer")) { swap(index, index - 1) }
                            .disabled(index == 0).opacity(index == 0 ? 0.3 : 1)
                        HubIconButton(symbol: "chevron.down", help: tr("Reculer")) { swap(index, index + 1) }
                            .disabled(index == floating.buttons.count - 1).opacity(index == floating.buttons.count - 1 ? 0.3 : 1)
                        HubIconButton(symbol: "xmark", help: tr("Retirer")) { withAnimation { _ = floating.buttons.remove(at: index) } }
                    }
                    .frame(height: 26)
                }
                HubDivider()
                if floating.buttons.count < FloatingButtons.limit {
                    Menu { choices { new in withAnimation { floating.buttons.append(new) } } } label: {
                        Label(tr("Ajouter"), systemImage: "plus").font(.system(size: 12, weight: .medium))
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(height: 24)
                } else {
                    Text(tr("%1$@ boutons au maximum", FloatingButtons.limit)).font(.system(size: 11.5)).foregroundColor(HubTheme.muted)
                }
                if isAddingLink {
                    HStack(spacing: 8) {
                        TextField("https://…", text: $link).textFieldStyle(.roundedBorder).onSubmit(addLink)
                        Button(tr("Ajouter"), action: addLink).buttonStyle(HubButtonStyle(primary: true)).disabled(address == nil)
                        Button(tr("Annuler")) { isAddingLink = false }.buttonStyle(HubButtonStyle())
                    }
                }
            }
        }
        .task(id: floating.isOn) { if floating.isOn { shortcuts = await MacShortcuts.names() } }
    }

    @ViewBuilder private func icon(_ button: FloatingButton) -> some View {
        if button.kind == .app {
            Image(nsImage: NSWorkspace.shared.icon(forFile: button.value)).resizable().frame(width: 18, height: 18).frame(width: 20)
        } else {
            Image(systemName: button.symbol).font(.system(size: 11.5)).frame(width: 20)
        }
    }

    @ViewBuilder private func choices(_ pick: @escaping (FloatingButton) -> Void) -> some View {
        Menu(tr("Une action de Nook")) {
            ForEach(HomeButton.allCases.filter { $0 != .volume }) { item in
                Button { pick(.init(kind: .button, value: item.rawValue)) } label: { Label(item.title, systemImage: item.symbol) }
            }
        }
        Menu(tr("Une page de l’encoche")) {
            ForEach(Self.pages, id: \.self) { page in
                Button { pick(.init(kind: .page, value: page.rawValue)) } label: { Label(page.displayTitle, systemImage: page.systemIcon) }
            }
        }
        Button(tr("Ouvrir une app…")) { if let path = chooseApp() { pick(.init(kind: .app, value: path)) } }
        if floating.buttons.count < FloatingButtons.limit {
            Button(tr("Ouvrir un site…")) { (link, isAddingLink) = ("", true) }
        }
        if !shortcuts.isEmpty {
            Menu(tr("Lancer un raccourci")) {
                ForEach(shortcuts, id: \.self) { name in Button(name) { pick(.init(kind: .shortcut, value: name)) } }
            }
        }
    }

    private func chooseApp() -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    /// Web addresses only.
    private var address: URL? {
        let text = link.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: text.contains("://") ? text : "https://" + text),
              ["http", "https"].contains(url.scheme?.lowercased()), url.host?.contains(".") == true else { return nil }
        return url
    }

    private func addLink() {
        guard let address else { return }
        withAnimation { floating.buttons.append(.init(kind: .link, value: address.absoluteString)) }
        isAddingLink = false
    }

    private func swap(_ a: Int, _ b: Int) {
        guard floating.buttons.indices.contains(a), floating.buttons.indices.contains(b) else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { floating.buttons.swapAt(a, b) }
    }
}
#endif
