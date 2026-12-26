import AppKit
import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit

enum MarkFolderPicker {
    @MainActor
    static func chooseDirectory(current: URL, message: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = tr("Choisir")
        panel.message = message
        panel.directoryURL = current
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.path
    }

    static func resolvedDirectory(customPath: String, defaultURL: URL) -> URL {
        let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let expanded = (trimmed as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded, isDirectory: true)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
                if isDir.boolValue { return url }
            } else if (try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)) != nil {
                return url
            }
        }
        try? FileManager.default.createDirectory(at: defaultURL, withIntermediateDirectories: true)
        return defaultURL
    }

    static func friendlyPath(for url: URL) -> String {
        let home = NSHomeDirectory()
        let p = url.path
        if p == home { return "~" }
        if p.hasPrefix(home + "/") {
            return "~" + p.dropFirst(home.count)
        }
        return p
    }
}

struct SavedClipItem: Identifiable, Equatable {
    var id: String { url.path }
    let url: URL
    let name: String
    let date: Date
    let sizeBytes: Int64

    var isDirectRecording: Bool {
        name.hasPrefix("Nook-Rec-") || name.hasPrefix("Mark-Rec-")
    }
}

/// Unified NVIDIA ShadowPlay-style rolling Replay Buffer + OBS-style Continuous Recorder.
/// Both pipelines share one hardware-backed `SCStream` so triggering or stopping Continuous Record never interrupts Replay.
@MainActor
final class ReplayBufferManager: NSObject, ObservableObject {
    static let shared = ReplayBufferManager()

    private static let autoBufferKey = "mark.replay.autoBufferEnabled"
    private static let bufferSecondsKey = "mark.replay.bufferSeconds"
    private static let clipAudioKey = "mark.replay.clipAudioEnabled"
    private static let recordAudioKey = "mark.replay.recordAudioEnabled"
    private static let clipsDirKey = "mark.replay.clipsDirectory"
    private static let recordingsDirKey = "mark.replay.recordingsDirectory"
    static let supportedDurations: [Int] = [15, 30, 60, 120, 180, 300, 600]
    /// One file of the replay: each new one starts the encoder again, so not too short.
    private static let chunkSeconds = 10
    /// Enough whole files for the chosen duration besides the one being written.
    private var maxChunks: Int { (bufferSeconds + Self.chunkSeconds - 1) / Self.chunkSeconds + 1 }

    static var defaultOutputDirectory: URL {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
        try? FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
        return desktop
    }

    static func formattedDuration(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m"
    }

    /// Always-on NVIDIA Replay ring buffer state
    @Published private(set) var isRecording: Bool = false
    /// OBS-style continuous manual recording state (parallel-safe)
    @Published private(set) var isDirectRecording: Bool = false
    @Published private(set) var recordingElapsedSeconds: Int = 0
    @Published private(set) var isSaving: Bool = false
    @Published var bufferSeconds: Int = {
        let saved = UserDefaults.standard.integer(forKey: bufferSecondsKey)
        return supportedDurations.contains(saved) ? saved : 60
    }() {
        didSet {
            UserDefaults.standard.set(bufferSeconds, forKey: Self.bufferSecondsKey)
            if isRecording {
                statusMessage = tr("Replay actif (-%1$@)", Self.formattedDuration(bufferSeconds))
            }
        }
    }
    @Published var autoBufferEnabled: Bool = {
        if UserDefaults.standard.object(forKey: autoBufferKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: autoBufferKey)
    }() {
        didSet {
            UserDefaults.standard.set(autoBufferEnabled, forKey: Self.autoBufferKey)
            if autoBufferEnabled && !isRecording {
                startBuffer()
            } else if !autoBufferEnabled && isRecording {
                stopBuffer()
            }
        }
    }
    @Published var clipAudioEnabled: Bool = {
        if UserDefaults.standard.object(forKey: clipAudioKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: clipAudioKey)
    }() {
        didSet {
            UserDefaults.standard.set(clipAudioEnabled, forKey: Self.clipAudioKey)
            handleAudioPreferenceChanged(resetReplay: true)
        }
    }
    @Published var recordAudioEnabled: Bool = {
        if UserDefaults.standard.object(forKey: recordAudioKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: recordAudioKey)
    }() {
        didSet {
            UserDefaults.standard.set(recordAudioEnabled, forKey: Self.recordAudioKey)
            handleAudioPreferenceChanged(resetReplay: false)
        }
    }
    @Published var clipsDirectoryPath: String = {
        UserDefaults.standard.string(forKey: clipsDirKey) ?? ""
    }() {
        didSet {
            UserDefaults.standard.set(clipsDirectoryPath, forKey: Self.clipsDirKey)
            refreshSavedClips()
        }
    }
    @Published var recordingsDirectoryPath: String = {
        UserDefaults.standard.string(forKey: recordingsDirKey) ?? ""
    }() {
        didSet {
            UserDefaults.standard.set(recordingsDirectoryPath, forKey: Self.recordingsDirKey)
            refreshSavedClips()
        }
    }
    @Published private(set) var statusMessage: String = ""
    @Published private(set) var savedClips: [SavedClipItem] = []

