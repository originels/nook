import Foundation

// MARK: - NotchLayout
// What the open notch shows and in which order, chosen in the Hub ("Organiser l'encoche").

enum HomeCard: String, CaseIterable, Identifiable {
    case music, calendar, usage, calculator, clock, activity, stocks, weather, none

    var id: String { rawValue }
    var title: String {
        switch self {
        case .music:    return tr("Musique")
        case .calendar: return tr("Agenda")
        case .usage:    return tr("Usage IA")
        case .calculator: return tr("Calculette")
        case .clock:    return tr("Horloge")
        case .activity: return tr("Activité du jour")
        case .stocks:   return tr("Bourse")
        case .weather:  return tr("Météo")
        case .none:     return tr("Rien")
        }
    }
}

/// A button of the open notch: under the cards or at the top right, as you like.
enum HomeButton: String, CaseIterable, Identifiable {
    case microphone, capture, colorPicker, clip, record, closedLid
    case mirror, settings, pin, close
    /// The notch can be moved or not (NotchPosition).
    case positionLock
    /// A slider: only at the bottom, there is no room for it at the top.
    case volume

    var id: String { rawValue }
    var title: String {
        switch self {
        case .microphone:  return tr("Micro")
        case .capture:     return tr("Capture d’écran")
        case .colorPicker: return tr("Pipette")
        case .clip:        return "Clip"
        case .record:      return tr("Enregistrer l’écran")
        case .closedLid:   return tr("Capot fermé")
        case .mirror:      return tr("Miroir caméra")
        case .settings:    return tr("Ouvrir le Hub")
        case .pin:         return tr("Épingler")
        case .close:       return tr("Fermer l’encoche")
        case .positionLock: return tr("Verrou de position")
        case .volume:      return "Volume"
        }
    }
    var symbol: String {
        switch self {
        case .microphone:  return "mic.fill"
        case .capture:     return "camera.viewfinder"
        case .colorPicker: return "eyedropper.halffull"
        case .clip:        return "film"
        case .record:      return "record.circle"
        case .closedLid:   return "laptopcomputer"
        case .mirror:      return "web.camera"
        case .settings:    return "gear"
        case .pin:         return "pin"
        case .close:       return IslandPlacement.closeSymbol
        case .positionLock: return "lock"
        case .volume:      return "speaker.wave.2.fill"
        }
    }

    static let bottom: [HomeButton] = [.microphone, .capture, .colorPicker, .clip, .record, .closedLid]
    static let top: [HomeButton] = [.mirror, .settings, .pin, .close, .positionLock]
}

/// How wide the open notch is. Under the large one, Home has a single card and there are fewer buttons.
enum NotchSize: String, CaseIterable, Identifiable {
    case large, normal, small

    var id: String { rawValue }
    var title: String {
        switch self {
        case .large:  return tr("Grande")
        case .normal: return tr("Normale")
        case .small:  return tr("Petite")
        }
    }
    var width: CGFloat {
        switch self {
        case .large:  return IslandConst.expandedWidth
        case .normal: return IslandConst.expandedWidth * 3 / 4
        case .small:  return IslandConst.expandedWidth / 2
        }
    }
    /// How many buttons there is room for at each place.
    func top(notch: CGFloat) -> Int {
        // Away from the Mac's notch, the whole width is free.
        self == .large ? .max : self == .normal ? 5 : notch < 40 ? 4 : 2
    }
    var bottomLeft: Int { self == .large ? .max : self == .normal ? 3 : 2 }
    var bottomRight: Int { self == .large ? .max : self == .normal ? 5 : 3 }

    /// The size a given width is for.
    init(width: CGFloat) {
        self = Self.allCases.last { width <= $0.width } ?? .large
    }
}

@MainActor
final class NotchLayout: ObservableObject {
    static let shared = NotchLayout()

    @Published var leftCard: HomeCard = .music { didSet { save() } }
    @Published var rightCard: HomeCard = .calendar { didSet { save() } }
    /// The buttons at the bottom right. Each list holds every button: the ones not wanted are hidden.
    @Published var buttons = HomeButton.bottom + HomeButton.top + [.volume] { didSet { save() } }
    @Published var hiddenButtons = Set(HomeButton.top + [.volume]) { didSet { save() } }
    /// The same at the bottom left, where the volume is.
    @Published var leftButtons = [.volume] + HomeButton.bottom + HomeButton.top { didSet { save() } }
    @Published var hiddenLeftButtons = Set(HomeButton.bottom + HomeButton.top) { didSet { save() } }
    /// The buttons at the top right.
    @Published var topButtons = HomeButton.top + HomeButton.bottom { didSet { save() } }
    @Published var hiddenTopButtons = Set(HomeButton.bottom) { didSet { save() } }
    /// The pages after Home, which always comes first.
    @Published var tabs = NotchLayout.allTabs { didSet { save() } }
    @Published var hiddenTabs = NotchLayout.extraTabs { didSet { save() } }
    @Published var size = NotchSize.large { didSet { save() } }
    /// The only card of Home under the large size.
    @Published var middleCard: HomeCard = .music { didSet { save() } }
    @Published var smallIcons = false { didSet { save() } }
    /// Empty places kept in a row of buttons, by place (NotchPlace): their room stays free.
    @Published var emptySlots: [String: Int] = [:] { didSet { save() } }
    @Published var showWhenLocked = true { didSet { save() } }

