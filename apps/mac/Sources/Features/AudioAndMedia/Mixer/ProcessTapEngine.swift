import AppKit
import AudioToolbox
import CoreAudio
import Foundation

// MARK: - CoreAudio Tap Resources & Teardown

nonisolated struct MarkTapResources {
    var tapID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    var aggregateDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    var deviceProcID: AudioDeviceIOProcID? = nil
    var tapDescription: CATapDescription? = nil

    var isActive: Bool {
        tapID != AudioObjectID(kAudioObjectUnknown)
            || aggregateDeviceID != AudioObjectID(kAudioObjectUnknown)
    }

    mutating func destroy() {
        let aggID = aggregateDeviceID
        let tID = tapID
        let procID = deviceProcID

        tapID = AudioObjectID(kAudioObjectUnknown)
        aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
        deviceProcID = nil
        tapDescription = nil

        if aggID != AudioObjectID(kAudioObjectUnknown), let procID {
            AudioDeviceStop(aggID, procID)
            AudioDeviceDestroyIOProcID(aggID, procID)
        }
        if aggID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyAggregateDevice(aggID)
        }
        if tID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyProcessTap(tID)
        }
    }
}

// MARK: - Per-App CoreAudio Process Tap Controller

final class ProcessTapController: @unchecked Sendable {
    let app: AudioAppInfo
    private(set) var targetDeviceUID: String
    /// Only measures the sound: the app keeps playing by itself, untouched.
    let listenOnly: Bool

    private var resources = MarkTapResources()
    private let lifecycleQueue = DispatchQueue(label: "io.github.originels.nook.CoreAudioTapLifecycle", qos: .userInitiated)
    private let ioQueue = DispatchQueue(label: "io.github.originels.nook.ProcessTap", qos: .userInitiated)
    private var eqProcessor: AudioBiquadEQ?

    // RT-safe atomic scalar boundary (aligned single-word Float/Bool reads/writes on ARM64)
    private var _targetGain: Float = 1.0
    private var _currentGain: Float = 1.0
    private var _isMuted: Bool = false
    private var _peakLevel: Float = 0.0
    private var _isInvalidated: Bool = false

    var volume: Float = 1.0 {
        didSet { syncTargetGain() }
    }
    var boost: BoostLevel = .x1 {
        didSet { syncTargetGain() }
    }
    var isMuted: Bool = false {
        didSet { _isMuted = isMuted }
    }
    var audioLevel: Float { _peakLevel }

    init(app: AudioAppInfo, targetDeviceUID: String, settings: SavedAppAudioSettings, globalEQ: EQSettings, listenOnly: Bool = false) {
        self.app = app
        self.listenOnly = listenOnly
        self.targetDeviceUID = targetDeviceUID
        self.volume = settings.volume
        self.boost = settings.boost
        self.isMuted = settings.isMuted
        self._isMuted = settings.isMuted
        let initialGain = settings.volume * settings.boost.rawValue
        self._targetGain = initialGain
        self._currentGain = initialGain

        let eqToUse = settings.eq.isEnabled ? settings.eq : globalEQ
        self.eqProcessor = AudioBiquadEQ(sampleRate: 48000)
        self.eqProcessor?.update(settings: eqToUse)
    }

    private func syncTargetGain() {
        _targetGain = max(0, min(4.0, volume * boost.rawValue))
    }

    func updateEQ(_ settings: EQSettings) {
        eqProcessor?.update(settings: settings)
    }

