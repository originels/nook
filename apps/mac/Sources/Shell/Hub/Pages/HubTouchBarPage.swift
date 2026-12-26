#if !APPSTORE
import SwiftUI
import UniformTypeIdentifiers

/// What Nook puts on the MacBook Pro's Touch Bar, and in which order. The sidebar shows this page
/// only on a Mac that has one.
struct HubTouchBarPage: View {
    @ObservedObject private var bar = NookTouchBar.shared
    @State private var shortcuts: [String] = []
    @State private var isAddingLink = false
    @State private var link = ""
    @State private var width: CGFloat = 0

    private static let pages: [IslandView] = IslandView.notchMainTabs + [.notes, .quickTranslate, .stocks, .shelf, .weather]

    var body: some View {
        HubPageScaffold(title: "Touch Bar", subtitle: tr("Choisis ce que Nook y affiche et dans quel ordre.")) {
            Button(tr("Remettre par défaut")) { withAnimation { bar.reset() } }
                .buttonStyle(HubButtonStyle())
        } content: {
            TouchBarPreview(pieces: bar.pieces, room: bar.room, used: $width)
                .opacity(bar.isOn ? 1 : 0.4)
            if width > bar.room + 1 {
                Label(tr("Il n’y a pas la place pour tout : retire un élément, sinon la Touch Bar cachera les derniers."), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5)).foregroundColor(HubTheme.secondary)
            }

            HubCard {
                HubRow(title: tr("Nook dans la Touch Bar"), detail: tr("Touche Mark, à droite, pour ouvrir ta barre. Une demande d’autorisation d’une IA s’affiche toute seule, avec Refuser et Accepter.")) {
                    Toggle("", isOn: $bar.isOn).toggleStyle(.switch).labelsHidden()
                }
                if bar.isOn {
                    HubDivider()
                    HubRow(title: tr("Toujours affichée"), detail: tr("Ta barre remplace celle des apps. La croix à gauche la ferme, Mark la rouvre.")) {
                        Toggle("", isOn: $bar.stays).toggleStyle(.switch).labelsHidden()
                    }
                    HubDivider()
                    HubRow(title: tr("Garder les boutons du Mac à droite"), detail: tr("Luminosité, volume, Siri. Sans eux, il y a plus de place.")) {
                        Toggle("", isOn: $bar.keepsControlStrip).toggleStyle(.switch).labelsHidden()
                    }
                }
            }

            HubLabel(tr("De gauche à droite"))
            HubCard {
                ForEach(Array(bar.pieces.enumerated()), id: \.element.id) { index, piece in
                    HStack(spacing: 8) {
                        icon(piece)
                        Text(piece.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 8)
                        HubIconButton(symbol: "chevron.up", help: tr("Vers la gauche")) { swap(index, index - 1) }
                            .disabled(index == 0).opacity(index == 0 ? 0.3 : 1)
                        HubIconButton(symbol: "chevron.down", help: tr("Vers la droite")) { swap(index, index + 1) }
                            .disabled(index == bar.pieces.count - 1).opacity(index == bar.pieces.count - 1 ? 0.3 : 1)
                        HubIconButton(symbol: "xmark", help: tr("Retirer")) { change { $0.removeAll { $0.id == piece.id } } }
                    }
                    .foregroundColor(HubTheme.text)
                    .frame(height: 26)
                    HubDivider()
                }
                Menu { choices } label: {
                    Label(tr("Ajouter"), systemImage: "plus").font(.system(size: 12, weight: .medium))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().frame(height: 24)
                if isAddingLink {
                    HStack(spacing: 8) {
                        TextField("https://…", text: $link).textFieldStyle(.roundedBorder).onSubmit(addLink)
                        Button(tr("Ajouter"), action: addLink).buttonStyle(HubButtonStyle(primary: true)).disabled(address == nil)
                        Button(tr("Annuler")) { isAddingLink = false }.buttonStyle(HubButtonStyle())
                    }
                }
            }
            Text(tr("La musique, l’usage et la batterie n’apparaissent que quand il y a quelque chose à montrer."))
                .font(.system(size: 11.5)).foregroundColor(HubTheme.muted)
        }
        .onAppear { bar.offerSeen() }
        .task { shortcuts = await MacShortcuts.names() }
    }

