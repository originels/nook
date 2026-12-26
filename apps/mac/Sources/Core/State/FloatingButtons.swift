import AppKit
import SwiftUI

// MARK: - Floating buttons
// Small round buttons under the open notch, not touching it. What each one does, and where they
// are, is chosen in the Hub ("Organiser l'encoche").

/// What one button does. Names rather than types, so that one removed later never loses the others.
struct FloatingButton: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case button, page, app, link, shortcut }

    var id = UUID()
    var kind: Kind
    /// The button or the page, the app's path, the link's address, the Shortcut's name.
    var value: String

    var title: String {
        switch kind {
        case .button:   return HomeButton(rawValue: value)?.title ?? value
        case .page:     return IslandView(rawValue: value)?.displayTitle ?? value
        case .app:      return FileManager.default.displayName(atPath: value).replacingOccurrences(of: ".app", with: "")
        case .link:     return URL(string: value)?.host ?? value
        case .shortcut: return value
        }
    }
    var symbol: String {
        switch kind {
        case .button:   return HomeButton(rawValue: value)?.symbol ?? "questionmark"
        case .page:     return IslandView(rawValue: value)?.systemIcon ?? "questionmark"
        case .app:      return "app"
        case .link:     return "link"
        case .shortcut: return "square.stack.3d.up.fill"
        }
    }
}

@MainActor
final class FloatingButtons: ObservableObject {
    static let shared = FloatingButtons()

    enum Place: String, Codable, CaseIterable, Identifiable {
        case left, center, right
        var id: String { rawValue }
        /// On a side edge they are one above the other: left is then the top.
        var title: String {
            IslandPlacement.isOnSide ? (self == .left ? tr("En haut") : self == .center ? tr("Au milieu") : tr("En bas"))
                : self == .left ? tr("À gauche") : self == .center ? tr("Au centre") : tr("À droite")
        }
    }

    @Published var isOn = false { didSet { save() } }
    /// One button on each side of the closed notch, floating beside it.
    @Published var besideOn = false { didSet { save() } }
    @Published var leftButton: FloatingButton? = .init(kind: .button, value: HomeButton.capture.rawValue) { didSet { save() } }
    @Published var rightButton: FloatingButton? = .init(kind: .button, value: HomeButton.settings.rawValue) { didSet { save() } }
    @Published var place = Place.center { didSet { save() } }
    @Published var buttons: [FloatingButton] = [.init(kind: .button, value: HomeButton.capture.rawValue),
                                                .init(kind: .page, value: IslandView.notes.rawValue),
                                                .init(kind: .button, value: HomeButton.settings.rawValue)] { didSet { save() } }

    nonisolated static let size: CGFloat = 32
    nonisolated static let gap: CGFloat = 8
    /// From the notch's side, when they are not in the centre.
    nonisolated static let edge: CGFloat = 20

    /// Room between the closed notch and the button on each side of it.
    nonisolated static let besideGap: CGFloat = 6
    /// Smaller than the notch, so they keep some room from the top of the screen.
    nonisolated static func besideSize(notch: CGFloat) -> CGFloat { (notch * 0.72).rounded() }

    /// Only at the top of the screen, where the notch is, and while it is closed.
    var besideShown: Bool {
        besideOn && AppState.shared.mode != .expanded && AppState.shared.islandPlacement == .notch
    }

    /// Where the two buttons are beside the closed notch (`island`: y up, as in the panel).
    func besideAreas(island: CGRect) -> [CGRect] {
        guard besideShown else { return [] }
        let s = Self.besideSize(notch: island.height), y = island.midY - s / 2
        var rects: [CGRect] = []
        if leftButton != nil { rects.append(CGRect(x: island.minX - Self.besideGap - s, y: y, width: s, height: s).insetBy(dx: -3, dy: -3)) }
        if rightButton != nil { rects.append(CGRect(x: island.maxX + Self.besideGap, y: y, width: s, height: s).insetBy(dx: -3, dy: -3)) }
        return rects
    }

    /// How many fit under the smallest notch.
    static let limit = 5

    var isShown: Bool {
        isOn && !buttons.isEmpty && AppState.shared.mode == .expanded && !IslandPlacement.current.isCorner
    }

