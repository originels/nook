import AppKit
import CoreMediaIO
import Foundation
import IOKit.ps
import IOKit.pwr_mgt

// MARK: - Models

struct BatteryHealthInfo: Equatable {
    var percentage: Int = 0
    var isCharging: Bool = false
    var externalConnected: Bool = false
    var cycleCount: Int = 0
    var temperatureC: Double = 0
    var healthPercent: Int = 100
    var hasBattery: Bool = false
}

struct StorageFolderInfo: Identifiable, Equatable {
    var id: String { path }
    let name: String
    let path: String
    let bytes: Int64
}

struct USBDeviceInfo: Identifiable, Equatable {
    var id: String { "\(name)-\(vendor)-\(locationID)" }
    let name: String
    let vendor: String
    let locationID: String
}

struct AppNetworkConnection: Identifiable, Equatable {
    var id: String { "\(pid)-\(processName)-\(remote)" }
    let pid: pid_t
    let processName: String
    let remote: String
    let state: String
}

struct AutoLaunchAppItem: Identifiable, Codable, Equatable {
    var id: String { path }
    let name: String
    let path: String
    var enabled: Bool
}

// MARK: - SystemMonitorManager

@MainActor
final class SystemMonitorManager: ObservableObject {
    static let shared = SystemMonitorManager()

    // Smart Sleep & Closed-Lid
    @Published private(set) var smartSleepActive: Bool = false
    @Published var smartSleepMinutes: Int = 0 // 0 = indefinite
    @Published private(set) var smartSleepRemainingSeconds: Int = 0
    @Published private(set) var closedLidDisabledSleep: Bool = false

    // Auto App Launch
    @Published var autoLaunchApps: [AutoLaunchAppItem] = []

    // Battery & Storage
    @Published private(set) var battery = BatteryHealthInfo()
    @Published private(set) var diskTotalBytes: Int64 = 0
    @Published private(set) var diskFreeBytes: Int64 = 0
    @Published private(set) var storageFolders: [StorageFolderInfo] = []
    @Published private(set) var isScanningStorage: Bool = false

    // USB & Network & Privacy
    @Published private(set) var usbDevices: [USBDeviceInfo] = []
    @Published private(set) var downloadBytesPerSec: Double = 0
    @Published private(set) var uploadBytesPerSec: Double = 0
    @Published private(set) var appConnections: [AppNetworkConnection] = []
    @Published private(set) var isCameraInUse: Bool = false

    // Mole Cleaner (github.com/tw93/Mole)
    @Published private(set) var moleInstalled: Bool = false
    @Published private(set) var moleBusy: Bool = false
    @Published private(set) var moleOutput: String = ""

    private var sleepAssertionID: IOPMAssertionID = 0
    private var smartSleepTimer: Timer?
    private var fastTimer: Timer?
    private var slowTimer: Timer?
    private var lastNetSample: (rx: UInt64, tx: UInt64, time: Date)? = nil

    private let autoLaunchKey = "mark.autoLaunchApps.v1"

    private init() {
        loadAutoLaunchApps()
        refreshAll()
    }

    // MARK: - Lifecycle

    func runAutoLaunchOnStartupIfNeeded() {
        for app in autoLaunchApps where app.enabled {
            let url = URL(fileURLWithPath: app.path)
            if FileManager.default.fileExists(atPath: url.path) {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = false
                NSWorkspace.shared.openApplication(at: url, configuration: config)
            }
        }
    }

    func releaseAssertions() {
        if smartSleepActive, sleepAssertionID != 0 {
            IOPMAssertionRelease(sleepAssertionID)
            sleepAssertionID = 0
            smartSleepActive = false
        }
        smartSleepTimer?.invalidate()
        smartSleepTimer = nil
    }

    /// Only the System page shows these figures: they are read while it is on screen, not before.
    func setWatched(_ watched: Bool) {
        guard watched != (fastTimer != nil) else { return }
        fastTimer?.invalidate()
        slowTimer?.invalidate()
        fastTimer = nil
        slowTimer = nil
        guard watched else { return }
        lastNetSample = nil
        refreshAll()
        startTimers()
    }

