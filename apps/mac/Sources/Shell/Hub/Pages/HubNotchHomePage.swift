import SwiftUI

#if !APPSTORE

/// What the open notch shows: the two cards, the buttons, the pages at the top. The preview is the
/// notch itself, drawn with the choices as they are made.
struct HubNotchHomePage: View {
    @ObservedObject private var layout = NotchLayout.shared
    @ObservedObject private var side = SideNotch.shared
    @ObservedObject private var position = NotchPosition.shared
    @ObservedObject private var state = AppState.shared
    @ObservedObject private var snap = WindowSnap.shared
    @ObservedObject private var clock = NotchClock.shared
    @ObservedObject private var activity = DayActivity.shared
    @State private var canMoveWindows = WindowSnap.isAllowed

    private var cards: Set<HomeCard> { layout.size == .large ? [layout.leftCard, layout.rightCard] : [layout.middleCard] }

    var body: some View {
        HubPageScaffold(title: "Organiser l’encoche", subtitle: "Choisis ce qui s’affiche et dans quel ordre.") {
            Button("Remettre par défaut") { withAnimation { layout.reset() } }
                .buttonStyle(HubButtonStyle())
        } content: {
            NotchHomePreview()

            HubLabel("Position")
            HubCard {
                HubRow(title: "Verrouiller la position",
                       detail: position.locked ? "Déverrouille-la pour faire glisser l’encoche fermée le long des quatre bords de l’écran."
                                               : "Attrape l’encoche et glisse-la vers un bord. Elle s’ouvre au clic, pas au survol, tant qu’elle est déverrouillée.") {
                    Toggle("", isOn: $position.locked).toggleStyle(.switch).labelsHidden()
                }
                if state.islandPlacement != .notch {
                    HubDivider()
                    HubRow(title: "L’encoche est ailleurs sur l’écran") {
                        Button("Remettre à l’encoche du Mac") { position.reset() }.buttonStyle(HubButtonStyle())
                    }
                }
            }

            HubLabel("Taille")
            HubCard {
                HubRow(title: "Encoche ouverte", detail: "Normale et petite : moins larges sur toutes les pages, avec un seul bloc à l’accueil et moins de boutons.") {
                    Picker("", selection: $layout.size.animation()) {
                        ForEach(NotchSize.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
                }
                HubDivider()
                HubRow(title: "Boutons", detail: "En haut et en bas de l’encoche.") {
                    Picker("", selection: $layout.smallIcons.animation()) {
                        Text("Normaux").tag(false)
                        Text("Petits").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 180)
                }
            }

            HubLabel(layout.size != .large ? "Le bloc du milieu" : "Les cartes")
            HubCard {
                if layout.size != .large {
                    HubRow(title: "Au milieu", detail: "Le miroir prend sa place quand tu l’ouvres.") {
                        cardPicker($layout.middleCard.animation())
                    }
                } else {
                    HubRow(title: "À gauche") { cardPicker(placing(left: true)) }
                    HubDivider()
                    HubRow(title: "À droite", detail: "Le miroir et les paroles s’ouvrent à côté de la musique.") { cardPicker(placing(left: false)) }
                }
            }

            if cards.contains(.clock) { clockCard }
            if cards.contains(.activity) { activityCard }

            HStack(alignment: .top, spacing: 12) {
                list("En haut à gauche", fits: .max, $layout.tabs, $layout.hiddenTabs, \.displayTitle, \.systemIcon)
                list("En haut à droite", fits: layout.size.top(notch: state.notchWidth), $layout.topButtons, $layout.hiddenTopButtons, \.title, \.symbol)
            }
            HStack(alignment: .top, spacing: 12) {
                list("En bas à gauche", fits: layout.size.bottomLeft, $layout.leftButtons, $layout.hiddenLeftButtons, \.title, \.symbol)
                list("En bas à droite", fits: layout.size.bottomRight, $layout.buttons, $layout.hiddenButtons, \.title, \.symbol)
            }

            HubFloatingButtons()

            HubLabel("Son, luminosité et messages")
            HubCard {
                HubRow(title: "Les sortir du bord de l’écran", detail: "Comme une deuxième encoche. Sinon, ils s’affichent sous l’encoche.") {
                    Toggle("", isOn: $side.isOn).toggleStyle(.switch).labelsHidden()
                }
                if side.isOn {
                    HubDivider()
                    HubRow(title: "Côté") {
                        Picker("", selection: $side.onRight) {
                            Text("Gauche").tag(false)
                            Text("Droite").tag(true)
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                    }
                    HubDivider()
                    HubRow(title: "Hauteur") {
                        HStack(spacing: 8) {
                            Picker("", selection: $side.height) { ForEach(SideNotch.Height.allCases) { Text($0.title).tag($0) } }
                                .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                            Button("Essayer") { side.example() }.buttonStyle(HubButtonStyle())
                        }
                    }
                    HubDivider()
                    HubRow(title: "Barre du son et de la luminosité") {
                        Picker("", selection: $side.upright) {
                            Text("Debout").tag(true)
                            Text("Couchée").tag(false)
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                    }
                }
            }

            HubLabel("Ranger les fenêtres")
            HubCard {
                HubRow(title: "Approche une fenêtre de l’encoche pour la ranger", detail: "L’encoche s’agrandit : lâche la fenêtre sur la place que tu veux.") {
                    Toggle("", isOn: $snap.isOn).toggleStyle(.switch).labelsHidden()
                }
                if snap.isOn, !canMoveWindows {
                    HubDivider()
                    HubRow(title: "Autorisation nécessaire", detail: "Pour déplacer les fenêtres des autres apps, macOS demande l’accès Accessibilité.") {
                        Button("Autoriser") {
                            canMoveWindows = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
                        }
                        .buttonStyle(HubButtonStyle(primary: true))
                    }
                }
                if snap.isOn {
                    HubDivider()
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], spacing: 12) {
                        ForEach(SnapLayout.allCases) { layout in
                            let shown = !snap.hidden.contains(layout)
                            Button { if shown { snap.hidden.insert(layout) } else { snap.hidden.remove(layout) } } label: {
                                VStack(spacing: 8) {
                                    SnapTile(layout: layout).frame(width: SnapGeometry.tile.width, height: SnapGeometry.tile.height)
                                    Label(layout.title, systemImage: shown ? "checkmark.circle.fill" : "circle").font(.system(size: 11)).lineLimit(1)
                                }
                                .foregroundColor(HubTheme.text)
                                .opacity(shown ? 1 : 0.4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .onAppear { canMoveWindows = WindowSnap.isAllowed }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in canMoveWindows = WindowSnap.isAllowed }

            HubLabel("Mac verrouillé")
            HubCard {
                HubRow(title: "Afficher l’encoche fermée sur l’écran verrouillé",
                       detail: "À gauche Mark ou la musique, à droite un cadenas et Touch ID. Elle ne peut pas s’ouvrir tant que le Mac est verrouillé.") {
                    Toggle("", isOn: $layout.showWhenLocked).toggleStyle(.switch).labelsHidden()
                }
            }
        }
    }

    private var clockCard: some View {
        HubCard {
            HubRow(title: "Lancer aussi le minuteur dans l’app Horloge",
                   detail: "Apple ne laisse pas les autres apps lire ni régler Horloge. Dans l’app Raccourcis, crée un raccourci nommé « \(NotchClock.shortcutName) » avec l’action « Démarrer un minuteur », qui reçoit le nombre de minutes : Nook le lancera en même temps que le sien.") {
                HStack(spacing: 8) {
                    Button("Raccourcis") { NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Shortcuts.app"), configuration: .init()) }
                        .buttonStyle(HubButtonStyle())
                    Toggle("", isOn: Binding(get: { clock.usesShortcut }, set: { clock.usesShortcut = $0 })).toggleStyle(.switch).labelsHidden()
                }
            }
        }
    }

    private var activityCard: some View {
        HubCard {
            HubRow(title: "Activité du jour", detail: activity.file.map { "Lue dans « \($0.lastPathComponent) »" }
                   ?? "Ton Mac n’a pas les données Santé : c’est ton iPhone qui les envoie par iCloud Drive.") {
                HStack(spacing: 8) {
                    if activity.file != nil { Button("Retirer") { activity.forget() }.buttonStyle(HubButtonStyle()) }
                    Button("Choisir le fichier") { activity.choose() }.buttonStyle(HubButtonStyle(primary: activity.file == nil))
                }
            }
            if activity.file == nil {
                HubDivider()
                Text("""
                Sur ton iPhone, dans Raccourcis :
                1. Crée un raccourci qui cherche tes pas et ta distance d’aujourd’hui dans Santé, et en fait la somme.
                2. Ajoute un texte avec une ligne par chiffre, par exemple « pas 8421 » et « distance 5,2 ». Tu peux ajouter « calories » et « minutes ».
                3. Enregistre ce texte dans iCloud Drive, en remplaçant le fichier à chaque fois.
                4. Fais une automatisation qui lance le raccourci plusieurs fois par jour.
                """)
                .font(.system(size: 11.5)).foregroundColor(HubTheme.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func placing(left: Bool) -> Binding<HomeCard> {
        Binding(get: { left ? layout.leftCard : layout.rightCard },
                set: { card in withAnimation { layout.place(card, left: left) } })
    }

    private func cardPicker(_ selection: Binding<HomeCard>) -> some View {
        Picker("", selection: selection) {
            ForEach(HomeCard.allCases) { Text($0.title).tag($0) }
        }
        .labelsHidden()
        .frame(width: 180)
    }

    private func list<Item: Hashable>(_ name: String, fits: Int, _ items: Binding<[Item]>, _ hidden: Binding<Set<Item>>,
                                      _ title: KeyPath<Item, String>, _ symbol: KeyPath<Item, String>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HubLabel(name)
            HubCard {
                HubOrderList(items: items, hidden: hidden, title: title, symbol: symbol, fits: fits)
            }
        }
    }
}

/// What is shown at one place, in order: arrows to move, a cross to take away, a menu to add.
private struct HubOrderList<Item: Hashable>: View {
    @Binding var items: [Item]
    @Binding var hidden: Set<Item>
    let title: KeyPath<Item, String>
    let symbol: KeyPath<Item, String>
    /// How many this size has room for: the next ones are greyed.
    let fits: Int

    private var shown: [Item] { items.filter { !hidden.contains($0) } }

    var body: some View {
        let shown = shown, others = items.filter(hidden.contains)
        ForEach(Array(shown.enumerated()), id: \.element) { index, item in
            HStack(spacing: 6) {
                Image(systemName: item[keyPath: symbol]).font(.system(size: 11.5)).frame(width: 20)
                Text(item[keyPath: title]).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                if index >= fits {
                    Text("pas la place").font(.system(size: 10.5)).lineLimit(1)
                }
                Spacer(minLength: 8)
                HubIconButton(symbol: "chevron.up", help: "Monter") { swap(index, index - 1) }
                    .disabled(index == 0).opacity(index == 0 ? 0.3 : 1)
                HubIconButton(symbol: "chevron.down", help: "Descendre") { swap(index, index + 1) }
                    .disabled(index == shown.count - 1).opacity(index == shown.count - 1 ? 0.3 : 1)
                HubIconButton(symbol: "xmark", help: "Retirer") { change { _ = hidden.insert(item) } }
            }
            .foregroundColor(index < fits ? HubTheme.text : HubTheme.muted)
            .frame(height: 24)
            HubDivider()
        }
        if others.isEmpty {
            Text("Tout est déjà affiché").font(.system(size: 11.5)).foregroundColor(HubTheme.muted).frame(height: 24)
        } else {
            Menu {
                ForEach(others, id: \.self) { item in
                    Button { add(item) } label: { Label(item[keyPath: title], systemImage: item[keyPath: symbol]) }
                }
            } label: {
                Label("Ajouter", systemImage: "plus").font(.system(size: 12, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(height: 24)
        }
    }

    private func change(_ edit: () -> Void) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { edit() }
    }

    private func swap(_ index: Int, _ other: Int) {
        guard shown.indices.contains(index), shown.indices.contains(other),
              let a = items.firstIndex(of: shown[index]), let b = items.firstIndex(of: shown[other]) else { return }
        change { items.swapAt(a, b) }
    }

    /// Added after the ones already there.
    private func add(_ item: Item) {
        change {
            items = shown + [item] + items.filter { hidden.contains($0) && $0 != item }
            hidden.remove(item)
        }
    }
}

private struct NotchHomePreview: View {
    @ObservedObject private var state = AppState.shared
    @ObservedObject private var layout = NotchLayout.shared
    @ObservedObject private var camera = NotchCameraManager.shared
    @ObservedObject private var lyrics = NotchLyricsManager.shared

    var body: some View {
        let (width, height) = islandSize(mode: .expanded, view: .overview, nw: state.notchWidth, nh: state.notchHeight)
        let insets = IslandPlacement.edgeInsets(openWidth: width)
        let rails = IslandPlacement.hasRails(.overview)
        VStack(spacing: 0) {
            if !rails { IslandHeader(state: state, width: width) }
            NotchHomeView(state: state).padding(.horizontal, 18)
        }
        .padding(.top, 2)
        .modifier(NotchRails(state: state, width: width, isOn: rails))
        .foregroundColor(Color(hex: "#F5F6F8"))
        .frame(width: width, height: height - insets.top - insets.bottom, alignment: .top)
        .padding(.vertical, rails ? IslandPlacement.edgeFlare : 0)
        .background {
            if rails {
                EdgeNotchShape(edge: IslandPlacement.spot.edge, flare: IslandPlacement.edgeFlare, corner: IslandConst.expandedCorner).fill(.black)
            } else {
                NookNotchShape(topCornerRadius: IslandConst.openedTopCorner, bottomCornerRadius: IslandConst.expandedCorner).fill(.black)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .padding(.top, rails ? 12 : 0)
        .padding(.bottom, rails ? 12 : 16)
        .frame(maxWidth: .infinity, alignment: !rails ? .center : IslandPlacement.spot.edge == .left ? .leading : .trailing)
        .background(Color(hex: "#1B1C1F"))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

#endif