    /// The code page leaves the notch when nothing happened for a while (LiveCodeFeed).
    @Published var hidesRestingCode = UserDefaults.standard.object(forKey: "nook.code.hidesResting") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(hidesRestingCode, forKey: "nook.code.hidesResting")
            LiveCodeFeed.shared.checkRest()
        }
    }
    @Published var codeIsResting = false

    var visibleTabs: [IslandView] {
        [.overview] + tabs.filter {
            !hiddenTabs.contains($0) && !($0 == .liveCode && codeIsResting) && !ProfileStore.shared.hides($0)
                && ($0.pluginID.map(PluginRegistry.shared.isInstalled) ?? true)
        }
    }
    var visibleTopButtons: [HomeButton] { topButtons.filter { !hiddenTopButtons.contains($0) && Self.hasPlugin($0) } }
    var visibleButtons: [HomeButton] { buttons.filter { !hiddenButtons.contains($0) && Self.hasPlugin($0) } }
    var visibleLeftButtons: [HomeButton] { leftButtons.filter { !hiddenLeftButtons.contains($0) && Self.hasPlugin($0) } }
    /// A button whose plugin is removed leaves the notch (and comes back with it).
    private static func hasPlugin(_ button: HomeButton) -> Bool {
        button.pluginID.map(PluginRegistry.shared.isInstalled) ?? true
    }

    // MARK: Sizes

    /// Between the notch's edge and its first button.
    static let headerEdge: CGFloat = 22
    private var fullButton: CGFloat { smallIcons ? 21 : 26 }

    /// The place of one button at the top (gap included): smaller when there are many of them.
    func headerSlot(count: Int, width: CGFloat, notch: CGFloat) -> CGFloat {
        min(fullButton + 5, ((width - notch) / 2 - Self.headerEdge) / CGFloat(max(1, count)))
    }

    /// The same in a column, on a side edge.
    func railSlot(count: Int, height: CGFloat) -> CGFloat {
        min(fullButton + 5, height / CGFloat(max(1, count)))
    }

    /// The place of one button under the cards, each volume slider taking its own.
    func bottomSlot(_ shown: [HomeButton], width: CGFloat, empty: Int = 0) -> CGFloat {
        let sliders = shown.filter { $0 == .volume }.count
        return min(fullButton + 7, (width - 70 - CGFloat(sliders) * 175) / CGFloat(max(1, shown.count + empty - sliders)))
    }

    /// The pages that have narrow versions. The others (questions, mail…) keep the full width.
    static let narrowViews: Set<IslandView> = [.overview, .menuGrid, .audioMixer, .keepass, .clipboard, .liveCode, .approval, .notes, .quickTranslate, .stocks, .shelf, .weather]

    /// A card is in one place at a time: choosing the other side's card swaps them.
    func place(_ card: HomeCard, left: Bool) {
        let other = left ? rightCard : leftCard
        if card != .none, card == other {
            if left { rightCard = leftCard } else { leftCard = rightCard }
        }
        if left { leftCard = card } else { rightCard = card }
    }

    func reset() {
        (leftCard, rightCard) = (.music, .calendar)
        (buttons, hiddenButtons) = (HomeButton.bottom + HomeButton.top + [.volume], Set(HomeButton.top + [.volume]))
        (leftButtons, hiddenLeftButtons) = ([.volume] + HomeButton.bottom + HomeButton.top, Set(HomeButton.bottom + HomeButton.top))
        (topButtons, hiddenTopButtons) = (HomeButton.top + HomeButton.bottom, Set(HomeButton.bottom))
        (tabs, hiddenTabs) = (Self.allTabs, Self.extraTabs)
        (size, middleCard, smallIcons) = (.large, .music, false)
        emptySlots = [:]
        hidesRestingCode = true
    }

    // MARK: Saved choices

    private static let extraTabs: Set<IslandView> = [.notes, .quickTranslate, .stocks, .shelf, .weather]
    private static let allTabs = IslandView.notchMainTabs.filter { $0 != .overview } + [.notes, .quickTranslate, .stocks, .shelf, .weather]
    private static let key = "nook.notchLayout.v1"
    private var isLoading = true

    /// Names rather than types, so that one removed or added later never loses the other choices.
    private struct Saved: Codable {
        var left, right: String
        var buttons, hiddenButtons, tabs, hiddenTabs: [String]
        var topButtons, hiddenTopButtons, leftButtons, hiddenLeftButtons: [String]?
        /// Before the bottom left could be arranged: the volume there or not.
        var volume: Bool?
        var locked: Bool
        /// Before there were three sizes: half as wide or not.
        var small: Bool?
        var smallIcons: Bool?
        var smallCard, size: String?
        /// What the names of the sizes stand for: "small" was a narrower one, "normal" today's small.
        var sizes: Int?
        var emptySlots: [String: Int]?
    }

    private init() {
        defer { isLoading = false }
        guard let data = UserDefaults.standard.data(forKey: Self.key),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        leftCard = HomeCard(rawValue: saved.left) ?? .music
        rightCard = HomeCard(rawValue: saved.right) ?? .calendar
        (buttons, hiddenButtons) = Self.merge(saved.buttons.compactMap(HomeButton.init), saved.hiddenButtons.compactMap(HomeButton.init),
                                              all: buttons, hidden: hiddenButtons)
        (topButtons, hiddenTopButtons) = Self.merge((saved.topButtons ?? []).compactMap(HomeButton.init),
                                                    (saved.hiddenTopButtons ?? []).compactMap(HomeButton.init),
                                                    all: topButtons, hidden: hiddenTopButtons)
        (leftButtons, hiddenLeftButtons) = Self.merge((saved.leftButtons ?? []).compactMap(HomeButton.init),
                                                      (saved.hiddenLeftButtons ?? []).compactMap(HomeButton.init),
                                                      all: leftButtons, hidden: hiddenLeftButtons)
        if saved.volume == false { hiddenLeftButtons.insert(.volume) }
        (tabs, hiddenTabs) = Self.merge(saved.tabs.compactMap(IslandView.init), saved.hiddenTabs.compactMap(IslandView.init),
                                        all: tabs, hidden: hiddenTabs)
        showWhenLocked = saved.locked
        middleCard = saved.smallCard.flatMap(HomeCard.init) ?? .music
        let known = saved.size.flatMap(NotchSize.init) ?? (saved.small == true ? .small : .large)
        size = saved.sizes == nil && known == .normal ? .small : known
        smallIcons = saved.smallIcons ?? false
        emptySlots = saved.emptySlots ?? [:]
    }

    /// The saved order without what no longer exists, then what is new, hidden or not as by default.
    private static func merge<T: Hashable>(_ saved: [T], _ savedHidden: [T], all: [T], hidden: Set<T>) -> ([T], Set<T>) {
        let known = saved.filter(all.contains), new = all.filter { !saved.contains($0) }
        return (known + new, Set(savedHidden).intersection(known).union(hidden.intersection(new)))
    }

    private func save() {
        guard !isLoading else { return }
        let saved = Saved(left: leftCard.rawValue, right: rightCard.rawValue,
                          buttons: buttons.map(\.rawValue), hiddenButtons: hiddenButtons.map(\.rawValue),
                          tabs: tabs.map(\.rawValue), hiddenTabs: hiddenTabs.map(\.rawValue),
                          topButtons: topButtons.map(\.rawValue), hiddenTopButtons: hiddenTopButtons.map(\.rawValue),
                          leftButtons: leftButtons.map(\.rawValue), hiddenLeftButtons: hiddenLeftButtons.map(\.rawValue),
                          volume: nil, locked: showWhenLocked, small: nil, smallIcons: smallIcons,
                          smallCard: middleCard.rawValue, size: size.rawValue, sizes: 2,
                          emptySlots: emptySlots.isEmpty ? nil : emptySlots)
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.key)
        NotificationCenter.default.post(name: .islandResize, object: nil)
    }
}

