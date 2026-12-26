import AppKit
import Combine
import Foundation

/// Which plugins are installed, which of their features are on, and whether each
/// feature can run (on + its permissions granted). The Hub, the notch editor and the
/// installer all read this; the plugins check `isActive` before doing any work.
@MainActor
final class PluginRegistry: ObservableObject {
    static let shared = PluginRegistry()

    struct Stored: Codable, Equatable {
        var installed: [String] = []
        /// "plugin.feature" -> on/off, only for choices that differ from the default.
        var features: [String: Bool] = [:]
        /// Settings kept after an uninstall with « Garder mes réglages ».
        var keptFeatures: [String: Bool] = [:]
        /// Plugins of `addedLater` already handed over once (removed later = stays removed).
        var seen: [String] = []

        init(installed: [String] = [], features: [String: Bool] = [:], keptFeatures: [String: Bool] = [:], seen: [String] = []) {
            (self.installed, self.features, self.keptFeatures, self.seen) = (installed, features, keptFeatures, seen)
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            installed = try c.decodeIfPresent([String].self, forKey: .installed) ?? []
            features = try c.decodeIfPresent([String: Bool].self, forKey: .features) ?? [:]
            keptFeatures = try c.decodeIfPresent([String: Bool].self, forKey: .keptFeatures) ?? [:]
            seen = try c.decodeIfPresent([String].self, forKey: .seen) ?? []
        }
    }

    /// Read from the hook server's threads, which can't wait for the main actor.
    nonisolated(unsafe) static var codeInstalled = true

    private static func publishFlags(_ s: Stored) {
        codeInstalled = s.installed.contains("code")
    }

    /// Parts of Nook that became plugins after the first plugin list.
    private static let addedLater = ["notes", "menubar", "touchbar"]

    @Published private(set) var stored: Stored {
        didSet {
            guard stored != oldValue else { return }
            Self.publishFlags(stored)
            save()
            // Pages, tabs and buttons are read through these: redraw them.
            FeatureConfigManager.shared.objectWillChange.send()
            NotchLayout.shared.objectWillChange.send()
        }
    }
    /// Bumped when permissions are read again, so views that show them redraw.
    @Published private(set) var permissionsEpoch = 0