    var clipsFolder: URL {
        MarkFolderPicker.resolvedDirectory(customPath: clipsDirectoryPath, defaultURL: Self.defaultOutputDirectory)
    }

    var recordingsFolder: URL {
        MarkFolderPicker.resolvedDirectory(customPath: recordingsDirectoryPath, defaultURL: Self.defaultOutputDirectory)
    }

    var isCustomClipsFolder: Bool { !clipsDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var isCustomRecordingsFolder: Bool { !recordingsDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var clipsDisplayPath: String { MarkFolderPicker.friendlyPath(for: clipsFolder) }
    var recordingsDisplayPath: String { MarkFolderPicker.friendlyPath(for: recordingsFolder) }

    func chooseClipsFolder() {
        if let path = MarkFolderPicker.chooseDirectory(current: clipsFolder, message: tr("Choisissez le dossier où enregistrer vos Clips vidéo.")) {
            clipsDirectoryPath = path
        }
    }

    func resetClipsFolder() { clipsDirectoryPath = "" }
    func revealClipsFolder() { NSWorkspace.shared.open(clipsFolder) }

    func chooseRecordingsFolder() {
        if let path = MarkFolderPicker.chooseDirectory(current: recordingsFolder, message: tr("Choisissez le dossier où enregistrer vos vidéos continues (Rec).")) {
            recordingsDirectoryPath = path
        }
    }

    func resetRecordingsFolder() { recordingsDirectoryPath = "" }
    func revealRecordingsFolder() { NSWorkspace.shared.open(recordingsFolder) }

    private var wantsSystemAudio: Bool { clipAudioEnabled || recordAudioEnabled }
    private var streamHasAudio: Bool = false

    var recordingElapsedText: String {
        String(format: "%02d:%02d", recordingElapsedSeconds / 60, recordingElapsedSeconds % 60)
    }

    private final class WriterState: @unchecked Sendable {
        var isActive: Bool = false
        var includeAudio: Bool = true
        var writer: AVAssetWriter?
        var videoInput: AVAssetWriterInput?
        var audioInput: AVAssetWriterInput?
        var sessionStarted = false
        var chunkURL: URL?
        var hasVideoFrame = false
        var width: Int = 1920
        var height: Int = 1080
    }

    private var stream: SCStream?
    private var streamInitTask: Task<Bool, Never>?
    private var audioSyncTask: Task<Void, Never>?
    private let writerQueue = DispatchQueue(label: "io.github.originels.nook.ReplayWriter", qos: .userInitiated)
    private let replayWriter = WriterState()
    private let directWriter = WriterState()
    private var completedChunks: [URL] = []
    private var chunkTimer: Timer?
    private var recordElapsedTimer: Timer?
    private var directOutputURL: URL?
    nonisolated(unsafe) private var streamWidth: Int = 1920
    nonisolated(unsafe) private var streamHeight: Int = 1080

    private var bufferDir: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nook/ReplayBuffer", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private override init() {
        super.init()
        refreshSavedClips()
        if autoBufferEnabled && FeatureConfigManager.shared.isEnabled(.replayClip) && CGPreflightScreenCaptureAccess() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self, self.autoBufferEnabled, !self.isRecording else { return }
                self.startBuffer(promptIfNeeded: false)
            }
        }
    }

    // MARK: - OBS-Style Continuous Record (runs cleanly alongside Replay)

    func toggleDirectRecording() {
        if isDirectRecording {
            stopDirectRecording()
        } else {
            startDirectRecording()
        }
    }

    func startDirectRecording() {
        // The Enregistrer plugin: removed, no recording starts.
        guard !isDirectRecording, PluginRegistry.shared.isInstalled("record") else { return }
        statusMessage = tr("Démarrage enregistrement…")

        Task {
            guard await ensurePermission() else { return }
            if wantsSystemAudio && !streamHasAudio && stream != nil && !isRecording {
                await restartStreamForAudioConfig()
            }
            guard await ensureStreamRunning() else { return }

            let destFolder = recordingsFolder
            try? FileManager.default.createDirectory(at: destFolder, withIntermediateDirectories: true)
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let outURL = destFolder.appendingPathComponent("Nook-Rec-\(fmt.string(from: Date())).mp4")
            // « Ta voix » is a feature of Enregistrer that can be turned off.
            let includeAudio = self.recordAudioEnabled && PluginRegistry.shared.isOn("record", "voice")

            await beginWriterAsync(directWriter, at: outURL, width: streamWidth, height: streamHeight, includeAudio: includeAudio)
            self.directOutputURL = outURL
            self.isDirectRecording = true
            self.recordingElapsedSeconds = 0
            self.startRecordTimer()
            self.statusMessage = includeAudio ? tr("● Enregistrement OBS (avec son)") : tr("● Enregistrement OBS (muet)")
            AudioManager.shared.showHUD(
                icon: "record.circle.fill",
                title: tr("Enregistrement démarré"),
                subtitle: includeAudio ? tr("Capture vidéo + audio continue") : tr("Capture vidéo continue (sans audio)"),
                level: 1,
                isMuted: false
            )
        }
    }

    func stopDirectRecording() {
        guard isDirectRecording else { return }
        let outURL = directOutputURL
        directOutputURL = nil
        isDirectRecording = false
        recordElapsedTimer?.invalidate()
        recordElapsedTimer = nil
        recordingElapsedSeconds = 0
        isSaving = true
        statusMessage = tr("Finalisation vidéo…")

        Task {
            let finished = await finalizeWriter(directWriter)
            await stopStreamIfIdle()
            self.isSaving = false
            if let finalURL = finished ?? outURL, FileManager.default.fileExists(atPath: finalURL.path) {
                self.statusMessage = isRecording ? tr("Replay actif (-%1$@)", Self.formattedDuration(bufferSeconds)) : tr("✓ Vidéo sauvegardée")
                self.refreshSavedClips()
                AudioManager.shared.showHUD(
                    icon: "film.fill",
                    title: tr("Vidéo sauvegardée"),
                    subtitle: finalURL.lastPathComponent,
                    level: 1,
                    isMuted: false
                )
            } else {
                self.statusMessage = tr("❌ Aucune image capturée.")
            }
        }
    }

    /// Filming the README: the Rec button shows it records, with nothing written.
    func demoRecord(_ on: Bool) {
        isDirectRecording = on
        recordingElapsedSeconds = 0
        if on { startRecordTimer() } else { recordElapsedTimer?.invalidate(); recordElapsedTimer = nil }
    }

    private func startRecordTimer() {
        recordElapsedTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isDirectRecording else { return }
                self.recordingElapsedSeconds += 1
            }
        }
        RunLoop.main.add(t, forMode: .common)
        recordElapsedTimer = t
    }

    // MARK: - NVIDIA Instant Replay Buffer (rolling segments)

    func toggleBuffer() {
        if isRecording {
            stopBuffer()
        } else {
            startBuffer()
        }
    }

    func startBuffer(promptIfNeeded: Bool = true) {
        // The Replay plugin: removed, the screen isn't kept.
        guard !isRecording, PluginRegistry.shared.isInstalled("replay") else { return }
        statusMessage = tr("Initialisation Replay…")
        Task {
            guard await ensurePermission(promptIfNeeded: promptIfNeeded) else { return }
            clearTempChunks()
            guard await ensureStreamRunning() else { return }
            self.isRecording = true
            self.statusMessage = tr("Replay actif (-%1$@)", Self.formattedDuration(self.bufferSeconds))
            self.startChunkRotation()
        }
    }

    func stopBuffer() {
        chunkTimer?.invalidate()
        chunkTimer = nil
        isRecording = false
        statusMessage = tr("Replay arrêté")
        Task {
            _ = await finalizeWriter(replayWriter)
            clearTempChunks()
            await stopStreamIfIdle()
        }
    }

    // MARK: - Shared SCStream Lifecycle

    private func ensurePermission(promptIfNeeded: Bool = true) async -> Bool {
        if !CGPreflightScreenCaptureAccess() {
            if promptIfNeeded {
                _ = CGRequestScreenCaptureAccess()
            }
            statusMessage = tr("❌ Autorisez l'Enregistrement d'écran dans Réglages Système.")
            AudioManager.shared.showHUD(
                icon: "exclamationmark.triangle.fill",
                title: tr("Autorisation requise"),
                subtitle: tr("Activez Enregistrement d'écran pour Nook"),
                level: 1,
                isMuted: true
            )
            return false
        }
        return true
    }

    private func ensureStreamRunning() async -> Bool {
        if stream != nil { return true }
        if let pending = streamInitTask {
            return await pending.value
        }
        let task = Task<Bool, Never> { @MainActor [weak self] in
            guard let self else { return false }
            defer { self.streamInitTask = nil }
            if self.stream != nil { return true }
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first else {
                    self.statusMessage = tr("❌ Aucun écran détecté.")
                    return false
                }
                let filter = SCContentFilter(display: display, excludingWindows: [])
                let cfg = SCStreamConfiguration()
                let scale = min(1.0, 1920.0 / Double(max(1, display.width)))
                let evenW = max(320, (Int(Double(display.width) * scale) / 2) * 2)
                let evenH = max(240, (Int(Double(display.height) * scale) / 2) * 2)
                cfg.width = evenW
                cfg.height = evenH
                cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
                // What the encoder works in: nothing to convert for each frame.
                cfg.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                let captureAudio = self.wantsSystemAudio
                cfg.capturesAudio = captureAudio
                cfg.sampleRate = 48000
                cfg.channelCount = 2
                cfg.showsCursor = true

                self.streamWidth = evenW
                self.streamHeight = evenH

                let scStream = SCStream(filter: filter, configuration: cfg, delegate: nil)
                try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.writerQueue)
                if captureAudio {
                    try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: self.writerQueue)
                }
                try await scStream.startCapture()
                self.stream = scStream
                self.streamHasAudio = captureAudio
                return true
            } catch {
                self.statusMessage = tr("❌ Capture impossible : %1$@", error.localizedDescription)
                return false
            }
        }
        streamInitTask = task
        return await task.value
    }

    private func stopStreamIfIdle() async {
        guard !isRecording && !isDirectRecording else { return }
        if let scStream = stream {
            stream = nil
            streamHasAudio = false
            try? await scStream.stopCapture()
        }
    }

    private func handleAudioPreferenceChanged(resetReplay: Bool) {
        audioSyncTask?.cancel()
        audioSyncTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if resetReplay && isRecording {
                chunkTimer?.invalidate()
                _ = await finalizeWriter(replayWriter)
                clearTempChunks()
                if !Task.isCancelled && !isDirectRecording && wantsSystemAudio != streamHasAudio {
                    await restartStreamForAudioConfig()
                }
                if !Task.isCancelled && self.isRecording {
                    self.startChunkRotation()
                }
                return
            }
            if !Task.isCancelled && !isDirectRecording && wantsSystemAudio != streamHasAudio && stream != nil {
                await restartStreamForAudioConfig()
                if !Task.isCancelled && self.isRecording {
                    self.startChunkRotation()
                }
            }
        }
    }

    private func restartStreamForAudioConfig() async {
        chunkTimer?.invalidate()
        if isRecording {
            _ = await finalizeWriter(replayWriter)
        }
        if let scStream = stream {
            stream = nil
            streamHasAudio = false
            try? await scStream.stopCapture()
        }
        _ = await ensureStreamRunning()
    }

    private func clearTempChunks() {
        for u in completedChunks { try? FileManager.default.removeItem(at: u) }
        completedChunks.removeAll()
        if let files = try? FileManager.default.contentsOfDirectory(at: bufferDir, includingPropertiesForKeys: nil) {
            for u in files { try? FileManager.default.removeItem(at: u) }
        }
    }

    private func startChunkRotation() {
        chunkTimer?.invalidate()
        rotateChunk()
        let t = Timer.scheduledTimer(withTimeInterval: TimeInterval(Self.chunkSeconds), repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.rotateChunk()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        chunkTimer = t
    }

    private func rotateChunk() {
        let maxChunks = maxChunks
        let newURL = bufferDir.appendingPathComponent("chunk_\(Int(Date().timeIntervalSince1970 * 1000)).mp4")
        let w = streamWidth
        let h = streamHeight
        let includeAudio = clipAudioEnabled
        writerQueue.async { [weak self] in
            guard let self else { return }
            let finishedURL = self.finishWriterSync(self.replayWriter)
            self.beginWriterSync(self.replayWriter, at: newURL, width: w, height: h, includeAudio: includeAudio)
            if let finishedURL {
                DispatchQueue.main.async {
                    guard self.isRecording else {
                        try? FileManager.default.removeItem(at: finishedURL)
                        return
                    }
                    self.completedChunks.append(finishedURL)
                    while self.completedChunks.count > maxChunks {
                        let old = self.completedChunks.removeFirst()
                        try? FileManager.default.removeItem(at: old)
                    }
                }
            }
        }
    }

    private func beginWriterAsync(_ state: WriterState, at url: URL, width: Int, height: Int, includeAudio: Bool) async {
        await withCheckedContinuation { cont in
            writerQueue.async { [weak self] in
                self?.beginWriterSync(state, at: url, width: width, height: height, includeAudio: includeAudio)
                cont.resume(returning: ())
            }
        }
    }

    private func finalizeWriter(_ state: WriterState) async -> URL? {
        await withCheckedContinuation { cont in
            writerQueue.async { [weak self] in
                cont.resume(returning: self?.finishWriterSync(state))
            }
        }
    }

    nonisolated private func beginWriterSync(_ state: WriterState, at url: URL, width: Int, height: Int, includeAudio: Bool) {
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return }

        let vSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: vSettings)
        vInput.expectsMediaDataInRealTime = true
        if writer.canAdd(vInput) { writer.add(vInput) }

        var aInput: AVAssetWriterInput? = nil
        if includeAudio {
            let aSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 128_000,
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aSettings)
            input.expectsMediaDataInRealTime = true
            if writer.canAdd(input) {
                writer.add(input)
                aInput = input
            }
        }

        writer.startWriting()
        state.width = width
        state.height = height
        state.includeAudio = includeAudio
        state.writer = writer
        state.videoInput = vInput
        state.audioInput = aInput
        state.sessionStarted = false
        state.hasVideoFrame = false
        state.chunkURL = url
        state.isActive = true
    }

    @discardableResult
    nonisolated private func finishWriterSync(_ state: WriterState) -> URL? {
        state.isActive = false
        guard let writer = state.writer else { return nil }
        let url = state.chunkURL
        let hadVideo = state.hasVideoFrame

        state.videoInput?.markAsFinished()
        state.audioInput?.markAsFinished()
        var succeeded = false
        if writer.status == .writing && hadVideo {
            let sem = DispatchSemaphore(value: 0)
            writer.finishWriting { sem.signal() }
            _ = sem.wait(timeout: .now() + 3)
            succeeded = (writer.status == .completed)
        } else {
            writer.cancelWriting()
            if let url { try? FileManager.default.removeItem(at: url) }
        }

        state.writer = nil
        state.videoInput = nil
        state.audioInput = nil
        state.sessionStarted = false
        state.hasVideoFrame = false
        state.chunkURL = nil

        guard succeeded, let url,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              (attrs[.size] as? Int64 ?? 0) > 1024 else {
            if let url { try? FileManager.default.removeItem(at: url) }
            return nil
        }
        return url
    }

    // MARK: - Save Rolling Clip (NVIDIA 1-Click Instant Replay)

    func saveClip() {
        guard !isSaving else { return }
        if !isRecording {
            autoBufferEnabled = true
            startBuffer()
            AudioManager.shared.showHUD(
                icon: "arrow.trianglehead.2.counterclockwise.rotate.90",
                title: tr("Replay activé (-%1$@)", Self.formattedDuration(bufferSeconds)),
                subtitle: tr("Buffer en cours — recliquez pour sauver"),
                level: 1,
                isMuted: false
            )
            return
        }
        isSaving = true
        statusMessage = tr("Export Replay (-%1$@)…", Self.formattedDuration(bufferSeconds))

        Task {
            chunkTimer?.invalidate()
            if let currentURL = await finalizeWriter(replayWriter) {
                completedChunks.append(currentURL)
            }
            let maxChunks = maxChunks
            while completedChunks.count > maxChunks {
                let old = completedChunks.removeFirst()
                try? FileManager.default.removeItem(at: old)
            }
            let urls = completedChunks.filter { FileManager.default.fileExists(atPath: $0.path) }
            let destFolder = clipsFolder
            try? FileManager.default.createDirectory(at: destFolder, withIntermediateDirectories: true)
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let outURL = destFolder.appendingPathComponent("Nook-Clip-\(fmt.string(from: Date())).mp4")

            let ok = await mergeChunks(urls: urls, last: Double(bufferSeconds), to: outURL)
            self.isSaving = false
            if ok {
                self.statusMessage = tr("✓ Replay sauvegardé (-%1$@)", Self.formattedDuration(bufferSeconds))
                self.refreshSavedClips()
                AudioManager.shared.showHUD(
                    icon: "sparkles",
                    title: tr("Replay sauvegardé (-%1$@)", Self.formattedDuration(bufferSeconds)),
                    subtitle: outURL.lastPathComponent,
                    level: 1,
                    isMuted: false
                )
            } else {
                self.statusMessage = tr("❌ Buffer encore vide — attendez 2s.")
                AudioManager.shared.showHUD(
                    icon: "clock",
                    title: tr("Buffer en cours de remplissage"),
                    subtitle: tr("Patientez quelques secondes puis recliquez"),
                    level: 0.5,
                    isMuted: false
                )
            }
            if self.isRecording {
                self.startChunkRotation()
            }
        }
    }

    private func mergeChunks(urls: [URL], last seconds: Double, to outputURL: URL) async -> Bool {
        guard !urls.isEmpty else { return false }
        if urls.count == 1, let single = urls.first {
            try? FileManager.default.removeItem(at: outputURL)
            if (try? FileManager.default.copyItem(at: single, to: outputURL)) != nil {
                return true
            }
        }

        let comp = AVMutableComposition()
        guard let vTrack = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            return false
        }
        var aTrack: AVMutableCompositionTrack? = nil
        var cursor = CMTime.zero

        for u in urls {
            let asset = AVURLAsset(url: u)
            guard let dur = try? await asset.load(.duration), dur.seconds > 0.15,
                  let srcV = try? await asset.loadTracks(withMediaType: .video).first else {
                continue
            }
            let vDur = (try? await srcV.load(.timeRange).duration) ?? dur
            let segDur = CMTimeMinimum(dur, vDur)
            guard segDur.seconds > 0.1 else { continue }
            let range = CMTimeRange(start: .zero, duration: segDur)
            try? vTrack.insertTimeRange(range, of: srcV, at: cursor)

            if let srcA = try? await asset.loadTracks(withMediaType: .audio).first {
                if aTrack == nil {
                    aTrack = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                }
                let aRange = CMTimeRange(start: .zero, duration: segDur)
                try? aTrack?.insertTimeRange(aRange, of: srcA, at: cursor)
            }
            cursor = CMTimeAdd(cursor, segDur)
        }

        guard cursor.seconds > 0.2 else { return false }
        try? FileManager.default.removeItem(at: outputURL)

        for preset in [AVAssetExportPresetPassthrough, AVAssetExportPresetHighestQuality] {
            guard let exporter = AVAssetExportSession(asset: comp, presetName: preset) else { continue }
            if cursor.seconds > seconds {
                let length = CMTime(seconds: seconds, preferredTimescale: 600)
                exporter.timeRange = CMTimeRange(start: CMTimeSubtract(cursor, length), duration: length)
            }
            do {
                try await exporter.export(to: outputURL, as: .mp4)
                return true
            } catch {
                try? FileManager.default.removeItem(at: outputURL)
            }
        }
        return false
    }

    func deleteClip(_ clip: SavedClipItem) {
        try? FileManager.default.removeItem(at: clip.url)
        refreshSavedClips()
    }

    func refreshSavedClips() {
        var collected: [String: SavedClipItem] = [:]
        let targets: [(URL, [String])] = [
            (clipsFolder, ["Nook-Clip-", "Mark-Clip-"]),
            (recordingsFolder, ["Nook-Rec-", "Mark-Rec-"]),
        ]
        for (folder, prefixes) in targets {
            let items = (try? FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: [.creationDateKey, .fileSizeKey]
            )) ?? []
            for u in items where prefixes.contains(where: { u.lastPathComponent.hasPrefix($0) }) && u.pathExtension.lowercased() == "mp4" {
                let key = u.standardizedFileURL.path
                guard collected[key] == nil else { continue }
                let vals = try? u.resourceValues(forKeys: [.creationDateKey, .fileSizeKey])
                let d = vals?.creationDate ?? Date()
                let sz = Int64(vals?.fileSize ?? 0)
                collected[key] = SavedClipItem(url: u, name: u.lastPathComponent, date: d, sizeBytes: sz)
            }
        }
        savedClips = collected.values.sorted { $0.date > $1.date }
    }
}

