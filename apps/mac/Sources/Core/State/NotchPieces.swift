import SwiftUI

// MARK: - The pieces of the open notch and their places
// Used by the notch itself (empty places keep their room) and by the Hub, where the preview
// of the notch is arranged by hand.

/// Something the open notch can show: a page at the top left, a button, a card of Home.
enum NotchPiece: Hashable, Identifiable {
    case page(IslandView), button(HomeButton), card(HomeCard)

    var id: String {
        switch self {
        case .page(let view):     return "page:" + view.rawValue
        case .button(let button): return "button:" + button.rawValue
        case .card(let card):     return "card:" + card.rawValue
        }
    }

    init?(id: String) {
        let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "page":   guard let view = IslandView(rawValue: parts[1]) else { return nil }; self = .page(view)
        case "button": guard let button = HomeButton(rawValue: parts[1]) else { return nil }; self = .button(button)
        case "card":   guard let card = HomeCard(rawValue: parts[1]) else { return nil }; self = .card(card)
        default:       return nil
        }
    }

    var title: String {
        switch self {
        case .page(let view):     return view.displayTitle
        case .button(let button): return button.title
        case .card(let card):     return card.title
        }
    }

    var symbol: String {
        switch self {
        case .page(let view):     return view.systemIcon
        case .button(let button): return button.symbol
        case .card(let card):     return card.symbol
        }
    }

    /// What it does, in one line.
    var detail: String {
        switch self {
        case .page(let view):
            switch view {
            case .audioMixer:     return tr("Le son de chaque app, les sorties et le micro.")
            case .keepass:        return tr("Tes mots de passe KeePassXC, ouverts avec Touch ID.")
            case .clipboard:      return tr("Tout ce que tu as copié, à recoller d’un clic.")
            case .liveCode:       return tr("Ce que ton IA fait en direct : code, commandes et demandes.")
            case .notes:          return tr("Un bloc-notes toujours à portée de main.")
            case .quickTranslate: return tr("Traduis un texte sans ouvrir d’app.")
            case .stocks:         return tr("Le cours des actions, indices et cryptos que tu suis.")
            case .shelf:          return tr("Les fichiers posés sur l’encoche, à glisser ailleurs.")
            case .weather:        return tr("Le temps heure par heure et les prochains jours.")
            default:              return view.displayTitle
            }
        case .button(let button):
            switch button {
            case .microphone:   return tr("Coupe ou rallume ton micro d’un clic.")
            case .capture:      return tr("Prends une capture d’une partie de l’écran.")
            case .colorPicker:  return tr("Prends une couleur n’importe où sur l’écran.")
            case .clip:         return tr("Garde en vidéo les dernières secondes de ton écran.")
            case .record:       return tr("Lance ou arrête l’enregistrement de l’écran.")
            case .closedLid:    return tr("Laisse le Mac allumé quand tu fermes le capot.")
            case .mirror:       return tr("Ouvre le miroir de la caméra dans l’encoche.")
            case .settings:     return tr("Ouvre les réglages de Nook.")
            case .pin:          return tr("Garde l’encoche ouverte quand la souris part.")
            case .close:        return tr("Ferme l’encoche.")
            case .positionLock: return tr("Bloque ou libère la place de l’encoche sur l’écran.")
            case .volume:       return tr("Le son du Mac avec un curseur. Il ne va qu’en bas.")
            }
        case .card(let card):
            switch card {
            case .music:      return tr("Ce qui joue, avec la pochette et les commandes.")
            case .calendar:   return tr("Tes prochains rendez-vous.")
            case .usage:      return tr("Ce qu’il te reste chez Claude, Codex et les autres IA.")
            case .calculator: return tr("Une calculette toujours sous la main.")
            case .clock:      return tr("L’heure et un minuteur.")
            case .activity:   return tr("Tes pas et ton activité du jour, envoyés par l’iPhone.")
            case .stocks:     return tr("Tes actions préférées et leur variation.")
            case .weather:    return tr("La température et la pluie dans l’heure.")
            case .none:       return ""
            }
        }
    }
}

