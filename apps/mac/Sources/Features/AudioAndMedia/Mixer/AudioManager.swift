import AppKit
import AudioToolbox
import CoreAudio
import CoreBluetooth
import Foundation
import IOBluetooth

@MainActor
final class AudioManager: ObservableObject {
    static let shared = AudioManager()

    // MARK: - Published State

    @Published private(set) var activeApps: [AudioAppInfo] = []
    @Published private(set) var outputDevices: [AudioDeviceInfo] = []
    @Published private(set) var inputDevices: [AudioDeviceInfo] = []
    @Published private(set) var bluetoothDevices: [PairedBluetoothAudio] = []
    /// Apps that went quiet a moment ago: their row stays a little, so a pause does not make it jump away.
    @Published private(set) var recentlyHeard: Set<pid_t> = []
    @Published private(set) var isFineTuneRunning: Bool = false
    @Published private(set) var isMicInUse: Bool = false
    @Published private(set) var lastError: String? = nil

    @Published var store: AudioPersistedStore = AudioPersistedStore()
    @Published var hudPayload: AudioHUDPayload? = nil

    // MARK: - Private

    private var taps: [pid_t: ProcessTapController] = [:]
    /// Listen to the apps without a setting, only while a mixer is on screen.
    private var meters: [pid_t: ProcessTapController] = [:]
    private var meterRetry: [pid_t: Date] = [:]
    private var quietSince: [pid_t: Date] = [:]
    private var watchedProcesses: Set<AudioObjectID> = []
    private var processBlock: AudioObjectPropertyListenerBlock?
    private var refreshAgain = false
    private var lastProcessRefresh: Date = .distantPast
    private var meterViewers: Set<String> = []
    /// Volumes still to be written: only the last one of each device matters.
    private var volumeWrites: [String: (deviceID: AudioDeviceID, scope: AudioObjectPropertyScope, volume: Float)] = [:]
    private var isWritingVolumes = false
    private static let hardwareQueue = DispatchQueue(label: "nook.audio.hardware", qos: .userInteractive)
    private var activatingPIDs: Set<pid_t> = []
    private var isRefreshingProcesses: Bool = false
    private var processPollTimer: Timer?
    private var vuTimer: Timer?
    private var volumeEcho: DispatchWorkItem?
    private var hudDismissWork: DispatchWorkItem?
    private var saveWorkItem: DispatchWorkItem?
    private var deviceRefreshWork: DispatchWorkItem?
    private var isRefreshingBluetooth: Bool = false
    private var tapRetryCooldownUntil: [pid_t: Date] = [:]
    private var suppressingOutputHUDUntil: Date = .distantPast
    private static let btQueue = DispatchQueue(label: "mark.audio.bluetooth", qos: .utility)

    private var defaultOutListenerID: AudioDeviceID = AudioObjectID(kAudioObjectUnknown)
    private var defaultOutVolumeBlock: AudioObjectPropertyListenerBlock?
    private var defaultInListenerID: AudioDeviceID = AudioObjectID(kAudioObjectUnknown)
    private var defaultInRunningBlock: AudioObjectPropertyListenerBlock?
    private var hardwareListenerBlock: AudioObjectPropertyListenerBlock?