extension ReplayBufferManager: SCStreamOutput {
    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }
        if replayWriter.isActive {
            writeSample(sampleBuffer, type: type, to: replayWriter)
        }
        if directWriter.isActive {
            writeSample(sampleBuffer, type: type, to: directWriter)
        }
    }

    nonisolated private func writeSample(_ sampleBuffer: CMSampleBuffer, type: SCStreamOutputType, to state: WriterState) {
        guard let writer = state.writer, writer.status == .writing else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        switch type {
        case .screen:
            // ScreenCaptureKit delivers metadata-only status frames when the display is idle;
            // passing a sample buffer without an image buffer fails AVAssetWriter.
            guard CMSampleBufferGetImageBuffer(sampleBuffer) != nil else { return }
            if !state.sessionStarted {
                state.sessionStarted = true
                writer.startSession(atSourceTime: pts)
            }
            if let vIn = state.videoInput, vIn.isReadyForMoreMediaData {
                if vIn.append(sampleBuffer) {
                    state.hasVideoFrame = true
                }
            }
        case .audio:
            guard state.sessionStarted, state.includeAudio else { return }
            if let aIn = state.audioInput, aIn.isReadyForMoreMediaData {
                aIn.append(sampleBuffer)
            }
        default:
            break
        }
    }
}