extension HomeCard {
    var symbol: String {
        switch self {
        case .music:      return "music.note"
        case .calendar:   return "calendar"
        case .usage:      return "gauge.with.dots.needle.50percent"
        case .calculator: return "plus.forwardslash.minus"
        case .clock:      return "timer"
        case .activity:   return "figure.walk"
        case .stocks:     return "chart.line.uptrend.xyaxis"
        case .weather:    return "cloud.sun.fill"
        case .none:       return "nosign"
        }
    }
}

/// A place of the open notch where pieces go.
enum NotchPlace: String, CaseIterable, Identifiable {
    case pages, topRight, leftCard, middleCard, rightCard, bottomLeft, bottomRight

    var id: Self { self }

    var title: String {
        switch self {
        case .pages:       return tr("En haut à gauche")
        case .topRight:    return tr("En haut à droite")
        case .leftCard:    return tr("Carte de gauche")
        case .middleCard:  return tr("Carte du milieu")
        case .rightCard:   return tr("Carte de droite")
        case .bottomLeft:  return tr("En bas à gauche")
        case .bottomRight: return tr("En bas à droite")
        }
    }

    var isCard: Bool { self == .leftCard || self == .middleCard || self == .rightCard }
    /// A row of buttons, where empty places can be kept.
    var hasSlots: Bool { self == .topRight || self == .bottomLeft || self == .bottomRight }
    /// The buttons of this place sit against its right edge.
    var isTrailing: Bool { self == .topRight || self == .bottomRight }

    /// The places of the notch at a size.
    static func current(_ size: NotchSize) -> [NotchPlace] {
        size == .large ? [.pages, .topRight, .leftCard, .rightCard, .bottomLeft, .bottomRight]
                       : [.pages, .topRight, .middleCard, .bottomLeft, .bottomRight]
    }

    @MainActor func accepts(_ piece: NotchPiece, _ layout: NotchLayout) -> Bool {
        switch (self, piece) {
        case (.pages, .page(let view)):          return layout.tabs.contains(view)
        case (.topRight, .button(let button)):   return layout.topButtons.contains(button)
        case (.bottomLeft, .button), (.bottomRight, .button): return true
        case (.leftCard, .card), (.middleCard, .card), (.rightCard, .card): return true
        default: return false
        }
    }

    /// What this place shows, in order.
    @MainActor func shown(_ layout: NotchLayout) -> [NotchPiece] {
        switch self {
        case .pages:       return layout.tabs.filter { !layout.hiddenTabs.contains($0) && NotchPiece.page($0).isAvailable }.map(NotchPiece.page)
        case .topRight:    return layout.visibleTopButtons.map(NotchPiece.button)
        case .bottomLeft:  return layout.visibleLeftButtons.map(NotchPiece.button)
        case .bottomRight: return layout.visibleButtons.map(NotchPiece.button)
        case .leftCard:    return layout.shownLeftCard == .none ? [] : [.card(layout.shownLeftCard)]
        case .middleCard:  return layout.shownMiddleCard == .none ? [] : [.card(layout.shownMiddleCard)]
        case .rightCard:   return layout.shownRightCard == .none ? [] : [.card(layout.shownRightCard)]
        }
    }

    /// What could still be added here.
    @MainActor func addable(_ layout: NotchLayout) -> [NotchPiece] {
        allAddable(layout).filter(\.isAvailable)
    }

    @MainActor private func allAddable(_ layout: NotchLayout) -> [NotchPiece] {
        switch self {
        case .pages:       return layout.tabs.filter(layout.hiddenTabs.contains).map(NotchPiece.page)
        case .topRight:    return layout.topButtons.filter(layout.hiddenTopButtons.contains).map(NotchPiece.button)
        case .bottomLeft:  return layout.leftButtons.filter(layout.hiddenLeftButtons.contains).map(NotchPiece.button)
        case .bottomRight: return layout.buttons.filter(layout.hiddenButtons.contains).map(NotchPiece.button)
        case .leftCard, .middleCard, .rightCard:
            let now = shown(layout)
            return HomeCard.allCases.filter { $0 != .none }.map(NotchPiece.card).filter { !now.contains($0) }
        }
    }

