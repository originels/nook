import Foundation
import SwiftUI

/// A mode Concentration of macOS, as Réglages Système shows it.
struct FocusMode: Identifiable, Equatable {
    let id: String
    let name: String
    let symbol: String
}

/// Reads the modes Concentration and the one that is on, from macOS's own files.
/// They are behind « Accès complet au disque »: without it, nothing can be read.
enum FocusReader {
    static let folder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/DoNotDisturb/DB")
    private static var assertions: URL { folder.appendingPathComponent("Assertions.json") }
    private static var configurations: URL { folder.appendingPathComponent("ModeConfigurations.json") }

    /// True when Nook can read the files (Accès complet au disque given).
    static var canRead: Bool { FileManager.default.isReadableFile(atPath: configurations.path) && (try? Data(contentsOf: configurations)) != nil }

    struct Snapshot: Equatable {
        var modes: [FocusMode] = []
        var active: String?
        /// A mode is on by its schedule: it may change at a given minute.
        var hasSchedules = false
    }

    static func read(now: Date = .now) -> Snapshot? {
        guard let data = try? Data(contentsOf: configurations),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let configs = (root["data"] as? [[String: Any]])?.first?["modeConfigurations"] as? [String: Any]
        else { return nil }

        var snap = Snapshot()
        var scheduled: String?
        let calendar = Calendar.current
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)

        for (key, value) in configs {
            guard let config = value as? [String: Any], let mode = config["mode"] as? [String: Any] else { continue }
            let id = mode["modeIdentifier"] as? String ?? key
            let name = mode["name"] as? String ?? id
            let symbol = mode["symbolImageName"] as? String ?? "moon.fill"
            snap.modes.append(FocusMode(id: id, name: name, symbol: symbol))

            // A schedule (« De 9 h à 18 h »): enabledSetting 2 means on.
            let triggers = (config["triggers"] as? [String: Any])?["triggers"] as? [[String: Any]] ?? []
            for t in triggers where (t["enabledSetting"] as? Int) == 2 {
                guard let sh = t["timePeriodStartTimeHour"] as? Int, let sm = t["timePeriodStartTimeMinute"] as? Int,
                      let eh = t["timePeriodEndTimeHour"] as? Int, let em = t["timePeriodEndTimeMinute"] as? Int else { continue }
                snap.hasSchedules = true
                let start = sh * 60 + sm, end = eh * 60 + em
                let inside = start < end ? (minute >= start && minute < end) : start > end ? (minute >= start || minute < end) : false
                if inside { scheduled = id }
            }
        }
        snap.modes.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        // A mode turned on by hand (Centre de contrôle, raccourci, une autre app) comes first.
        if let data = try? Data(contentsOf: assertions),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let records = (root["data"] as? [[String: Any]])?.first?["storeAssertionRecords"] as? [[String: Any]],
           let last = records.last,
           let id = (last["assertionDetails"] as? [String: Any])?["assertionDetailsModeIdentifier"] as? String {
            snap.active = id
        } else {
            snap.active = scheduled
        }
        return snap
    }
}

/// What the closed notch shows on the right while a profile is on.
enum ProfileClosedNotch: String, Codable, CaseIterable, Identifiable {
    case usual, weather, stocks, nothing
    var id: String { rawValue }
    var title: String {
        switch self {
        case .usual:   return tr("Comme d’habitude")
        case .weather: return tr("Météo")
        case .stocks:  return tr("Bourse")
        case .nothing: return tr("Rien")
        }
    }
}

/// What Nook changes while a mode Concentration is on. Nothing of the usual settings is
/// written over: when the mode ends, Nook is as it was.
struct NookProfile: Codable, Equatable {
    var on = true
    /// Notch pages hidden while the mode is on (IslandView raw values).
    var hiddenPages: [String] = []
    var mutesSounds = false
    var markSleeps = false
    var closedNotch: ProfileClosedNotch = .usual
    var silencesAgents = false

    var changesSomething: Bool {
        !hiddenPages.isEmpty || mutesSounds || markSleeps || closedNotch != .usual || silencesAgents
    }
}

@MainActor
final class ProfileStore: ObservableObject {
    static let shared = ProfileStore()