    @ViewBuilder private func icon(_ piece: TouchBarPiece) -> some View {
        if let action = piece.action, action.kind == .app {
            Image(nsImage: NSWorkspace.shared.icon(forFile: action.value)).resizable().frame(width: 18, height: 18).frame(width: 20)
        } else if piece.widget == .mark {
            Image(nsImage: NSImage(named: "MenuBarIcon") ?? NSImage()).renderingMode(.template).resizable().scaledToFit().frame(width: 18)
                .frame(width: 20)
        } else {
            Image(systemName: piece.symbol).font(.system(size: 11.5)).frame(width: 20)
        }
    }

    @ViewBuilder private var choices: some View {
        let there = Set(bar.pieces.compactMap(\.widget))
        ForEach(TouchBarWidget.allCases.filter { $0 == .space || !there.contains($0) }) { widget in
            Button { add(.init(widget)) } label: { Label(widget.title, systemImage: widget.symbol) }
        }
        Divider()
        Menu(tr("Une page de l’encoche")) {
            ForEach(Self.pages, id: \.self) { page in
                Button { add(.init(.init(kind: .page, value: page.rawValue))) } label: { Label(page.displayTitle, systemImage: page.systemIcon) }
            }
        }
        Button(tr("Ouvrir une app…"), action: addApp)
        Button(tr("Ouvrir un site…")) { (link, isAddingLink) = ("", true) }
        if !shortcuts.isEmpty {
            Menu(tr("Lancer un raccourci")) {
                ForEach(shortcuts, id: \.self) { name in Button(name) { add(.init(.init(kind: .shortcut, value: name))) } }
            }
        }
    }

    private func change(_ edit: (inout [TouchBarPiece]) -> Void) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { edit(&bar.pieces) }
    }

    private func add(_ piece: TouchBarPiece) { change { $0.append(piece) } }

    private func swap(_ a: Int, _ b: Int) {
        guard bar.pieces.indices.contains(a), bar.pieces.indices.contains(b) else { return }
        change { $0.swapAt(a, b) }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let path = panel.url?.path { add(.init(.init(kind: .app, value: path))) }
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
        add(.init(.init(kind: .link, value: address.absoluteString)))
        isAddingLink = false
    }
}

/// The bar itself, made of the same buttons, at the page's width.
struct TouchBarPreview: View {
    let pieces: [TouchBarPiece]
    let room: CGFloat
    /// What the pieces take, in the bar's points.
    @Binding var used: CGFloat

    var body: some View {
        GeometryReader { geo in
            let scale = min(1, geo.size.width / (room + 24))
            TouchBarRow(pieces: pieces, used: $used)
                .frame(width: room, height: 30)
                .clipped()
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
                .scaleEffect(scale)
                .frame(width: geo.size.width, height: 46)
        }
        .frame(height: 46)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct TouchBarRow: NSViewRepresentable {
    let pieces: [TouchBarPiece]
    @Binding var used: CGFloat

    func makeNSView(context: Context) -> NSStackView {
        let row = NSStackView()
        row.spacing = 8
        row.distribution = .fill
        row.appearance = NSAppearance(named: .darkAqua)
        row.setClippingResistancePriority(.defaultLow, for: .horizontal)
        return row
    }

    func updateNSView(_ row: NSStackView, context: Context) {
        guard context.coordinator.pieces != pieces else { return }
        context.coordinator.pieces = pieces
        row.arrangedSubviews.forEach { $0.removeFromSuperview() }
        // What is left goes to the empty spaces, else to the end.
        var spaces: [NSView] = []
        func space() -> NSView {
            let view = NSView()
            view.setContentHuggingPriority(.init(1), for: .horizontal)
            view.setContentCompressionResistancePriority(.init(1), for: .horizontal)
            spaces.append(view)
            return view
        }
        for piece in pieces {
            let view = piece.widget == .space ? space() : NookTouchBar.shared.view(for: piece)
            if piece.widget != .space { view.setContentHuggingPriority(.required, for: .horizontal) }
            row.addArrangedSubview(view)
        }
        if spaces.isEmpty { row.addArrangedSubview(space()) }
        for other in spaces.dropFirst() { other.widthAnchor.constraint(equalTo: spaces[0].widthAnchor).isActive = true }
        let width = row.arrangedSubviews.filter { !spaces.contains($0) }.map(\.fittingSize.width).reduce(0) { $0 + $1 + 8 }
        DispatchQueue.main.async { used = max(0, width - 8) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var pieces: [TouchBarPiece]? }
}
#endif