    /// How many buttons there is room for here at a size (cards and pages: no limit).
    @MainActor func room(_ layout: NotchLayout, notch: CGFloat) -> Int {
        switch self {
        case .topRight:    return layout.size.top(notch: notch)
        case .bottomLeft:  return layout.size.bottomLeft
        case .bottomRight: return layout.size.bottomRight
        case .leftCard, .middleCard, .rightCard: return 1
        case .pages:       return .max
        }
    }
}

extension NotchLayout {
    /// Puts a piece at a place, before the one shown at `index` (at the end when nil). A piece
    /// already there moves. An empty place there is used up first.
    func put(_ piece: NotchPiece, in place: NotchPlace, at index: Int? = nil, fillingSlot: Bool = true) {
        guard place.accepts(piece, self) else { return }
        let wasShown = place.shown(self).contains(piece)
        switch (place, piece) {
        case (.pages, .page(let view)):
            (tabs, hiddenTabs) = Self.inserting(view, at: index, tabs, hiddenTabs)
        case (.topRight, .button(let button)):
            (topButtons, hiddenTopButtons) = Self.inserting(button, at: index, topButtons, hiddenTopButtons)
        case (.bottomLeft, .button(let button)):
            (leftButtons, hiddenLeftButtons) = Self.inserting(button, at: index, leftButtons, hiddenLeftButtons)
        case (.bottomRight, .button(let button)):
            (buttons, hiddenButtons) = Self.inserting(button, at: index, buttons, hiddenButtons)
        case (.leftCard, .card(let card)):   self.place(card, left: true)
        case (.rightCard, .card(let card)):  self.place(card, left: false)
        case (.middleCard, .card(let card)): middleCard = card
        default: break
        }
        if fillingSlot, !wasShown, place.hasSlots { removeSlot(place) }
    }

    /// Takes a piece away. With `keepingSlot`, its room stays as an empty place.
    func remove(_ piece: NotchPiece, from place: NotchPlace, keepingSlot: Bool = false) {
        switch (place, piece) {
        case (.pages, .page(let view)):             hiddenTabs.insert(view)
        case (.topRight, .button(let button)):      hiddenTopButtons.insert(button)
        case (.bottomLeft, .button(let button)):    hiddenLeftButtons.insert(button)
        case (.bottomRight, .button(let button)):   hiddenButtons.insert(button)
        case (.leftCard, .card):   leftCard = .none
        case (.rightCard, .card):  rightCard = .none
        case (.middleCard, .card): middleCard = .none
        default: return
        }
        if keepingSlot, place.hasSlots { addSlot(place) }
    }

    /// Whether the piece is shown somewhere in the notch.
    func isShown(_ piece: NotchPiece) -> Bool {
        NotchPlace.current(size).contains { $0.shown(self).contains(piece) }
    }

    // MARK: Empty places

    /// The empty places kept at a place, after its buttons.
    func slots(_ place: NotchPlace) -> Int { emptySlots[place.rawValue] ?? 0 }

    func addSlot(_ place: NotchPlace) {
        guard place.hasSlots else { return }
        emptySlots[place.rawValue] = slots(place) + 1
    }

    func removeSlot(_ place: NotchPlace) {
        let left = slots(place) - 1
        emptySlots[place.rawValue] = left > 0 ? left : nil
    }

    /// The shown ones with the item at its new place, then the hidden ones.
    private static func inserting<T: Hashable>(_ item: T, at index: Int?, _ items: [T], _ hidden: Set<T>) -> ([T], Set<T>) {
        var hidden = hidden
        hidden.remove(item)
        var shown = items.filter { !hidden.contains($0) && $0 != item }
        shown.insert(item, at: min(max(index ?? shown.count, 0), shown.count))
        return (shown + items.filter(hidden.contains), hidden)
    }
}