    private func startTimers() {
        fastTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.sampleNetworkSpeed()
                self?.refreshCameraInUse()
            }
        }
        slowTimer = Timer.scheduledTimer(withTimeInterval: 12.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshBattery()
                self?.refreshUSBDevices()
                self?.refreshAppConnections()
            }
        }
    }

    func refreshAll() {
        refreshBattery()
        refreshDiskSpace()
        refreshUSBDevices()
        refreshAppConnections()
        refreshCameraInUse()
        refreshClosedLidStatus()
        sampleNetworkSpeed()
        refreshMoleStatus()
    }

    // MARK: - Smart Sleep (IOPMAssertion)

    func toggleSmartSleep(minutes: Int = 0) {
        if smartSleepActive {
            releaseAssertions()
            return
        }
        var assertionID: IOPMAssertionID = 0
        let reason = tr("Nook Smart Sleep — Empêcher la mise en veille") as CFString
        let status = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &assertionID
        )
        guard status == kIOReturnSuccess else { return }
        sleepAssertionID = assertionID
        smartSleepActive = true
        smartSleepMinutes = minutes
        smartSleepRemainingSeconds = minutes * 60

        smartSleepTimer?.invalidate()
        if minutes > 0 {
            smartSleepTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    if self.smartSleepRemainingSeconds > 1 {
                        self.smartSleepRemainingSeconds -= 1
                    } else {
                        self.releaseAssertions()
                    }
                }
            }
        }
    }

    // MARK: - Closed-Lid Keep Awake

    func refreshClosedLidStatus() {
        Task.detached(priority: .utility) {
            let out = Self.runProcessSync("/usr/bin/pmset", ["-g"])
            let disabled = out.contains("SleepDisabled\t\t1") || out.contains("SleepDisabled 1")
            await MainActor.run {
                self.closedLidDisabledSleep = disabled
            }
        }
    }

    func toggleClosedLidKeepAwake() {
        let targetVal = closedLidDisabledSleep ? "0" : "1"
        let cmd = "do shell script \"/usr/bin/pmset -a disablesleep \(targetVal)\" with administrator privileges"
        Task.detached(priority: .userInitiated) {
            let script = NSAppleScript(source: cmd)
            var err: NSDictionary?
            _ = script?.executeAndReturnError(&err)
            await MainActor.run {
                self.refreshClosedLidStatus()
            }
        }
    }

    // MARK: - Auto App Launch

    func addAutoLaunchApp() {
        let panel = NSOpenPanel()
        panel.title = tr("Choisir une application à lancer au démarrage")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url {
            let name = url.deletingPathExtension().lastPathComponent
            if !autoLaunchApps.contains(where: { $0.path == url.path }) {
                autoLaunchApps.append(AutoLaunchAppItem(name: name, path: url.path, enabled: true))
                saveAutoLaunchApps()
            }
        }
    }

    func toggleAutoLaunchApp(_ item: AutoLaunchAppItem) {
        if let idx = autoLaunchApps.firstIndex(where: { $0.id == item.id }) {
            autoLaunchApps[idx].enabled.toggle()
            saveAutoLaunchApps()
        }
    }

    func removeAutoLaunchApp(_ item: AutoLaunchAppItem) {
        autoLaunchApps.removeAll { $0.id == item.id }
        saveAutoLaunchApps()
    }

    private func loadAutoLaunchApps() {
        guard let data = UserDefaults.standard.data(forKey: autoLaunchKey),
              let decoded = try? JSONDecoder().decode([AutoLaunchAppItem].self, from: data) else { return }
        autoLaunchApps = decoded
    }

    private func saveAutoLaunchApps() {
        if let data = try? JSONEncoder().encode(autoLaunchApps) {
            UserDefaults.standard.set(data, forKey: autoLaunchKey)
        }
    }

    // MARK: - Battery Health (IOKit + ioreg)

    func refreshBattery() {
        var info = BatteryHealthInfo()
        if let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
           let first = list.first,
           let desc = IOPSGetPowerSourceDescription(snapshot, first)?.takeUnretainedValue() as? [String: Any] {
            info.hasBattery = true
            info.percentage = desc[kIOPSCurrentCapacityKey as String] as? Int ?? 0
            info.isCharging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
            let source = desc[kIOPSPowerSourceStateKey as String] as? String
            info.externalConnected = (source == kIOPSACPowerValue)
        }

        Task.detached(priority: .utility) {
            let out = Self.runProcessSync("/usr/sbin/ioreg", ["-rn", "AppleSmartBattery"])
            var cycles = 0
            var tempRaw = 0
            var maxCap = 0
            var designCap = 0
            for line in out.components(separatedBy: .newlines) {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("\"CycleCount\" =") {
                    cycles = Int(t.components(separatedBy: "=").last?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
                } else if t.hasPrefix("\"Temperature\" =") {
                    tempRaw = Int(t.components(separatedBy: "=").last?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
                } else if t.hasPrefix("\"AppleRawMaxCapacity\" =") || (maxCap == 0 && t.hasPrefix("\"MaxCapacity\" =")) {
                    maxCap = Int(t.components(separatedBy: "=").last?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
                } else if t.hasPrefix("\"DesignCapacity\" =") {
                    designCap = Int(t.components(separatedBy: "=").last?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
                }
            }
            await MainActor.run {
                var updated = info
                updated.cycleCount = cycles
                if tempRaw > 0 { updated.temperatureC = Double(tempRaw) / 100.0 }
                if designCap > 0 && maxCap > 0 {
                    updated.healthPercent = min(100, Int(round(Double(maxCap) / Double(designCap) * 100.0)))
                }
                self.battery = updated
            }
        }
    }

    // MARK: - Storage Monitor

    func refreshDiskSpace() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        if let vals = try? home.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]) {
            diskTotalBytes = Int64(vals.volumeTotalCapacity ?? 0)
            diskFreeBytes = vals.volumeAvailableCapacityForImportantUsage ?? 0
        }
    }

    func scanStorageFolders() {
        guard !isScanningStorage else { return }
        isScanningStorage = true
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let targets: [(String, String)] = [
            ("Applications", "/Applications"),
            (tr("Téléchargements"), "\(home)/Downloads"),
            ("Bureau", "\(home)/Desktop"),
            ("Documents", "\(home)/Documents"),
            ("Caches", "\(home)/Library/Caches"),
        ]
        Task.detached(priority: .utility) {
            var results: [StorageFolderInfo] = []
            for (name, path) in targets {
                guard FileManager.default.fileExists(atPath: path) else { continue }
                let out = Self.runProcessSync("/usr/bin/du", ["-sk", path])
                if let kbStr = out.split(whereSeparator: { $0 == "\t" || $0 == " " }).first,
                   let kb = Int64(kbStr) {
                    results.append(StorageFolderInfo(name: name, path: path, bytes: kb * 1024))
                }
            }
            results.sort { $0.bytes > $1.bytes }
            await MainActor.run {
                self.storageFolders = results
                self.isScanningStorage = false
            }
        }
    }

    // MARK: - USB Monitor

    func refreshUSBDevices() {
        Task.detached(priority: .utility) {
            let out = Self.runProcessSync("/usr/sbin/system_profiler", ["SPUSBDataType", "-json"])
            guard let data = out.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let roots = json["SPUSBDataType"] as? [[String: Any]] else { return }
            var found: [USBDeviceInfo] = []
            Self.collectUSBItems(from: roots, into: &found)
            await MainActor.run {
                self.usbDevices = found
            }
        }
    }

    nonisolated private static func collectUSBItems(from items: [[String: Any]], into out: inout [USBDeviceInfo]) {
        for item in items {
            if let name = item["_name"] as? String,
               !name.hasPrefix("USB") || (item["manufacturer"] != nil || item["vendor_id"] != nil) {
                let vendor = (item["manufacturer"] as? String) ?? (item["vendor_id"] as? String) ?? tr("Périphérique USB")
                let loc = (item["location_id"] as? String) ?? name
                if !name.contains("Bus") && !name.contains("Host Controller") {
                    out.append(USBDeviceInfo(name: name, vendor: vendor, locationID: loc))
                }
            }
            if let children = item["_items"] as? [[String: Any]] {
                collectUSBItems(from: children, into: &out)
            }
        }
    }

    // MARK: - Network Monitor & Per-App Connections

    private func sampleNetworkSpeed() {
        let (rx, tx) = Self.readNetworkByteTotals()
        let now = Date()
        if let last = lastNetSample {
            let dt = max(0.2, now.timeIntervalSince(last.time))
            let drx = rx >= last.rx ? Double(rx - last.rx) : 0
            let dtx = tx >= last.tx ? Double(tx - last.tx) : 0
            downloadBytesPerSec = drx / dt
            uploadBytesPerSec = dtx / dt
        }
        lastNetSample = (rx, tx, now)
    }

    nonisolated private static func readNetworkByteTotals() -> (rx: UInt64, tx: UInt64) {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return (0, 0) }
        defer { freeifaddrs(ifaddr) }

        var totalRx: UInt64 = 0
        var totalTx: UInt64 = 0
        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let cur = ptr {
            let name = String(cString: cur.pointee.ifa_name)
            if name.hasPrefix("en"),
               cur.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
               let data = cur.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                totalRx &+= UInt64(data.pointee.ifi_ibytes)
                totalTx &+= UInt64(data.pointee.ifi_obytes)
            }
            ptr = cur.pointee.ifa_next
        }
        return (totalRx, totalTx)
    }

    func refreshAppConnections() {
        Task.detached(priority: .utility) {
            let out = Self.runProcessSync("/usr/sbin/lsof", ["-i", "-n", "-P", "-sTCP:ESTABLISHED"])
            var list: [AppNetworkConnection] = []
            var seen = Set<String>()
            for line in out.components(separatedBy: .newlines).dropFirst() {
                let cols = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                guard cols.count >= 9 else { continue }
                let proc = String(cols[0]).replacingOccurrences(of: "\\x20", with: " ")
                let pid = pid_t(cols[1]) ?? 0
                let endpoint = String(cols[8])
                let remote = endpoint.components(separatedBy: "->").last ?? endpoint
                let key = "\(proc)-\(remote)"
                if seen.insert(key).inserted {
                    list.append(AppNetworkConnection(pid: pid, processName: proc, remote: remote, state: "ESTABLISHED"))
                }
                if list.count >= 15 { break }
            }
            await MainActor.run {
                self.appConnections = list
            }
        }
    }

    // MARK: - Camera Indicator (CoreMediaIO)

    func refreshCameraInUse() {
        var propAddr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var dataSize: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &propAddr, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            isCameraInUse = false
            return
        }
        let count = Int(dataSize) / MemoryLayout<CMIODeviceID>.size
        var devices = [CMIODeviceID](repeating: 0, count: count)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &propAddr, 0, nil, dataSize, &used, &devices) == noErr else {
            isCameraInUse = false
            return
        }
        var runningAddr = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        for dev in devices {
            var isRunning: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            var runUsed: UInt32 = 0
            if CMIOObjectGetPropertyData(dev, &runningAddr, 0, nil, runSize, &runUsed, &isRunning) == noErr, isRunning != 0 {
                isCameraInUse = true
                return
            }
        }
        isCameraInUse = false
    }

    // MARK: - Helpers

    // MARK: - Mole (tw93/Mole)

    func refreshMoleStatus() {
        moleInstalled = (ShellTools.findExecutable(["mo"]) != nil)
    }

    func installMole() {
        guard !moleBusy else { return }
        moleBusy = true
        moleOutput = tr("Installation de Mole via Homebrew…")
        Task {
            let out = await Task.detached(priority: .userInitiated) {
                guard let brew = ShellTools.findExecutable(["brew"])?.path else {
                    return tr("❌ Homebrew introuvable.")
                }
                return Self.runProcessSync(brew, ["install", "tw93/tap/mole"])
            }.value
            self.moleBusy = false
            self.refreshMoleStatus()
            self.moleOutput = self.moleInstalled ? tr("✓ Mole installé avec succès.") : out
        }
    }

    func runMole(_ args: [String]) {
        guard !moleBusy else { return }
        guard let mo = ShellTools.findExecutable(["mo"])?.path else {
            moleOutput = tr("Mole n'est pas encore installé.")
            return
        }
        moleBusy = true
        moleOutput = tr("Exécution de `mo %1$@`…", args.joined(separator: " "))
        Task {
            let out = await Task.detached(priority: .userInitiated) {
                Self.runProcessSync(mo, args)
            }.value
            self.moleBusy = false
            self.moleOutput = out.trimmingCharacters(in: .whitespacesAndNewlines)
            self.refreshDiskSpace()
        }
    }

    nonisolated private static func runProcessSync(_ path: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
            p.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }

    static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func formatRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1024 { return "\(Int(bytesPerSec)) B/s" }
        if bytesPerSec < 1024 * 1024 { return String(format: "%.0f KB/s", bytesPerSec / 1024) }
        return String(format: "%.1f MB/s", bytesPerSec / (1024 * 1024))
    }
}