    func activateAsync() async throws {
        let uid = targetDeviceUID
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            lifecycleQueue.async { [weak self] in
                guard let self else {
                    cont.resume(returning: ())
                    return
                }
                do {
                    try self.activateSync(targetUID: uid)
                    cont.resume(returning: ())
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    func switchOutputDeviceAsync(to newUID: String) async throws {
        guard !newUID.isEmpty else { return }
        _isInvalidated = true
        _peakLevel = 0
        targetDeviceUID = newUID
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            lifecycleQueue.async { [weak self] in
                guard let self else {
                    cont.resume(returning: ())
                    return
                }
                self.resources.destroy()
                self._isInvalidated = false
                do {
                    try self.activateSync(targetUID: newUID)
                    cont.resume(returning: ())
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    func invalidate() {
        _isInvalidated = true
        _peakLevel = 0
        // Keeps itself alive until it is done: a tap left behind would keep its app silent.
        lifecycleQueue.async { self.resources.destroy() }
    }

    private func activateSync(targetUID: String) throws {
        guard !resources.isActive, !_isInvalidated else { return }
        guard !targetUID.isEmpty else {
            throw NSError(domain: "MarkAudio", code: -2, userInfo: [NSLocalizedDescriptionKey: "No target output device for \(app.name)"])
        }
        guard !app.objectIDs.isEmpty else {
            throw NSError(domain: "MarkAudio", code: -1, userInfo: [NSLocalizedDescriptionKey: "No audio objects for \(app.name)"])
        }

        // 1. Create CATapDescription (official macOS 14.2+/15+ Process Tap API)
        let tapDesc = CATapDescription(stereoMixdownOfProcesses: app.objectIDs)
        tapDesc.name = "MarkTap-\(app.pid)"
        tapDesc.muteBehavior = listenOnly ? .unmuted : .mutedWhenTapped
        tapDesc.isPrivate = true
        let tapUUID = tapDesc.uuid

        var tapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(tapDesc, &tapID)
        guard tapStatus == noErr, tapID != AudioObjectID(kAudioObjectUnknown) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(tapStatus), userInfo: [NSLocalizedDescriptionKey: "AudioHardwareCreateProcessTap failed (\(tapStatus))"])
        }

        resources.tapID = tapID
        resources.tapDescription = tapDesc

        // 2. Create Private Aggregate Device wrapping output device + tap
        let isBT = CoreAudioHelper.isBluetoothDevice(uid: targetUID)
        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "MarkAgg-\(app.pid)",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: targetUID,
            kAudioAggregateDeviceClockDeviceKey: targetUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [
                [
                    kAudioSubDeviceUIDKey: targetUID,
                    kAudioSubDeviceDriftCompensationKey: false
                ]
            ],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUUID.uuidString,
                    kAudioSubTapDriftCompensationKey: !isBT
                ]
            ]
        ]

        var aggID = AudioObjectID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &aggID)
        guard aggStatus == noErr, aggID != AudioObjectID(kAudioObjectUnknown) else {
            resources.destroy()
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(aggStatus), userInfo: [NSLocalizedDescriptionKey: "AudioHardwareCreateAggregateDevice failed (\(aggStatus))"])
        }
        resources.aggregateDeviceID = aggID

        // Match EQ sample rate to aggregate nominal rate
        let sampleRate = CoreAudioHelper.readNominalSampleRate(deviceID: aggID) ?? 48000
        eqProcessor?.updateSampleRate(sampleRate)

        let eq = eqProcessor