    /// The buttons and the gap above them, for the mouse (`island`: y up, as in the panel).
    func area(island: CGRect) -> CGRect? {
        guard isShown else { return nil }
        let count = CGFloat(buttons.count), width = count * Self.size + (count - 1) * Self.gap
        if IslandPlacement.isOnSide {
            let top = Self.columnTop(place, length: width, from: island.minY, to: island.maxY, isUp: true)
            return CGRect(x: IslandPlacement.spot.edge == .left ? island.maxX : island.minX - Self.gap - Self.size, y: top - width,
                          width: Self.size + Self.gap, height: width).insetBy(dx: -4, dy: -4)
        }
        let x: CGFloat = switch place {
        case .left:   island.minX + Self.edge
        case .center: island.midX - width / 2
        case .right:  island.maxX - Self.edge - width
        }
        let y = IslandPlacement.buttonsAbove(island) ? island.maxY : island.minY - Self.gap - Self.size
        return CGRect(x: x, y: y, width: width, height: Self.size + Self.gap).insetBy(dx: -4, dy: -4)
    }

    /// The top of their column beside an open notch that goes `from`… `to` along the edge.
    nonisolated static func columnTop(_ place: Place, length: CGFloat, from: CGFloat, to: CGFloat, isUp: Bool) -> CGFloat {
        let fits = length + 2 * edge <= to - from, sign: CGFloat = isUp ? -1 : 1
        let (top, bottom) = isUp ? (to, from) : (from, to)
        return switch fits ? place : .center {
        case .left:   top + sign * edge
        case .center: (top + bottom) / 2 - sign * length / 2
        case .right:  bottom - sign * (edge + length)
        }
    }

    func press(_ button: FloatingButton, state: AppState) {
        state.lastActivity = .now
        switch button.kind {
        case .button:
            break // Drawn by NotchButton, which does it.
        case .page:
            guard let page = IslandView(rawValue: button.value) else { return }
            if state.mode != .expanded {
                // From beside the closed notch: it opens on that page.
                NotificationCenter.default.post(name: .hookExpand, object: page)
                return
            }
            withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) { state.view = page }
        case .app:
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: button.value), configuration: .init())
            close()
        case .link:
            if let url = URL(string: button.value) { NSWorkspace.shared.open(url) }
            close()
        case .shortcut:
            MacShortcuts.run(button.value)
            close()
        }
    }

    private func close() { NotificationCenter.default.post(name: .islandCollapse, object: nil) }

    // MARK: Saved choices

    private struct Saved: Codable {
        var isOn: Bool; var place: Place; var buttons: [FloatingButton]
        // Added later: missing in older saves.
        var besideOn: Bool?; var leftButton: FloatingButton?; var rightButton: FloatingButton?; var besideSet: Bool?
    }
    private static let key = "nook.floatingButtons.v1"
    private var isLoading = true

    private init() {
        defer { isLoading = false }
        guard let data = UserDefaults.standard.data(forKey: Self.key),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        (isOn, place, buttons) = (saved.isOn, saved.place, saved.buttons)
        besideOn = saved.besideOn ?? false
        if saved.besideSet == true { (leftButton, rightButton) = (saved.leftButton, saved.rightButton) }
    }

    private func save() {
        guard !isLoading else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(Saved(isOn: isOn, place: place, buttons: buttons, besideOn: besideOn,
                                                                  leftButton: leftButton, rightButton: rightButton, besideSet: true)), forKey: Self.key)
    }
}

/// The shortcuts made in the Mac's Shortcuts app.
enum MacShortcuts {
    private static let tool = URL(fileURLWithPath: "/usr/bin/shortcuts")

    static func run(_ name: String, input: String? = nil) {
        let process = Process()
        process.executableURL = tool
        var file: URL?
        process.arguments = ["run", name]
        if let input {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("nook-\(UUID().uuidString).txt")
            guard (try? input.write(to: url, atomically: true, encoding: .utf8)) != nil else { return }
            file = url
            process.arguments! += ["--input-path", url.path]
        }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in if let file { try? FileManager.default.removeItem(at: file) } }
        try? process.run()
    }

    static func names() async -> [String] {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), output = Pipe()
                process.executableURL = tool
                process.arguments = ["list"]
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return done.resume(returning: []) }
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                done.resume(returning: String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init))
            }
        }
    }
}