// MARK: - Editing in the Hub

private struct NotchEditingKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// The notch drawn in the Hub to be arranged: buttons take no action, each shows a cross,
    /// empty places show a "+".
    var notchEditing: Bool {
        get { self[NotchEditingKey.self] }
        set { self[NotchEditingKey.self] = newValue }
    }
}

// MARK: - Plugins

extension IslandView {
    /// The plugin this notch page comes from (nil: part of Nook itself).
    var pluginID: String? {
        switch self {
        case .audioMixer, .audioDevices, .audioEQ: return "audio"
        case .keepass, .passkeyPrompt:             return "pass"
        case .clipboard:                           return "clip"
        case .liveCode:                            return "code"
        case .stocks:                              return "stocks"
        case .replayClip:                          return "replay"
        case .notes:                               return "notes"
        case .shelf:                               return "shelf"
        case .weather:                             return "weather"
        default:                                   return nil
        }
    }
}

extension HomeButton {
    var pluginID: String? {
        switch self {
        case .microphone, .volume: return "audio"
        case .capture:             return "screen"
        case .colorPicker:         return "colors"
        case .clip:                return "replay"
        case .record:              return "record"
        case .mirror:              return "camera"
        default:                   return nil
        }
    }
}

extension HomeCard {
    var pluginID: String? {
        switch self {
        case .music:      return "music"
        case .calendar:   return "cal"
        case .usage:      return "ai"
        case .calculator: return "calc"
        case .stocks:     return "stocks"
        case .weather:    return "weather"
        default:          return nil
        }
    }
}

extension NotchPiece {
    var pluginID: String? {
        switch self {
        case .page(let view):     return view.pluginID
        case .button(let button): return button.pluginID
        case .card(let card):     return card.pluginID
        }
    }

    /// Part of Nook, or its plugin is installed: it can be shown.
    @MainActor var isAvailable: Bool {
        guard let id = pluginID else { return true }
        return PluginRegistry.shared.isInstalled(id)
    }

    /// The plugin to add to get this piece, when it isn't installed.
    @MainActor var missingPlugin: PluginManifest? {
        guard let id = pluginID, !PluginRegistry.shared.isInstalled(id) else { return nil }
        return PluginCatalog.manifest(id)
    }
}

extension NotchPlace {
    /// Pieces this place could hold if their plugin were added: the editor offers them
    /// with « Ajouter le plugin … ».
    @MainActor func withPlugin(_ layout: NotchLayout) -> [NotchPiece] {
        let all: [NotchPiece]
        switch self {
        case .pages:       all = layout.tabs.map(NotchPiece.page)
        case .topRight:    all = layout.topButtons.map(NotchPiece.button)
        case .bottomLeft:  all = layout.leftButtons.map(NotchPiece.button)
        case .bottomRight: all = layout.buttons.map(NotchPiece.button)
        case .leftCard, .middleCard, .rightCard:
            all = HomeCard.allCases.filter { $0 != .none }.map(NotchPiece.card)
        }
        return all.filter { !$0.isAvailable }
    }
}

extension NotchLayout {
    /// The cards as drawn: one whose plugin is removed leaves its place empty (the choice is
    /// kept, so it comes back with the plugin).
    var shownLeftCard: HomeCard { leftCard.pluginID.map(PluginRegistry.shared.isInstalled) == false ? .none : leftCard }
    var shownRightCard: HomeCard { rightCard.pluginID.map(PluginRegistry.shared.isInstalled) == false ? .none : rightCard }
    var shownMiddleCard: HomeCard { middleCard.pluginID.map(PluginRegistry.shared.isInstalled) == false ? .none : middleCard }

    /// Adds the plugin, then puts the piece at the place.
    func putWithPlugin(_ piece: NotchPiece, in place: NotchPlace) {
        if let id = piece.pluginID { PluginRegistry.shared.install(id) }
        put(piece, in: place)
    }
}