        // 3. Install real-time IO Proc (never on main thread!)
        var procID: AudioDeviceIOProcID?
        let procStatus = AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, ioQueue) { [weak self] _, inInputData, _, outOutputData, _ in
            guard let self, !self._isInvalidated else { return }
            Self.processIO(
                controller: self,
                eq: eq,
                inInputData: inInputData,
                outOutputData: outOutputData
            )
        }
        guard procStatus == noErr, let procID else {
            resources.destroy()
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(procStatus), userInfo: [NSLocalizedDescriptionKey: "AudioDeviceCreateIOProcIDWithBlock failed (\(procStatus))"])
        }
        resources.deviceProcID = procID

        // Disable extra hardware input streams (e.g. USB interface mic inputs) so only tap input runs
        Self.disableExtraHardwareInputs(aggregateID: aggID, procID: procID)

        // 4. Start audio rendering
        let startStatus = AudioDeviceStart(aggID, procID)
        guard startStatus == noErr else {
            resources.destroy()
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(startStatus), userInfo: [NSLocalizedDescriptionKey: "AudioDeviceStart failed (\(startStatus))"])
        }
    }

    // MARK: - Real-time Audio Callback (no locks, no allocations, no logging)

    nonisolated private static func processIO(
        controller: ProcessTapController,
        eq: AudioBiquadEQ?,
        inInputData: UnsafePointer<AudioBufferList>?,
        outOutputData: UnsafeMutablePointer<AudioBufferList>?
    ) {
        guard !controller._isInvalidated, let outOutputData else { return }
        let outList = UnsafeMutableAudioBufferListPointer(outOutputData)

        // Zero output buffers initially
        for buf in outList {
            if let data = buf.mData {
                memset(data, 0, Int(buf.mDataByteSize))
            }
        }

        guard let inInputData else {
            controller._peakLevel = 0
            return
        }
        let inList = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
        guard !inList.isEmpty, !outList.isEmpty else {
            controller._peakLevel = 0
            return
        }

        // Trailing input buffers come from the process tap
        let tapStartIndex = max(0, inList.count - outList.count)
        let targetGain = controller._targetGain
        let muted = controller._isMuted
        let listenOnly = controller.listenOnly
        var gain = controller._currentGain
        var blockPeak: Float = 0

        let bufPairs = min(outList.count, inList.count - tapStartIndex)
        for i in 0..<bufPairs {
            let inBuf = inList[tapStartIndex + i]
            let outBuf = outList[i]
            guard let inPtrRaw = inBuf.mData, let outPtrRaw = outBuf.mData else { continue }

            let byteCount = min(Int(inBuf.mDataByteSize), Int(outBuf.mDataByteSize))
            let sampleCount = byteCount / MemoryLayout<Float>.size
            guard sampleCount > 0 else { continue }

            let inSamples = inPtrRaw.assumingMemoryBound(to: Float.self)
            let outSamples = outPtrRaw.assumingMemoryBound(to: Float.self)

            // Smooth gain ramp per buffer + peak tracking
            let channels = max(1, Int(outBuf.mNumberChannels))
            let frames = sampleCount / channels

            // Copy & track raw input peak for VU even when muted
            for s in 0..<sampleCount {
                let rawSample = inSamples[s]
                let sample: Float = rawSample.isFinite ? rawSample : 0
                let absVal = abs(sample)
                if absVal > blockPeak { blockPeak = absVal }
                if listenOnly { continue }
                if muted {
                    outSamples[s] = 0
                } else {
                    if s % channels == 0 {
                        gain += (targetGain - gain) * 0.015
                    }
                    outSamples[s] = sample * gain
                }
            }

            if !muted && !listenOnly {
                if channels == 2, let eq {
                    eq.processInterleavedStereo(outSamples, frameCount: frames)
                }
                AudioSoftLimiter.processBuffer(outSamples, sampleCount: sampleCount)
            }
        }

        controller._currentGain = gain.isFinite ? gain : targetGain
        // Smooth decay for UI VU meter
        let prevPeak = controller._peakLevel.isFinite ? controller._peakLevel : 0
        // Before the volume: the mixer draws it inside the part of the bar that the volume lets through.
        let effectivePeak = muted ? 0 : min(1.0, max(0, blockPeak))
        let nextPeak = effectivePeak > prevPeak ? effectivePeak : (prevPeak * 0.82 + effectivePeak * 0.18)
        controller._peakLevel = nextPeak.isFinite ? min(1.0, max(0, nextPeak)) : 0
    }

    private static func disableExtraHardwareInputs(aggregateID: AudioObjectID, procID: AudioDeviceIOProcID) {
        let inputCount = CoreAudioHelper.streamCount(deviceID: aggregateID, scope: kAudioObjectPropertyScopeInput)
        let outputCount = CoreAudioHelper.streamCount(deviceID: aggregateID, scope: kAudioObjectPropertyScopeOutput)
        guard inputCount > 0, outputCount > 0 else { return }
        let usedInputs = min(outputCount, inputCount)
        guard inputCount > usedInputs else { return }

        let headerSize = MemoryLayout<UnsafeMutableRawPointer>.size + MemoryLayout<UInt32>.size
        let totalSize = headerSize + inputCount * MemoryLayout<UInt32>.size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: totalSize, alignment: MemoryLayout<UnsafeMutableRawPointer>.alignment)
        defer { raw.deallocate() }

        raw.storeBytes(of: unsafeBitCast(procID, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        raw.storeBytes(of: UInt32(inputCount), toByteOffset: MemoryLayout<UnsafeMutableRawPointer>.size, as: UInt32.self)
        let flagsPtr = raw.advanced(by: headerSize)
        for i in 0..<inputCount {
            let used: UInt32 = (i >= inputCount - usedInputs) ? 1 : 0
            flagsPtr.advanced(by: i * MemoryLayout<UInt32>.size).storeBytes(of: used, as: UInt32.self)
        }

        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyIOProcStreamUsage,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(aggregateID, &addr, 0, nil, UInt32(totalSize), raw)
    }
}