    private static let key = "nook.plugins.v1"
    private var activeObserver: Any?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let value = try? JSONDecoder().decode(Stored.self, from: data) {
            stored = value
            // Plugins added to the catalog after this list was saved (Bloc-notes, Barre des
            // menus, Touch Bar were part of Nook before): they stay, once.
            for id in Self.addedLater where !stored.seen.contains(id) {
                if !stored.installed.contains(id) { stored.installed.append(id) }
                stored.seen.append(id)
            }
        } else {
            stored = Stored(installed: Self.migratedInstall(), seen: Self.addedLater)
            save()
        }
        Self.publishFlags(stored)
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshPermissions() }
        }
        refreshPermissions()
    }

    // MARK: Reading

    var installedManifests: [PluginManifest] {
        PluginCatalog.all.filter { stored.installed.contains($0.id) }
    }

    var availableManifests: [PluginManifest] {
        PluginCatalog.all.filter { !stored.installed.contains($0.id) }
    }

    func isInstalled(_ plugin: String) -> Bool { stored.installed.contains(plugin) }

    /// The user's choice for a feature, ignoring permissions.
    func isOn(_ plugin: String, _ feature: String) -> Bool {
        guard isInstalled(plugin), let m = PluginCatalog.manifest(plugin), let f = m.feature(feature) else { return false }
        if f.required { return true }
        return stored.features[Self.key(plugin, feature)] ?? f.onByDefault
    }

    /// On, and every permission it needs is granted: the feature may run.
    func isActive(_ plugin: String, _ feature: String) -> Bool {
        guard isOn(plugin, feature), let f = PluginCatalog.manifest(plugin)?.feature(feature) else { return false }
        return f.permissions.allSatisfy { PluginPermissions.status($0).allowsFeature }
    }

    /// Permissions of a feature that are still missing (to show « Autoriser… »).
    func missingPermissions(_ plugin: String, _ feature: String) -> [PluginPermission] {
        guard let f = PluginCatalog.manifest(plugin)?.feature(feature) else { return [] }
        return f.permissions.filter { !PluginPermissions.status($0).allowsFeature }
    }

    /// Installed plugins that can show in a place (for the notch editor and the Hub).
    func plugins(showingIn place: PluginPlace) -> [PluginManifest] {
        installedManifests.filter { $0.places.contains(place) }
    }

    /// Size on disk of what is installed and on, in kilobytes.
    func usedSizeKB(_ plugin: String) -> Int {
        guard let m = PluginCatalog.manifest(plugin), isInstalled(plugin) else { return 0 }
        return m.features.filter { isOn(plugin, $0.id) }.reduce(0) { $0 + $1.sizeKB }
    }

    /// Plugins worth suggesting because a matching app is on this Mac. Only the list of
    /// installed apps is read, on this Mac; nothing is sent anywhere.
    func suggestionsFromInstalledApps() -> [PluginManifest] {
        let ws = NSWorkspace.shared
        return availableManifests.filter { m in
            m.suggestedWhenInstalled.contains { ws.urlForApplication(withBundleIdentifier: $0) != nil }
        }
    }

    /// Same, over the whole catalog (the installer shows every plugin, installed or not).
    func suggestionsFromInstalledAppsAll() -> [PluginManifest] {
        let ws = NSWorkspace.shared
        return PluginCatalog.all.filter { m in
            m.suggestedWhenInstalled.contains { ws.urlForApplication(withBundleIdentifier: $0) != nil }
        }
    }

    // MARK: Changing

    /// The installer's choice: exactly these plugins, with their features as they come.
    func replaceInstalled(_ plugins: [String]) {
        let known = plugins.filter { PluginCatalog.manifest($0) != nil }
        let gone = Set(stored.installed).subtracting(known)
        var next = stored
        next.features = next.features.filter { k, _ in !gone.contains { k.hasPrefix($0 + ".") } }
        next.installed = known
        stored = next
    }

    func setFeature(_ plugin: String, _ feature: String, on: Bool) {
        guard let f = PluginCatalog.manifest(plugin)?.feature(feature), !f.required else { return }
        let k = Self.key(plugin, feature)
        if on == f.onByDefault { stored.features.removeValue(forKey: k) } else { stored.features[k] = on }
    }

    func install(_ plugin: String) {
        guard PluginCatalog.manifest(plugin) != nil, !isInstalled(plugin) else { return }
        let prefix = plugin + "."
        for (k, v) in stored.keptFeatures where k.hasPrefix(prefix) {
            stored.features[k] = v
            stored.keptFeatures.removeValue(forKey: k)
        }
        stored.installed.append(plugin)
    }

    /// Removes the plugin and every feature it brings. With `keepSettings`, its choices
    /// come back if it is installed again.
    func uninstall(_ plugin: String, keepSettings: Bool) {
        guard isInstalled(plugin) else { return }
        let prefix = plugin + "."
        for (k, v) in stored.features where k.hasPrefix(prefix) {
            if keepSettings { stored.keptFeatures[k] = v }
            stored.features.removeValue(forKey: k)
        }
        if !keepSettings {
            stored.keptFeatures = stored.keptFeatures.filter { !$0.key.hasPrefix(prefix) }
            #if !APPSTORE
            // Nothing kept: its downloaded files go too.
            PluginStore.shared.removeFiles(plugin)
            #endif
        }
        stored.installed.removeAll { $0 == plugin }
    }

    func refreshPermissions() {
        permissionsEpoch &+= 1
        Task { @MainActor in
            await PluginPermissions.refreshAsync()
            permissionsEpoch &+= 1
        }
    }

    // MARK: Private

    private static func key(_ plugin: String, _ feature: String) -> String { plugin + "." + feature }

    private func save() {
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    /// First run with plugins: keep everything that Nook already does today, so nothing
    /// disappears for someone updating, minus the modules they had turned off.
    private static func migratedInstall() -> [String] {
        let modules = FeatureConfigManager.shared.enabledModules
        var ids = ["screen", "record", "replay", "clip", "ai", "audio", "code", "pass",
                   "music", "cal", "calc", "stocks", "camera", "colors", "net",
                   "notes", "menubar", "touchbar"]
        func drop(_ module: MarkModule, _ plugins: [String]) {
            if !modules.contains(module) { ids.removeAll { plugins.contains($0) } }
        }
        drop(.audio, ["audio"])
        drop(.replayClip, ["record", "replay"])
        drop(.clipboard, ["clip"])
        drop(.keepass, ["pass"])
        drop(.capture, ["screen", "colors"])
        drop(.system, ["net"])
        drop(.notes, ["notes"])
        return ids
    }
}
