import Foundation

// MARK: - What Nook and its menu bar helper tell each other
// One JSON object a line, over the helper's standard input and output. This file is compiled in both.

struct MenuBarSettings: Codable, Equatable, Sendable {
    /// "automatic", "inline" or "frostBar".
    var mode = "automatic"
    var autoRehide = true
    var delay = 15.0
    /// Also hide them again as soon as you are done with them.
    var smartRehide = true
    /// Put an icon back in its place when its app starts again.
    var keepSections = true
}

struct MenuBarIcon: Codable, Equatable, Identifiable, Sendable {
    var id: UInt32
    var name: String
    var bundle: String?
    /// "visible", "hidden" or "alwaysHidden".
    var section: String
    /// False for the ones macOS keeps in place (the clock, Control Centre).
    var isMovable: Bool
    var isMoving: Bool
    /// A picture of the icon (PNG), only with the Screen Recording permission.
    var image: Data?
    /// The picture is a shape to fill with the text's colour.
    var isTemplate = false
}

struct MenuBarReport: Codable, Equatable, Sendable {
    /// "permission", "loading", "failed" or "ready".
    var phase = "loading"
    var accessibility = false
    var screenRecording = false
    var needsRelaunch = false
    var icons: [MenuBarIcon] = []
    var settings = MenuBarSettings()
    var error: String?
}

enum MenuBarCommand: Codable, Sendable {
    /// The page of the Hub is on screen or not, and its window is the one in use or not.
    case edit(Bool, isKey: Bool)
    case move(UInt32, section: String, index: Int)
    case settings(MenuBarSettings)
    case allowAccessibility, allowScreenRecording
}

enum MenuBarEvent: Codable, Sendable {
    case report(MenuBarReport)
    case openHub, turnOff, relaunch
}