// MARK: - CoreAudio C-Property Helpers

enum CoreAudioHelper {
    static func readDeviceIDs() -> [AudioDeviceID] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else {
            return []
        }
        return ids
    }

    static func readDefaultDevice(isOutput: Bool) -> AudioDeviceID {
        var addr = AudioObjectPropertyAddress(
            mSelector: isOutput ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return id
    }

    static func setDefaultDevice(_ deviceID: AudioDeviceID, isOutput: Bool) {
        var addr = AudioObjectPropertyAddress(
            mSelector: isOutput ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var mutableID = deviceID
        AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            0,
            nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &mutableID
        )
    }

    static func readStringProperty(objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, &value)
        guard status == noErr, let str = value?.takeRetainedValue() else { return nil }
        return str as String
    }

    static func streamCount(deviceID: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &size) == noErr else { return 0 }
        return Int(size) / MemoryLayout<AudioStreamID>.size
    }

    static func readNominalSampleRate(deviceID: AudioObjectID) -> Double? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &rate) == noErr else { return nil }
        return rate
    }

    static func readTransportKind(deviceID: AudioObjectID) -> AudioTransportKind {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &transport) == noErr else { return .other }
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:         return .builtIn
        case kAudioDeviceTransportTypeBluetooth,
             kAudioDeviceTransportTypeBluetoothLE:     return .bluetooth
        case kAudioDeviceTransportTypeUSB:             return .usb
        case kAudioDeviceTransportTypeDisplayPort,
             kAudioDeviceTransportTypeHDMI:            return .display
        case kAudioDeviceTransportTypeVirtual,
             kAudioDeviceTransportTypeAggregate:       return .virtual
        default:                                       return .other
        }
    }

    static func isBluetoothDevice(uid: String) -> Bool {
        for id in readDeviceIDs() {
            if readStringProperty(objectID: id, selector: kAudioDevicePropertyDeviceUID) == uid {
                return readTransportKind(deviceID: id) == .bluetooth
            }
        }
        return false
    }

    static func readDeviceVolume(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Float {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return 1.0 }
        var vol: Float32 = 1.0
        var size = UInt32(MemoryLayout<Float32>.size)
        AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &vol)
        return vol.isFinite ? max(0, min(1, vol)) : 1.0
    }

    static func setDeviceVolume(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope, volume: Float) {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return }
        var vol = Float32(max(0, min(1, volume)))
        AudioObjectSetPropertyData(deviceID, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &vol)
    }

    static func readDeviceMuted(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return false }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &muted)
        return muted != 0
    }

    static func setDeviceMuted(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope, muted: Bool) {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return }
        var val: UInt32 = muted ? 1 : 0
        AudioObjectSetPropertyData(deviceID, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &val)
    }

    // MARK: - Process Object enumeration (macOS 14.2+ CoreAudio)

    static func readProcessObjectIDs() -> [AudioObjectID] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var objIDs = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &objIDs) == noErr else {
            return []
        }
        return objIDs
    }

    /// The app a helper belongs to: "Google Chrome" for "Google Chrome Helper (Renderer)".
    private static func ownerApp(of pid: pid_t) -> URL? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        let parts = String(cString: buffer).components(separatedBy: ".app/")
        // Two ".app" in the path: the first holds the second.
        return parts.count > 2 ? URL(fileURLWithPath: parts[0] + ".app") : nil
    }

    /// `keeping`: helpers that played a moment ago and stay listed although they are quiet.
    static func readAudioProcesses(keeping: Set<pid_t> = []) -> [AudioAppInfo] {
        let objIDs = readProcessObjectIDs()
        let selfPID = ProcessInfo.processInfo.processIdentifier
        var grouped: [pid_t: (name: String, bundleID: String?, objIDs: [AudioObjectID], running: Bool, owner: URL?)] = [:]

        for objID in objIDs {
            var pidAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            guard AudioObjectGetPropertyData(objID, &pidAddr, 0, nil, &pidSize, &pid) == noErr,
                  pid > 0, pid != selfPID, kill(pid, 0) == 0 else { continue }

            var runAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningOutput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var isRunning: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            AudioObjectGetPropertyData(objID, &runAddr, 0, nil, &runSize, &isRunning)

            let bundleID = readStringProperty(objectID: objID, selector: kAudioProcessPropertyBundleID)
            let runningApp = NSRunningApplication(processIdentifier: pid)
            // An app with windows of its own (the Simulator inside Xcode) keeps its own name.
            let owner = runningApp?.activationPolicy == .regular ? nil : ownerApp(of: pid)
            let name = owner.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
                ?? runningApp?.localizedName
                ?? bundleID?.components(separatedBy: ".").last
                ?? "App #\(pid)"

            if isSystemDaemon(bundleID: bundleID, name: name) { continue }
            // Skip silent UI-less helpers; keep active audio renderers (e.g. WebKit/Chrome playing audio)
            if isRunning == 0, !keeping.contains(pid), runningApp == nil || runningApp?.activationPolicy == .prohibited {
                continue
            }

            if var existing = grouped[pid] {
                existing.objIDs.append(objID)
                existing.running = existing.running || (isRunning != 0)
                grouped[pid] = existing
            } else {
                grouped[pid] = (name: name, bundleID: bundleID, objIDs: [objID], running: isRunning != 0, owner: owner)
            }
        }

        return grouped.map { pid, info in
            AudioAppInfo(
                pid: pid,
                name: info.name,
                bundleID: info.bundleID,
                objectIDs: info.objIDs,
                isRunningAudio: info.running,
                ownerPath: info.owner?.path
            )
        }.sorted { lhs, rhs in
            if lhs.isRunningAudio != rhs.isRunningAudio { return lhs.isRunningAudio }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static let daemonPrefixes = [
        "com.apple.siri", "com.apple.assistant", "com.apple.audio",
        "com.apple.coreaudio", "com.apple.mediaremote", "com.apple.systemsound",
        "com.apple.notificationcenter", "com.apple.speech", "com.apple.dictation",
        "com.apple.corespeech", "com.apple.voicecontrol", "com.apple.hearingd",
        "com.apple.screencapture", "com.apple.replay"
    ]

    private static let daemonNames = [
        "systemsoundserverd", "coreaudiod", "audiomxd", "speechrecognitiond",
        "corespeechd", "screencapture", "replayd", "avconferenced"
    ]

    private static func isSystemDaemon(bundleID: String?, name: String) -> Bool {
        if let bid = bundleID?.lowercased(),
           daemonPrefixes.contains(where: { bid.hasPrefix($0) }) {
            return true
        }
        let lowerName = name.lowercased()
        return daemonNames.contains(where: { lowerName.hasPrefix($0) })
    }
}