    private struct Saved: Codable {
        var profiles: [String: NookProfile] = [:]
    }

    @Published private(set) var modes: [FocusMode] = []
    /// The mode Concentration on now, as macOS says.
    @Published private(set) var focus: String?
    @Published private(set) var canRead = false
    /// « Essayer » in the Hub: a profile shown without its mode, until it is stopped.
    @Published var trying: String? { didSet { applied() } }
    @Published private var saved = Saved() {
        didSet {
            if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: Self.key) }
            applied()
        }
    }

    private static let key = "nook.profiles.v1"
    private var watcher: DispatchSourceFileSystemObject?
    private var minuteTimer: Timer?
    private var wake: NSObjectProtocol?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key), let s = try? JSONDecoder().decode(Saved.self, from: data) {
            saved = s
        }
    }

    var isActive: Bool { PluginRegistry.shared.isInstalled("profiles") }

    // MARK: The profile on now

    /// The mode whose profile applies: the one tried in the Hub, else the one macOS has on.
    var activeID: String? {
        guard isActive else { return nil }
        if let trying { return trying }
        guard let focus, saved.profiles[focus]?.on == true else { return nil }
        return focus
    }

    var active: NookProfile? { activeID.flatMap { saved.profiles[$0] } }
    var activeMode: FocusMode? { activeID.flatMap(mode) }

    func mode(_ id: String) -> FocusMode? { modes.first { $0.id == id } }

    func hides(_ view: IslandView) -> Bool { active?.hiddenPages.contains(view.rawValue) == true }
    var mutesSounds: Bool { active?.mutesSounds == true }
    var markSleeps: Bool { active?.markSleeps == true }
    var silencesAgents: Bool { active?.silencesAgents == true }
    var closedNotch: ProfileClosedNotch { active?.closedNotch ?? .usual }

    // MARK: Editing

    func profile(_ id: String) -> NookProfile { saved.profiles[id] ?? NookProfile() }

    func update(_ id: String, _ change: (inout NookProfile) -> Void) {
        var p = profile(id)
        change(&p)
        saved.profiles[id] = p
    }

    func togglePage(_ view: IslandView, in id: String) {
        update(id) { p in
            if let i = p.hiddenPages.firstIndex(of: view.rawValue) { p.hiddenPages.remove(at: i) } else { p.hiddenPages.append(view.rawValue) }
        }
    }

    // MARK: Watching macOS

    /// Runs only while the plugin is installed: one watch on the folder of the modes, no polling,
    /// except a check each minute when a mode has a schedule.
    func restart() {
        stop()
        guard isActive else {
            trying = nil
            applied()
            return
        }
        reload()
        watch()
        wake = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in ProfileStore.shared.reload() }
        }
    }

    private func stop() {
        watcher?.cancel()
        watcher = nil
        minuteTimer?.invalidate()
        minuteTimer = nil
        if let wake { NSWorkspace.shared.notificationCenter.removeObserver(wake) }
        wake = nil
    }

    func reload() {
        canRead = FocusReader.canRead
        guard canRead, let snap = FocusReader.read() else {
            if !modes.isEmpty { modes = [] }
            if focus != nil { focus = nil; applied() }
            return
        }
        if modes != snap.modes { modes = snap.modes }
        if focus != snap.active {
            focus = snap.active
            applied()
        }
        scheduleMinute(snap.hasSchedules)
        if watcher == nil { watch() }
    }

    private func watch() {
        guard watcher == nil else { return }
        let fd = open(FocusReader.folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend],
                                                               queue: .main)
        source.setEventHandler {
            // macOS writes several times in a row: one read after it settles.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                ProfileStore.shared.reload()
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    private func scheduleMinute(_ needed: Bool) {
        guard needed else { minuteTimer?.invalidate(); minuteTimer = nil; return }
        guard minuteTimer == nil else { return }
        let timer = Timer(timeInterval: 60, repeats: true) { _ in
            Task { @MainActor in ProfileStore.shared.reload() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        minuteTimer = timer
    }

    /// Everything that reads the profile looks again.
    private func applied() {
        objectWillChange.send()
        NotchLayout.shared.objectWillChange.send()
        AgentAlerts.shared.objectWillChange.send()
    }
}