    private var storeURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nook", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("audio_settings.json")
    }

    var defaultOutputDevice: AudioDeviceInfo? {
        outputDevices.first(where: \.isDefaultOutput) ?? outputDevices.first
    }

    var defaultInputDevice: AudioDeviceInfo? {
        inputDevices.first(where: \.isDefaultInput) ?? inputDevices.first
    }

    // MARK: - Init & Lifecycle

    private init() {
        loadStore()
        refreshDevices()
        refreshProcesses()
        installCoreAudioListeners()
        installProcessListeners()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            if CBManager.authorization == .allowedAlways {
                self?.refreshBluetoothDevices()
            }
        }

        processPollTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                // macOS tells when a sound starts or stops; this only catches what it would miss.
                guard let self, !self.meterViewers.isEmpty || Date().timeIntervalSince(self.lastProcessRefresh) > 5 else { return }
                self.refreshProcesses()
            }
        }
        if let processPollTimer {
            RunLoop.main.add(processPollTimer, forMode: .common)
        }
    }

    /// The Audio plugin was removed: every app's sound goes back to normal. The list of
    /// apps playing (and the levels) keeps running for Musique and the rest of Nook.
    func releaseTapsForPlugin() {
        for tap in taps.values { tap.invalidate() }
        taps.removeAll()
    }

    func teardownAllTaps() {
        processPollTimer?.invalidate()
        processPollTimer = nil
        vuTimer?.invalidate()
        vuTimer = nil
        for tap in Array(taps.values) + Array(meters.values) { tap.invalidate() }
        taps.removeAll()
        meters.removeAll()
    }

    /// The levels are read only while a mixer is on screen.
    func setVUMeteringActive(_ active: Bool, for viewer: String) {
        if active { meterViewers.insert(viewer) } else { meterViewers.remove(viewer) }
        syncMeters()
        if meterViewers.isEmpty {
            vuTimer?.invalidate()
            vuTimer = nil
            AudioLevels.shared.show([:])
        } else if vuTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sampleAudioLevels() }
            }
            vuTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func sampleAudioLevels() {
        let running = Set(activeApps.lazy.filter(\.isRunningAudio).map(\.pid))
        AudioLevels.shared.show(meters.merging(taps) { $1 }.reduce(into: [:]) { levels, item in
            // A tap keeps its last figure once its app has stopped.
            let raw = running.contains(item.key) ? item.value.audioLevel : 0
            levels[item.key] = raw.isFinite ? min(1, max(0, raw)) : 0
        })
    }

    private func syncMeters() {
        let wanted = meterViewers.isEmpty || isFineTuneRunning ? [] : activeApps.filter {
            $0.isRunningAudio && !isIgnored($0.persistenceKey) && taps[$0.pid] == nil && !activatingPIDs.contains($0.pid)
        }
        let pids = Set(wanted.map(\.pid))
        for (pid, meter) in meters where !pids.contains(pid) {
            meter.invalidate()
            meters[pid] = nil
        }
        guard let output = defaultOutputDevice?.uid else { return }
        for app in wanted {
            if let meter = meters[app.pid] {
                // Another output, or the app opened its sound again.
                if meter.targetDeviceUID == output, meter.app.objectIDs == app.objectIDs { continue }
                meter.invalidate()
                meters[app.pid] = nil
            }
            guard meterRetry[app.pid].map({ $0 < .now }) ?? true else { continue }
            let meter = ProcessTapController(app: app, targetDeviceUID: output, settings: .init(), globalEQ: .flat, listenOnly: true)
            meters[app.pid] = meter
            Task {
                do { try await meter.activateAsync() } catch {
                    meter.invalidate()
                    if meters[app.pid] === meter { meters[app.pid] = nil }
                    meterRetry[app.pid] = Date().addingTimeInterval(45)
                }
            }
        }
    }

    /// How loud the main output is: the loudest app that plays there.
    func outputLevel(_ levels: [pid_t: Float]) -> Double {
        let main = defaultOutputDevice?.uid
        return activeApps.reduce(0) { loudest, app in
            let cfg = settings(for: app)
            guard let level = levels[app.pid], !cfg.isMuted, cfg.outputDeviceUID == nil || cfg.outputDeviceUID == main else { return loudest }
            let gain = isIgnored(app.persistenceKey) ? 1 : cfg.volume * cfg.boost.rawValue
            return max(loudest, AudioLevels.share(level * gain))
        }
    }

    var ignoredPlaying: [AudioAppInfo] {
        activeApps.filter { $0.isRunningAudio && isIgnored($0.persistenceKey) }
    }

    /// What a mixer lists: the apps that play first, then those that are pinned or have a setting.
    func mixerApps(silent: Bool, ignored: Bool) -> [AudioAppInfo] {
        func isHeard(_ app: AudioAppInfo) -> Bool { app.isRunningAudio || recentlyHeard.contains(app.pid) }
        let shown = activeApps.filter { app in
            let key = app.persistenceKey
            if isIgnored(key) && !ignored { return false }
            if silent || isHeard(app) || isPinned(key) { return true }
            let cfg = settings(for: app)
            return cfg.isMuted || cfg.outputDeviceUID != nil || cfg.volume != 1.0 || cfg.boost != .x1
        }
        return shown.sorted {
            if isHeard($0) != isHeard($1) { return isHeard($0) }
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.pid < $1.pid : order == .orderedAscending
        }
    }

    // MARK: - External FineTune conflict check

    func checkExternalFineTune() {
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.finetuneapp.FineTune").isEmpty
        if isFineTuneRunning != running { isFineTuneRunning = running }
    }

    func quitExternalFineTune() {
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier == "com.finetuneapp.FineTune"
        }
        for app in running {
            app.terminate()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            self.checkExternalFineTune()
            self.refreshProcesses()
        }
    }

    // MARK: - Devices & Switching

    func refreshDevices() {
        let allIDs = CoreAudioHelper.readDeviceIDs()
        let defOut = CoreAudioHelper.readDefaultDevice(isOutput: true)
        let defIn = CoreAudioHelper.readDefaultDevice(isOutput: false)

        var outs: [AudioDeviceInfo] = []
        var ins: [AudioDeviceInfo] = []

        for id in allIDs {
            guard let uid = CoreAudioHelper.readStringProperty(objectID: id, selector: kAudioDevicePropertyDeviceUID),
                  let name = CoreAudioHelper.readStringProperty(objectID: id, selector: kAudioObjectPropertyName) else {
                continue
            }
            // Skip our own / FineTune internal private tap aggregates
            if name.hasPrefix("MarkAgg-") || name.hasPrefix("FineTune-") {
                continue
            }

            let outStreams = CoreAudioHelper.streamCount(deviceID: id, scope: kAudioObjectPropertyScopeOutput)
            let inStreams = CoreAudioHelper.streamCount(deviceID: id, scope: kAudioObjectPropertyScopeInput)
            let transport = CoreAudioHelper.readTransportKind(deviceID: id)

            if outStreams > 0 {
                let vol = readSmartVolume(deviceID: id, scope: kAudioObjectPropertyScopeOutput)
                let muted = CoreAudioHelper.readDeviceMuted(deviceID: id, scope: kAudioObjectPropertyScopeOutput)
                outs.append(AudioDeviceInfo(
                    deviceID: id,
                    uid: uid,
                    name: name,
                    isOutput: true,
                    isInput: false,
                    transport: transport,
                    isDefaultOutput: id == defOut,
                    isDefaultInput: false,
                    volume: vol,
                    isMuted: muted
                ))
            }

            if inStreams > 0 {
                let vol = readSmartVolume(deviceID: id, scope: kAudioObjectPropertyScopeInput)
                let muted = CoreAudioHelper.readDeviceMuted(deviceID: id, scope: kAudioObjectPropertyScopeInput)
                ins.append(AudioDeviceInfo(
                    deviceID: id,
                    uid: uid,
                    name: name,
                    isOutput: false,
                    isInput: true,
                    transport: transport,
                    isDefaultOutput: false,
                    isDefaultInput: id == defIn,
                    volume: vol,
                    isMuted: muted
                ))
            }
        }

        let sortedOuts = outs.sorted { a, b in
            if a.isDefaultOutput != b.isDefaultOutput { return a.isDefaultOutput }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
        if outputDevices != sortedOuts {
            outputDevices = sortedOuts
        }
        let sortedIns = ins.sorted { a, b in
            if a.isDefaultInput != b.isDefaultInput { return a.isDefaultInput }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
        if inputDevices != sortedIns {
            inputDevices = sortedIns
        }

        installDefaultDeviceListeners(defOut: defOut, defIn: defIn)
        refreshMicRunningState()
        syncAllTapRouting()
    }

    func setDefaultOutput(_ device: AudioDeviceInfo) {
        suppressingOutputHUDUntil = Date().addingTimeInterval(0.6)
        CoreAudioHelper.setDefaultDevice(device.deviceID, isOutput: true)
        refreshDevices()
        showHUD(icon: device.transport.sfSymbol, title: device.name, subtitle: tr("Sortie active"), level: device.volume, isMuted: device.isMuted, hasLevel: true)
    }

    func setDefaultInput(_ device: AudioDeviceInfo) {
        CoreAudioHelper.setDefaultDevice(device.deviceID, isOutput: false)
        refreshDevices()
        showHUD(icon: "mic.fill", title: device.name, subtitle: tr("Micro actif"), level: device.volume, isMuted: device.isMuted, hasLevel: true)
    }

    func setDeviceVolume(_ device: AudioDeviceInfo, volume: Float) {
        let clamped = max(0, min(1, volume))
        let scope: AudioObjectPropertyScope = device.isOutput ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput
        suppressingOutputHUDUntil = Date().addingTimeInterval(0.4)
        queueVolume(device.deviceID, scope: scope, volume: clamped)
        if clamped > 0.01 && device.isMuted {
            CoreAudioHelper.setDeviceMuted(deviceID: device.deviceID, scope: scope, muted: false)
        }
        updateLocalDeviceState(deviceID: device.deviceID, isOutput: device.isOutput, volume: clamped, isMuted: clamped > 0.01 ? false : device.isMuted)
    }

    /// Writing a volume can take a while (Bluetooth): the slider never waits for it.
    private func queueVolume(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope, volume: Float) {
        volumeWrites["\(deviceID)-\(scope)"] = (deviceID, scope, volume)
        guard !isWritingVolumes else { return }
        isWritingVolumes = true
        Task {
            while !volumeWrites.isEmpty {
                let writes = Array(volumeWrites.values)
                volumeWrites.removeAll()
                await withCheckedContinuation { done in
                    Self.hardwareQueue.async {
                        for write in writes { Self.writeSmartVolume(deviceID: write.deviceID, scope: write.scope, volume: write.volume) }
                        done.resume()
                    }
                }
            }
            isWritingVolumes = false
        }
    }

    func toggleDeviceMute(_ device: AudioDeviceInfo) {
        let scope: AudioObjectPropertyScope = device.isOutput ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput
        let newMuted = !device.isMuted
        suppressingOutputHUDUntil = Date().addingTimeInterval(0.4)
        CoreAudioHelper.setDeviceMuted(deviceID: device.deviceID, scope: scope, muted: newMuted)
        updateLocalDeviceState(deviceID: device.deviceID, isOutput: device.isOutput, volume: device.volume, isMuted: newMuted)

        showHUD(
            icon: device.isOutput ? (newMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") : (newMuted ? "mic.slash.fill" : "mic.fill"),
            title: device.name,
            subtitle: newMuted ? tr("Coupé") : tr("Réactivé"),
            level: device.volume,
            isMuted: newMuted, hasLevel: true
        )
    }

    func toggleDefaultMicMute() {
        guard let mic = defaultInputDevice else { return }
        toggleDeviceMute(mic)
    }

    func toggleDefaultOutputMute() {
        guard let out = defaultOutputDevice else { return }
        toggleDeviceMute(out)
    }

    func adjustDefaultOutputVolume(by delta: Float) {
        guard let out = defaultOutputDevice else { return }
        setDeviceVolume(out, volume: out.volume + delta)
    }

    func adjustDefaultMicVolume(by delta: Float) {
        guard let mic = defaultInputDevice else { return }
        setDeviceVolume(mic, volume: mic.volume + delta)
    }

    private func updateLocalDeviceState(deviceID: AudioDeviceID, isOutput: Bool, volume: Float, isMuted: Bool) {
        if isOutput {
            if let idx = outputDevices.firstIndex(where: { $0.deviceID == deviceID }) {
                outputDevices[idx].volume = volume
                outputDevices[idx].isMuted = isMuted
            }
        } else {
            if let idx = inputDevices.firstIndex(where: { $0.deviceID == deviceID }) {
                inputDevices[idx].volume = volume
                inputDevices[idx].isMuted = isMuted
            }
        }
    }

    // MARK: - Per-App Audio & Taps

    private func appNeedsTap(_ appCfg: SavedAppAudioSettings) -> Bool {
        let appEQActive = appCfg.eq.isEnabled && appCfg.eq.gains.contains { abs($0) > 0.05 }
        let globalEQActive = store.globalEQ.isEnabled && store.globalEQ.gains.contains { abs($0) > 0.05 }
        return abs(appCfg.volume - 1.0) > 0.005
            || appCfg.boost != .x1
            || appCfg.isMuted
            || appCfg.outputDeviceUID != nil
            || appEQActive
            || globalEQActive
    }

    func refreshProcesses() {
        // Something changed during a reading: read once more after it.
        guard !isRefreshingProcesses else { refreshAgain = true; return }
        checkExternalFineTune()
        isRefreshingProcesses = true
        lastProcessRefresh = .now

        quietSince = quietSince.filter { Date().timeIntervalSince($0.value) < Self.quietStay }
        let keep = Set(activeApps.lazy.filter(\.isRunningAudio).map(\.pid)).union(quietSince.keys)
        Task {
            let processes = await Task.detached(priority: .userInitiated) {
                CoreAudioHelper.readAudioProcesses(keeping: keep)
            }.value
            self.isRefreshingProcesses = false
            self.applyRefreshedProcesses(processes)
            if self.refreshAgain {
                self.refreshAgain = false
                self.refreshProcesses()
            }
        }
    }

    private static let quietStay: TimeInterval = 8

    private func noteQuietApps(_ processes: [AudioAppInfo]) {
        let wasRunning = Set(activeApps.lazy.filter(\.isRunningAudio).map(\.pid))
        let pids = Set(processes.map(\.pid))
        quietSince = quietSince.filter { pids.contains($0.key) }
        for app in processes {
            if app.isRunningAudio {
                quietSince[app.pid] = nil
            } else if wasRunning.contains(app.pid), quietSince[app.pid] == nil {
                quietSince[app.pid] = .now
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.quietStay + 0.2) { [weak self] in self?.refreshProcesses() }
            }
        }
        let recent = Set(quietSince.keys)
        if recentlyHeard != recent { recentlyHeard = recent }
    }

    private func applyRefreshedProcesses(_ processes: [AudioAppInfo]) {
        defer { syncMeters() }
        noteQuietApps(processes)
        if activeApps != processes {
            activeApps = processes
        }

        let activePIDs = Set(processes.map(\.pid))
        for (pid, tap) in taps where !activePIDs.contains(pid) {
            tap.invalidate()
            taps.removeValue(forKey: pid)
        }

        // Do not attach taps while external FineTune.app is running
        guard !isFineTuneRunning else {
            if !taps.isEmpty {
                for (_, tap) in taps { tap.invalidate() }
                taps.removeAll()
            }
            return
        }

        let fallbackUID = defaultOutputDevice?.uid

        for app in processes {
            let key = app.persistenceKey
            if store.ignoredKeys.contains(key) {
                if let existing = taps.removeValue(forKey: app.pid) {
                    existing.invalidate()
                }
                continue
            }

            let appCfg = settings(forKey: key)
            let desiredUID = appCfg.outputDeviceUID ?? fallbackUID
            guard let targetUID = desiredUID else { continue }

            // Only attach a CoreAudio process tap when the app actually has custom audio settings,
            // avoiding coreaudiod aggregate-tap hijacking & main-thread deadlocks for idle/untouched apps.
            guard appNeedsTap(appCfg) else {
                if let existing = taps.removeValue(forKey: app.pid) {
                    existing.invalidate()
                }
                continue
            }

            if let existing = taps[app.pid] {
                if existing.targetDeviceUID != targetUID {
                    switchTapAsync(existing, to: targetUID)
                }
            } else {
                if let until = tapRetryCooldownUntil[app.pid], until > Date() {
                    continue
                }
                activateTapAsync(for: app, targetUID: targetUID, settings: appCfg)
            }
        }
    }

    private func activateTapAsync(for app: AudioAppInfo, targetUID: String, settings: SavedAppAudioSettings) {
        let pid = app.pid
        guard !activatingPIDs.contains(pid), taps[pid] == nil else { return }
        activatingPIDs.insert(pid)
        syncMeters()
        let controller = ProcessTapController(
            app: app,
            targetDeviceUID: targetUID,
            settings: settings,
            globalEQ: store.globalEQ
        )
        Task {
            do {
                try await controller.activateAsync()
                self.activatingPIDs.remove(pid)
                let stillNeeded = self.appNeedsTap(self.settings(forKey: app.persistenceKey))
                    && !self.store.ignoredKeys.contains(app.persistenceKey)
                    && !self.isFineTuneRunning
                if stillNeeded && self.taps[pid] == nil {
                    // The slider may have moved on while the tap was starting.
                    let current = self.settings(forKey: app.persistenceKey)
                    controller.volume = current.volume
                    controller.boost = current.boost
                    controller.isMuted = current.isMuted
                    controller.updateEQ(current.eq.isEnabled ? current.eq : self.store.globalEQ)
                    self.taps[pid] = controller
                    self.syncMeters()
                    self.tapRetryCooldownUntil.removeValue(forKey: pid)
                    self.lastError = nil
                } else {
                    controller.invalidate()
                }
            } catch {
                self.activatingPIDs.remove(pid)
                self.tapRetryCooldownUntil[pid] = Date().addingTimeInterval(45)
                self.lastError = error.localizedDescription
            }
        }
    }

    private func switchTapAsync(_ controller: ProcessTapController, to newUID: String) {
        Task {
            try? await controller.switchOutputDeviceAsync(to: newUID)
        }
    }

    private func syncAllTapRouting() {
        guard let fallbackUID = defaultOutputDevice?.uid else { return }
        for (_, tap) in taps {
            let key = tap.app.persistenceKey
            let desiredUID = settings(forKey: key).outputDeviceUID ?? fallbackUID
            if tap.targetDeviceUID != desiredUID {
                switchTapAsync(tap, to: desiredUID)
            }
        }
    }

    // MARK: - App Settings API

    func settings(for app: AudioAppInfo) -> SavedAppAudioSettings {
        settings(forKey: app.persistenceKey)
    }

    func settings(forKey key: String) -> SavedAppAudioSettings {
        store.appSettings[key] ?? SavedAppAudioSettings()
    }

    private func ensureTapIfNeeded(for app: AudioAppInfo) {
        let key = app.persistenceKey
        // The Audio plugin: removed, no app's sound is touched.
        guard PluginRegistry.shared.isInstalled("audio") else { return }
        guard !isFineTuneRunning, !store.ignoredKeys.contains(key), taps[app.pid] == nil else { return }
        guard kill(app.pid, 0) == 0 else { return }
        let appCfg = settings(forKey: key)
        guard let targetUID = appCfg.outputDeviceUID ?? defaultOutputDevice?.uid else { return }
        activateTapAsync(for: app, targetUID: targetUID, settings: appCfg)
    }

    func setAppVolume(_ volume: Float, for app: AudioAppInfo) {
        let clamped = max(0, min(1, volume))
        let key = app.persistenceKey
        var cfg = settings(forKey: key)
        cfg.volume = clamped
        if clamped > 0.01 && cfg.isMuted { cfg.isMuted = false }
        store.appSettings[key] = cfg
        ensureTapIfNeeded(for: app)
        taps[app.pid]?.volume = clamped
        taps[app.pid]?.isMuted = cfg.isMuted
        scheduleSaveStore()
    }

    func setAppBoost(_ boost: BoostLevel, for app: AudioAppInfo) {
        let key = app.persistenceKey
        var cfg = settings(forKey: key)
        cfg.boost = boost
        store.appSettings[key] = cfg
        ensureTapIfNeeded(for: app)
        taps[app.pid]?.boost = boost
        saveStore()
    }

    func toggleAppMute(for app: AudioAppInfo) {
        let key = app.persistenceKey
        var cfg = settings(forKey: key)
        cfg.isMuted.toggle()
        store.appSettings[key] = cfg
        ensureTapIfNeeded(for: app)
        taps[app.pid]?.isMuted = cfg.isMuted
        saveStore()
    }

    func setAppOutputDevice(_ deviceUID: String?, for app: AudioAppInfo) {
        let key = app.persistenceKey
        var cfg = settings(forKey: key)
        cfg.outputDeviceUID = deviceUID
        store.appSettings[key] = cfg
        saveStore()

        let resolvedUID = deviceUID ?? defaultOutputDevice?.uid
        if let resolvedUID, let tap = taps[app.pid] {
            switchTapAsync(tap, to: resolvedUID)
        } else {
            refreshProcesses()
        }
    }

    func isPinned(_ key: String) -> Bool {
        store.pinnedKeys.contains(key)
    }

    func togglePin(key: String) {
        if let idx = store.pinnedKeys.firstIndex(of: key) {
            store.pinnedKeys.remove(at: idx)
        } else {
            store.pinnedKeys.append(key)
        }
        saveStore()
    }

    func isIgnored(_ key: String) -> Bool {
        store.ignoredKeys.contains(key)
    }

    func toggleIgnore(for app: AudioAppInfo) {
        let key = app.persistenceKey
        if let idx = store.ignoredKeys.firstIndex(of: key) {
            store.ignoredKeys.remove(at: idx)
        } else {
            store.ignoredKeys.append(key)
            if let existing = taps.removeValue(forKey: app.pid) {
                existing.invalidate()
            }
        }
        saveStore()
        refreshProcesses()
    }

    // MARK: - Equalizer (10-band)

    func updateGlobalEQ(_ eq: EQSettings) {
        let wasDisabled = !store.globalEQ.isEnabled
        store.globalEQ = eq
        scheduleSaveStore()
        for (_, tap) in taps {
            let appCfg = settings(forKey: tap.app.persistenceKey)
            let effective = appCfg.eq.isEnabled ? appCfg.eq : eq
            tap.updateEQ(effective)
        }
        if eq.isEnabled && wasDisabled {
            refreshProcesses()
        }
    }

    func applyPreset(_ preset: EQPresetItem) {
        var eq = store.globalEQ
        eq.isEnabled = preset.name != "Plat"
        eq.presetName = preset.name
        eq.gains = preset.gains
        updateGlobalEQ(eq)
        saveStore()
    }

    func setEQBand(index: Int, db: Float) {
        guard db.isFinite, index >= 0, index < EQSettings.bandCount else { return }
        var eq = store.globalEQ
        if eq.gains.count != EQSettings.bandCount {
            eq.gains = Array(repeating: 0, count: EQSettings.bandCount)
        }
        eq.gains[index] = max(EQSettings.minGainDB, min(EQSettings.maxGainDB, db))
        eq.presetName = "Personnalisé"
        eq.isEnabled = true
        updateGlobalEQ(eq)
    }

    // MARK: - Smart App Volume Hotkeys + Notch HUD

    private func resolveTargetAudioApp() -> AudioAppInfo? {
        if let audible = activeApps.first(where: { $0.isRunningAudio && !isIgnored($0.persistenceKey) }) {
            return audible
        }
        if let frontPID = AppState.shared.lastExternalApp?.processIdentifier,
           let match = activeApps.first(where: { $0.pid == frontPID && !isIgnored($0.persistenceKey) }) {
            return match
        }
        return activeApps.first(where: { !isIgnored($0.persistenceKey) })
    }

    func adjustActiveAppVolume(delta: Float) {
        if let app = resolveTargetAudioApp() {
            let cfg = settings(for: app)
            let next = max(0, min(1, cfg.volume + delta))
            setAppVolume(next, for: app)
            showHUD(
                icon: next <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                title: app.name,
                subtitle: "App \(Int(round(next * cfg.boost.rawValue * 100)))%",
                level: next,
                isMuted: false, hasLevel: true
            )
        } else if let defOut = defaultOutputDevice {
            let next = max(0, min(1, defOut.volume + delta))
            setDeviceVolume(defOut, volume: next)
            showHUD(
                icon: next <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                title: defOut.name,
                subtitle: tr("Sortie %1$@%", Int(round(next * 100))),
                level: next,
                isMuted: false, hasLevel: true
            )
        }
    }

    func toggleActiveAppMute() {
        if let app = resolveTargetAudioApp() {
            toggleAppMute(for: app)
            let cfg = settings(for: app)
            showHUD(
                icon: cfg.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                title: app.name,
                subtitle: cfg.isMuted ? tr("App coupée") : tr("App réactivée"),
                level: cfg.volume,
                isMuted: cfg.isMuted, hasLevel: true
            )
        } else if let defOut = defaultOutputDevice {
            toggleDeviceMute(defOut)
        }
    }

    func showHUD(icon: String, title: String, subtitle: String, level: Float, isMuted: Bool, hasLevel: Bool = false) {
        guard store.hudEnabled else { return }
        present(AudioHUDPayload(
            iconName: icon,
            title: title,
            subtitle: subtitle,
            level: level,
            isMuted: isMuted,
            hasLevel: hasLevel,
            timestamp: Date()
        ), for: 1.6)
    }

    func present(_ message: AudioHUDPayload, for seconds: Double) {
        hudDismissWork?.cancel()
        hudPayload = message
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.hudPayload = nil
            }
        }
        hudDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    // MARK: - Bluetooth Paired Audio Devices (fetched off main thread to avoid IOBluetooth coordinator stall at launch)

    func refreshBluetoothDevices() {
        guard !isRefreshingBluetooth else { return }
        isRefreshingBluetooth = true

        Self.btQueue.async { [weak self] in
            let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
            let audioOnly = paired.compactMap { dev -> PairedBluetoothAudio? in
                // Major device class 0x04 = Audio/Video
                guard dev.deviceClassMajor == 0x04,
                      let addr = dev.addressString else { return nil }
                let name = dev.name ?? addr
                return PairedBluetoothAudio(
                    address: addr,
                    name: name,
                    isConnected: dev.isConnected()
                )
            }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isRefreshingBluetooth = false
                if self.bluetoothDevices != audioOnly {
                    self.bluetoothDevices = audioOnly
                }
            }
        }
    }

    func toggleBluetoothConnection(address: String) {
        guard let dev = IOBluetoothDevice(addressString: address) else { return }
        if dev.isConnected() {
            dev.closeConnection()
        } else {
            dev.openConnection()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.refreshBluetoothDevices()
            self?.refreshDevices()
        }
    }

    // MARK: - CoreAudio Property Listeners

    private func installCoreAudioListeners() {
        var devAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var defOutAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var defInAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                self.deviceRefreshWork?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    Task { @MainActor in
                        self?.refreshDevices()
                    }
                }
                self.deviceRefreshWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
            }
        }
        hardwareListenerBlock = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devAddr, DispatchQueue.main, block)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defOutAddr, DispatchQueue.main, block)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defInAddr, DispatchQueue.main, block)
    }

    /// macOS says at once when an app opens or closes its sound, and when it starts or stops playing.
    private func installProcessListeners() {
        processBlock = { [weak self] _, _ in
            Task { @MainActor in self?.refreshProcesses() }
        }
        var list = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &list, DispatchQueue.main) { [weak self] _, _ in
            Task { @MainActor in
                self?.watchProcesses()
                self?.refreshProcesses()
            }
        }
        watchProcesses()
    }

    private func watchProcesses() {
        guard let processBlock else { return }
        let now = Set(CoreAudioHelper.readProcessObjectIDs())
        for id in now.subtracting(watchedProcesses) {
            // Not IsRunningOutput: macOS never announces changes of that one.
            var running = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunning,
                                                     mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(id, &running, DispatchQueue.main, processBlock)
        }
        watchedProcesses = now
    }

    private func installDefaultDeviceListeners(defOut: AudioDeviceID, defIn: AudioDeviceID) {
        if defOut != defaultOutListenerID {
            if defaultOutListenerID != AudioObjectID(kAudioObjectUnknown), let blk = defaultOutVolumeBlock {
                var oldVol = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
                var oldMute = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
                AudioObjectRemovePropertyListenerBlock(defaultOutListenerID, &oldVol, DispatchQueue.main, blk)
                AudioObjectRemovePropertyListenerBlock(defaultOutListenerID, &oldMute, DispatchQueue.main, blk)
            }
            defaultOutListenerID = defOut
            if defOut != AudioObjectID(kAudioObjectUnknown) {
                let blk: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                    Task { @MainActor in
                        self?.handleSystemOutputVolumeChanged(deviceID: defOut)
                    }
                }
                defaultOutVolumeBlock = blk
                var volAddr = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
                var muteAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
                AudioObjectAddPropertyListenerBlock(defOut, &volAddr, DispatchQueue.main, blk)
                AudioObjectAddPropertyListenerBlock(defOut, &muteAddr, DispatchQueue.main, blk)
            }
        }

        if defIn != defaultInListenerID {
            if defaultInListenerID != AudioObjectID(kAudioObjectUnknown), let blk = defaultInRunningBlock {
                var oldRun = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
                AudioObjectRemovePropertyListenerBlock(defaultInListenerID, &oldRun, DispatchQueue.main, blk)
            }
            defaultInListenerID = defIn
            if defIn != AudioObjectID(kAudioObjectUnknown) {
                let blk: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                    Task { @MainActor in
                        self?.refreshMicRunningState()
                    }
                }
                defaultInRunningBlock = blk
                var runAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
                AudioObjectAddPropertyListenerBlock(defIn, &runAddr, DispatchQueue.main, blk)
            }
        }
    }

    private func handleSystemOutputVolumeChanged(deviceID: AudioDeviceID) {
        // The echo of a volume that is still being set from Nook would pull the slider back.
        guard !isWritingVolumes, Date() > suppressingOutputHUDUntil else {
            volumeEcho?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.syncOutputVolume(deviceID: deviceID) }
            volumeEcho = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
            return
        }
        let vol = readSmartVolume(deviceID: deviceID, scope: kAudioObjectPropertyScopeOutput)
        let muted = CoreAudioHelper.readDeviceMuted(deviceID: deviceID, scope: kAudioObjectPropertyScopeOutput)
        updateLocalDeviceState(deviceID: deviceID, isOutput: true, volume: vol, isMuted: muted)

        if let dev = outputDevices.first(where: { $0.deviceID == deviceID }) {
            showHUD(
                icon: muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                title: dev.name,
                subtitle: muted ? tr("Muet") : "\(Int(round(vol * 100)))%",
                level: vol,
                isMuted: muted, hasLevel: true
            )
        }
    }

    private func syncOutputVolume(deviceID: AudioDeviceID) {
        guard !isWritingVolumes, Date() > suppressingOutputHUDUntil else { return }
        updateLocalDeviceState(deviceID: deviceID, isOutput: true,
                               volume: readSmartVolume(deviceID: deviceID, scope: kAudioObjectPropertyScopeOutput),
                               isMuted: CoreAudioHelper.readDeviceMuted(deviceID: deviceID, scope: kAudioObjectPropertyScopeOutput))
    }

    private func refreshMicRunningState() {
        let micID = defaultInputDevice?.deviceID ?? AudioObjectID(kAudioObjectUnknown)
        guard micID != AudioObjectID(kAudioObjectUnknown) else {
            isMicInUse = false
            return
        }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var running: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(micID, &addr, 0, nil, &size, &running)
        isMicInUse = running != 0
    }

    private func readSmartVolume(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Float {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &addr) {
            return CoreAudioHelper.readDeviceVolume(deviceID: deviceID, scope: scope)
        }
        var scalarAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: scope,
            mElement: 1
        )
        if AudioObjectHasProperty(deviceID, &scalarAddr) {
            var vol: Float32 = 1.0
            var size = UInt32(MemoryLayout<Float32>.size)
            AudioObjectGetPropertyData(deviceID, &scalarAddr, 0, nil, &size, &vol)
            return vol.isFinite ? max(0, min(1, vol)) : 1.0
        }
        return 1.0
    }

    nonisolated private static func writeSmartVolume(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope, volume: Float) {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &addr) {
            CoreAudioHelper.setDeviceVolume(deviceID: deviceID, scope: scope, volume: volume)
            return
        }
        for channel: UInt32 in [0, 1, 2] {
            var scalarAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: scope,
                mElement: channel
            )
            if AudioObjectHasProperty(deviceID, &scalarAddr) {
                var vol = Float32(max(0, min(1, volume)))
                AudioObjectSetPropertyData(deviceID, &scalarAddr, 0, nil, UInt32(MemoryLayout<Float32>.size), &vol)
            }
        }
    }

    // MARK: - Persistence

    private func loadStore() {
        guard let data = try? Data(contentsOf: storeURL),
              let decoded = try? JSONDecoder().decode(AudioPersistedStore.self, from: data) else {
            return
        }
        store = decoded
    }

    private func saveStore() {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        guard let data = try? JSONEncoder().encode(store) else { return }
        try? data.write(to: storeURL, options: .atomic)
        // Attaches what now needs it, and lets go of an app that is back to its normal sound.
        refreshProcesses()
    }

    private func scheduleSaveStore() {
        saveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.saveStore()
            }
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }
}