extension NotchLayout {
    /// The size now: the screen sharing question needs the full width.
    var currentSize: NotchSize {
        IslandPlacement.current.isCorner || ScreenShareManager.shared.showPrivacyPrompt ? .large : size
    }

    /// The buttons under the cards and the gap above them: the cards take it when there are none.
    static let stripHeight: CGFloat = 31

    /// The buttons really shown at the bottom: chosen, with room for them, their feature on.
    func bottom(left: Bool) -> [HomeButton] {
        let features = FeatureConfigManager.shared, size = currentSize
        let list = (left ? visibleLeftButtons : visibleButtons).filter { item in
            switch item {
            case .volume, .microphone:   return features.isEnabled(.audio)
            case .capture, .colorPicker: return features.isEnabled(.capture)
            case .clip, .record:         return features.isEnabled(.replayClip)
            default:                     return true
            }
        }
        return Array(list.prefix(left ? size.bottomLeft : size.bottomRight))
    }

    /// The empty places really kept at the bottom: as many as there is room for after the buttons.
    func bottomSlots(left: Bool) -> Int {
        let room = (left ? currentSize.bottomLeft : currentSize.bottomRight) - bottom(left: left).count
        return max(0, min(emptySlots[left ? "bottomLeft" : "bottomRight"] ?? 0, room))
    }
}
