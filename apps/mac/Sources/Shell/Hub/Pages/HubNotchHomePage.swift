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
    @AppStorage(NotchGlass.key) private var glass = false

    private var cards: Set<HomeCard> { layout.size == .large ? [layout.leftCard, layout.rightCard] : [layout.middleCard] }

    var body: some View {
        HubPageScaffold(title: tr("Organiser l’encoche"), subtitle: tr("Choisis ce qui s’affiche et dans quel ordre.")) {
            Button(tr("Remettre par défaut")) { withAnimation { layout.reset() } }
                .buttonStyle(HubButtonStyle())
        } content: {
            NotchHomePreview()

            HubLabel("Position")
            HubCard {
                HubRow(title: tr("Verrouiller la position"),
                       detail: position.locked ? tr("Déverrouille-la pour faire glisser l’encoche fermée le long des quatre bords de l’écran.")
                                               : tr("Attrape l’encoche et glisse-la vers un bord. Elle s’ouvre au clic, pas au survol, tant qu’elle est déverrouillée.")) {
                    Toggle("", isOn: $position.locked).toggleStyle(.switch).labelsHidden()
                }
                if state.islandPlacement != .notch {
                    HubDivider()
                    HubRow(title: tr("L’encoche est ailleurs sur l’écran")) {
                        Button(tr("Remettre à l’encoche du Mac")) { position.reset() }.buttonStyle(HubButtonStyle())
                    }
                }
            }

            HubLabel(tr("Taille"))
            HubCard {
                HubRow(title: tr("Encoche ouverte"), detail: tr("Normale et petite : moins larges sur toutes les pages, avec un seul bloc à l’accueil et moins de boutons.")) {
                    Picker("", selection: $layout.size.animation()) {
                        ForEach(NotchSize.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
                }
                HubDivider()
                HubRow(title: tr("Boutons"), detail: tr("En haut et en bas de l’encoche.")) {
                    Picker("", selection: $layout.smallIcons.animation()) {
                        Text(tr("Normaux")).tag(false)
                        Text(tr("Petits")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 180)
                }
                HubDivider()
                HubRow(title: tr("Encoche en verre"),
                       detail: NotchGlass.isAvailable ? tr("Ouverte, l’encoche passe du noir au verre transparent, du côté du milieu de l’écran.") : tr("Demande macOS 26 ou plus récent.")) {
                    Toggle("", isOn: $glass.animation()).toggleStyle(.switch).labelsHidden().disabled(!NotchGlass.isAvailable)
                }
            }

            HubLabel(layout.size != .large ? tr("Le bloc du milieu") : tr("Les cartes"))
            HubCard {
                if layout.size != .large {
                    HubRow(title: tr("Au milieu"), detail: tr("Le miroir prend sa place quand tu l’ouvres.")) {
                        cardPicker($layout.middleCard.animation())
                    }
                } else {
                    HubRow(title: tr("À gauche")) { cardPicker(placing(left: true)) }
                    HubDivider()
                    HubRow(title: tr("À droite"), detail: tr("Le miroir et les paroles s’ouvrent à côté de la musique.")) { cardPicker(placing(left: false)) }
                }
            }

            if cards.contains(.clock) { clockCard }
            if cards.contains(.activity) { activityCard }

            HStack(alignment: .top, spacing: 12) {
                list(tr("En haut à gauche"), fits: .max, $layout.tabs, $layout.hiddenTabs, \.displayTitle, \.systemIcon)
                list(tr("En haut à droite"), fits: layout.size.top(notch: state.notchWidth), $layout.topButtons, $layout.hiddenTopButtons, \.title, \.symbol)
            }
            HStack(alignment: .top, spacing: 12) {
                list(tr("En bas à gauche"), fits: layout.size.bottomLeft, $layout.leftButtons, $layout.hiddenLeftButtons, \.title, \.symbol)
                list(tr("En bas à droite"), fits: layout.size.bottomRight, $layout.buttons, $layout.hiddenButtons, \.title, \.symbol)
            }

            if !layout.hiddenTabs.contains(.liveCode) {
                HubCard {
                    HubRow(title: tr("Cacher « Code en direct » quand rien ne se passe"),
                           detail: tr("La page s’en va après 30 minutes sans activité et revient dès qu’une IA ou une commande travaille.")) {
                        Toggle("", isOn: $layout.hidesRestingCode).toggleStyle(.switch).labelsHidden()
                    }
                }
            }

            HubFloatingButtons()

            HubLabel(tr("Son, luminosité et messages"))
            HubCard {
                HubRow(title: tr("Les sortir du bord de l’écran"), detail: tr("Comme une deuxième encoche. Sinon, ils s’affichent sous l’encoche.")) {
                    Toggle("", isOn: $side.isOn).toggleStyle(.switch).labelsHidden()
                }
                if side.isOn {
                    HubDivider()
                    HubRow(title: tr("Côté")) {
                        Picker("", selection: $side.onRight) {
                            Text(tr("Gauche")).tag(false)
                            Text(tr("Droite")).tag(true)
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                    }
                    HubDivider()
                    HubRow(title: tr("Hauteur")) {
                        HStack(spacing: 8) {
                            Picker("", selection: $side.height) { ForEach(SideNotch.Height.allCases) { Text($0.title).tag($0) } }
                                .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                            Button(tr("Essayer")) { side.example() }.buttonStyle(HubButtonStyle())
                        }
                    }
                    HubDivider()
                    HubRow(title: tr("Barre du son et de la luminosité")) {
                        Picker("", selection: $side.upright) {
                            Text(tr("Debout")).tag(true)
                            Text(tr("Couchée")).tag(false)
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                    }
                }
            }

            HubLabel(tr("Ranger les fenêtres"))
            HubCard {
                HubRow(title: tr("Approche une fenêtre de l’encoche pour la ranger"), detail: tr("L’encoche s’agrandit : lâche la fenêtre sur la place que tu veux.")) {
                    Toggle("", isOn: $snap.isOn).toggleStyle(.switch).labelsHidden()
                }
                if snap.isOn, !canMoveWindows {
                    HubDivider()
                    HubRow(title: tr("Autorisation nécessaire"), detail: tr("Pour déplacer les fenêtres des autres apps, macOS demande l’accès Accessibilité.")) {
                        Button(tr("Autoriser")) {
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

            HubLabel(tr("Mac verrouillé"))
            HubCard {
                HubRow(title: tr("Afficher l’encoche fermée sur l’écran verrouillé"),
                       detail: tr("À gauche Mark ou la musique, à droite un cadenas et Touch ID. Elle ne peut pas s’ouvrir tant que le Mac est verrouillé.")) {
                    Toggle("", isOn: $layout.showWhenLocked).toggleStyle(.switch).labelsHidden()
                }
            }
        }
    }

    private var clockCard: some View {
        HubCard {
            HubRow(title: tr("Lancer aussi le minuteur dans l’app Horloge"),
                   detail: tr("Apple ne laisse pas les autres apps lire ni régler Horloge. Dans l’app Raccourcis, crée un raccourci nommé « %1$@ » avec l’action « Démarrer un minuteur », qui reçoit le nombre de minutes : Nook le lancera en même temps que le sien.", NotchClock.shortcutName)) {
                HStack(spacing: 8) {
                    Button(tr("Raccourcis")) { NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Shortcuts.app"), configuration: .init()) }
                        .buttonStyle(HubButtonStyle())
                    Toggle("", isOn: Binding(get: { clock.usesShortcut }, set: { clock.usesShortcut = $0 })).toggleStyle(.switch).labelsHidden()
                }
            }
        }
    }

    private var activityCard: some View {
        HubCard {
            HubRow(title: tr("Activité du jour"), detail: activity.file.map { tr("Lue dans « %1$@ »", $0.lastPathComponent) }
                   ?? tr("Ton Mac n’a pas les données Santé : c’est ton iPhone qui les envoie par iCloud Drive.")) {
                HStack(spacing: 8) {
                    if activity.file != nil { Button(tr("Retirer")) { activity.forget() }.buttonStyle(HubButtonStyle()) }
                    Button(tr("Choisir le fichier")) { activity.choose() }.buttonStyle(HubButtonStyle(primary: activity.file == nil))
                }
            }
            if activity.file == nil {
                HubDivider()
                Text(tr("activity.iphone-steps"))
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
                    Text(tr("pas la place")).font(.system(size: 10.5)).lineLimit(1)
                }
                Spacer(minLength: 8)
                HubIconButton(symbol: "chevron.up", help: tr("Monter")) { swap(index, index - 1) }
                    .disabled(index == 0).opacity(index == 0 ? 0.3 : 1)
                HubIconButton(symbol: "chevron.down", help: tr("Descendre")) { swap(index, index + 1) }
                    .disabled(index == shown.count - 1).opacity(index == shown.count - 1 ? 0.3 : 1)
                HubIconButton(symbol: "xmark", help: tr("Retirer")) { change { _ = hidden.insert(item) } }
            }
            .foregroundColor(index < fits ? HubTheme.text : HubTheme.muted)
            .frame(height: 24)
            HubDivider()
        }
        if others.isEmpty {
            Text(tr("Tout est déjà affiché")).font(.system(size: 11.5)).foregroundColor(HubTheme.muted).frame(height: 24)
        } else {
            Menu {
                ForEach(others, id: \.self) { item in
                    Button { add(item) } label: { Label(item[keyPath: title], systemImage: item[keyPath: symbol]) }
                }
            } label: {
                Label(tr("Ajouter"), systemImage: "plus").font(.system(size: 12, weight: .medium))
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
    @AppStorage(NotchGlass.key) private var wantsGlass = false

    var body: some View {
        let isGlass = wantsGlass && NotchGlass.isAvailable
        let (width, height) = islandSize(mode: .expanded, view: .overview, nw: state.notchWidth, nh: state.notchHeight)
        let insets = IslandPlacement.edgeInsets(openWidth: width)
        let rails = IslandPlacement.hasRails(.overview)
        let black = NotchGlass.black(isGlass, view: .overview, edge: rails ? IslandPlacement.spot.edge : .top)
        VStack(spacing: 0) {
            if !rails { IslandHeader(state: state, width: width) }
            NotchHomeView(state: state).padding(.horizontal, 18).environment(\.isOnGlass, isGlass)
        }
        .padding(.top, 2)
        .modifier(NotchRails(state: state, width: width, isOn: rails))
        .foregroundColor(Color(hex: "#F5F6F8"))
        .frame(width: width, height: height - insets.top - insets.bottom, alignment: .top)
        .padding(.vertical, rails ? IslandPlacement.edgeFlare : 0)
        .background {
            if rails {
                EdgeNotchShape(edge: IslandPlacement.spot.edge, flare: IslandPlacement.edgeFlare, corner: IslandConst.expandedCorner).fill(black)
            } else {
                NookNotchShape(topCornerRadius: IslandConst.openedTopCorner, bottomCornerRadius: IslandConst.expandedCorner).fill(black)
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
