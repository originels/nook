import Foundation

// The plugin base: what a plugin is, what it can do, what it needs, and where it shows.
// A manifest is plain data (Codable), so the same shape can later come from a signed
// file downloaded from Nook's GitHub (step F) or be built into Nook.

/// A macOS permission a plugin feature needs. Without it, the feature stays off.
enum PluginPermission: String, Codable, CaseIterable, Hashable {
    case screenRecording
    case microphone
    case camera
    case systemAudio
    case bluetooth
    case notifications
    case keychain
    case passwordProvider
    case automationMusic
    case automationSpotify
    case calendars
    case reminders
    case location
    case fullDiskAccess

    var displayName: String {
        switch self {
        case .screenRecording:   return tr("Enregistrement de l’écran")
        case .microphone:        return tr("Micro")
        case .camera:            return tr("Caméra")
        case .systemAudio:       return tr("Son du système")
        case .bluetooth:         return tr("Bluetooth")
        case .notifications:     return tr("Notifications")
        case .keychain:          return tr("Trousseau")
        case .passwordProvider:  return tr("Fournisseur de mots de passe")
        case .automationMusic:   return tr("Contrôle de Musique")
        case .automationSpotify: return tr("Contrôle de Spotify")
        case .calendars:         return tr("Calendriers")
        case .reminders:         return tr("Rappels")
        case .location:          return tr("Position")
        case .fullDiskAccess:    return tr("Accès complet au disque")
        }
    }
}

/// Where a plugin can show itself. The notch editor and the Hub read these.
enum PluginPlace: String, Codable, CaseIterable, Hashable {
    /// A small slot on the closed notch (cover, timer, REC…).
    case closedNotch
    /// A page of the open notch.
    case notchPage
    /// A card on the notch's home page.
    case homeCard
    /// A card in the Hub.
    case hubCard
    /// An item in the menu bar.
    case menuBar
    /// A global keyboard shortcut.
    case shortcut
}

/// One feature of a plugin, that the user can turn off to keep Nook small.
struct PluginFeature: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    /// Approximate size in kilobytes, shown in the plugin's page.
    let sizeKB: Int
    /// Always included: the plugin makes no sense without it.
    let required: Bool
    /// On right after install, if its permission is granted.
    let onByDefault: Bool
    /// The permissions this feature needs (empty: none).
    let permissions: [PluginPermission]

    init(_ id: String, _ name: String, sizeKB: Int, required: Bool = false,
         onByDefault: Bool = true, needs permissions: [PluginPermission] = []) {
        self.id = id
        self.name = name
        self.sizeKB = sizeKB
        self.required = required
        self.onByDefault = required || onByDefault
        self.permissions = permissions
    }
}

/// The tool or project a plugin is built on, shown on its page (e.g. KeePassXC).
struct PluginBasedOn: Codable, Hashable {
    let name: String
    let url: URL?
}

/// Where the plugin's code comes from.
enum PluginSource: String, Codable, Hashable {
    /// Compiled into Nook (the first plugins, until downloads exist).
    case builtIn
    /// Downloaded from Nook's GitHub and checked with Nook's signing key.
    case github
}

struct PluginManifest: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let summary: String
    /// SF Symbol name.
    let icon: String
    let version: String
    let source: PluginSource
    let basedOn: [PluginBasedOn]
    let features: [PluginFeature]
    let places: [PluginPlace]
    /// Shown with a « Bêta » badge.
    let beta: Bool
    /// Checked in the installer before the first launch.
    let suggestedAtInstall: Bool
    /// Bundle ids of Mac apps that make this plugin worth suggesting (« Tu as Spotify »).
    let suggestedWhenInstalled: [String]

    var sizeKB: Int { features.reduce(0) { $0 + $1.sizeKB } }

    /// What the plugin is about, in a few words (« audio », « mixeur »): shown on its line and
    /// used to sort the Explorer.
    var tags: [String] { PluginCatalog.tags(id) }

    /// Every permission any feature of the plugin may ask for, without repeats, in order.
    var allPermissions: [PluginPermission] {
        var seen = Set<PluginPermission>()
        return features.flatMap(\.permissions).filter { seen.insert($0).inserted }
    }

    func feature(_ id: String) -> PluginFeature? { features.first { $0.id == id } }
}
