import AppKit
@preconcurrency import AVFoundation
import EventKit
import IOKit.ps
import SwiftUI

// MARK: - Nook Calendar & Reminders Manager (EventKit)

struct NotchCalendarEventItem: Identifiable, Equatable {
    let id: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let isReminder: Bool
    let isCompleted: Bool
    let colorHex: String
}

@MainActor
final class NotchCalendarManager: ObservableObject {
    static let shared = NotchCalendarManager()

    @Published var selectedDate: Date = Date() {
        didSet {
            refreshEvents()
        }
    }
    @Published private(set) var events: [NotchCalendarEventItem] = []
    @Published private(set) var eventsAuthorized: Bool = false
    @Published private(set) var remindersAuthorized: Bool = false
    @Published private(set) var eventAuthStatus: EKAuthorizationStatus = .notDetermined
    @Published private(set) var reminderAuthStatus: EKAuthorizationStatus = .notDetermined

    private let store = EKEventStore()
    private var observer: NSObjectProtocol?

    private init() {
        syncAuthStatus()
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: store,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshEvents()
            }
        }
        if eventsAuthorized || remindersAuthorized {
            refreshEvents()
        }
    }

    func syncAuthStatus() {
        eventAuthStatus = EKEventStore.authorizationStatus(for: .event)
        reminderAuthStatus = EKEventStore.authorizationStatus(for: .reminder)
        eventsAuthorized = (eventAuthStatus == .fullAccess)
        remindersAuthorized = (reminderAuthStatus == .fullAccess)
    }

    @discardableResult
    func requestCalendarAccess() async -> Bool {
        syncAuthStatus()
        if eventsAuthorized {
            refreshEvents()
            return true
        }
        let granted: Bool
        if #available(macOS 14.0, *) {
            granted = (try? await store.requestFullAccessToEvents()) ?? false
        } else {
            granted = (try? await store.requestAccess(to: .event)) ?? false
        }
        syncAuthStatus()
        if granted {
            refreshEvents()
        }
        return granted
    }

    @discardableResult
    func requestRemindersAccess() async -> Bool {
        syncAuthStatus()
        if remindersAuthorized {
            refreshEvents()
            return true
        }
        let granted: Bool
        if #available(macOS 14.0, *) {
            granted = (try? await store.requestFullAccessToReminders()) ?? false
        } else {
            granted = (try? await store.requestAccess(to: .reminder)) ?? false
        }
        syncAuthStatus()
        if granted {
            refreshEvents()
        }
        return granted
    }

    func refreshEvents() {
        syncAuthStatus()
        // The Calendrier plugin: removed, nothing is read from the calendars.
        guard PluginRegistry.shared.isInstalled("cal"), eventsAuthorized || remindersAuthorized else {
            events = []
            return
        }

        let day = selectedDate
        let cal = Calendar.current
        let start = cal.startOfDay(for: day)
        guard let end = cal.date(byAdding: .day, value: 1, to: start) else { return }

        var collected: [NotchCalendarEventItem] = []

        if eventsAuthorized {
            let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
            let rawEvents = store.events(matching: predicate)
            for ev in rawEvents {
                let hex = ev.calendar.color.boringHexString
                collected.append(
                    NotchCalendarEventItem(
                        id: "ev:\(ev.eventIdentifier ?? UUID().uuidString):\(ev.startDate.timeIntervalSince1970)",
                        title: ev.title ?? tr("Événement"),
                        startDate: ev.startDate,
                        endDate: ev.endDate,
                        isAllDay: ev.isAllDay,
                        isReminder: false,
                        isCompleted: false,
                        colorHex: hex
                    )
                )
            }
        }

        // « Rappels » is a feature of Calendrier that can be turned off.
        if remindersAuthorized, PluginRegistry.shared.isOn("cal", "reminders") {
            let pred = store.predicateForIncompleteReminders(withDueDateStarting: start, ending: end, calendars: nil)
            let storeRef = self.store
            let prevEvents = collected
            storeRef.fetchReminders(matching: pred) { [weak self] reminders in
                var merged = prevEvents
                for r in reminders ?? [] {
                    let due = r.dueDateComponents.flatMap { Calendar.current.date(from: $0) } ?? start
                    merged.append(
                        NotchCalendarEventItem(
                            id: "rem:\(r.calendarItemIdentifier)",
                            title: r.title ?? tr("Rappel"),
                            startDate: due,
                            endDate: due,
                            isAllDay: false,
                            isReminder: true,
                            isCompleted: r.isCompleted,
                            colorHex: r.calendar.color.boringHexString
                        )
                    )
                }
                merged.sort { a, b in
                    if a.isAllDay != b.isAllDay { return a.isAllDay }
                    return a.startDate < b.startDate
                }
                Task { @MainActor [weak self] in
                    self?.events = merged
                }
            }
            return
        }

        collected.sort { a, b in
            if a.isAllDay != b.isAllDay { return a.isAllDay }
            return a.startDate < b.startDate
        }
        events = collected
    }
}

private extension NSColor {
    var boringHexString: String {
        guard let rgb = usingColorSpace(.sRGB) else { return "#38BDF8" }
        let r = Int((rgb.redComponent * 255).rounded())
        let g = Int((rgb.greenComponent * 255).rounded())
        let b = Int((rgb.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

// MARK: - Nook Camera Mirror Manager (AVFoundation)

private final class NotchCameraSessionBox: @unchecked Sendable {
    let queue = DispatchQueue(label: "io.github.originels.nook.camera", qos: .userInitiated)
    private var session: AVCaptureSession?
    private var activeGeneration: UInt64 = 0

    private static func preferredCamera() -> AVCaptureDevice? {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .continuityCamera, .external],
            mediaType: .video,
            position: .unspecified
        )
        // MacBook built-in cameras often report position == .unspecified, so prefer built-in wide angle first.
        if let builtIn = discovery.devices.first(where: { $0.deviceType == .builtInWideAngleCamera && $0.isConnected && !$0.isSuspended }) {
            return builtIn
        }
        if let first = discovery.devices.first(where: { $0.isConnected && !$0.isSuspended }) {
            return first
        }
        return AVCaptureDevice.default(for: .video)
    }

    func start(generation: UInt64, completion: @escaping @MainActor (AVCaptureSession?, Bool) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.activeGeneration = generation

            let captureSession = self.session ?? AVCaptureSession()
            if captureSession.inputs.isEmpty {
                captureSession.beginConfiguration()
                if captureSession.canSetSessionPreset(.hd1280x720) {
                    captureSession.sessionPreset = .hd1280x720
                } else if captureSession.canSetSessionPreset(.high) {
                    captureSession.sessionPreset = .high
                } else {
                    captureSession.sessionPreset = .medium
                }
                guard let device = Self.preferredCamera(),
                      let input = try? AVCaptureDeviceInput(device: device),
                      captureSession.canAddInput(input) else {
                    captureSession.commitConfiguration()
                    Task { @MainActor in completion(nil, false) }
                    return
                }
                captureSession.addInput(input)
                captureSession.commitConfiguration()
            }

            self.session = captureSession
            if !captureSession.isRunning {
                captureSession.startRunning()
            }

            // If stop/collapse happened while the sensor was warming up, shut it down right away.
            if self.activeGeneration != generation {
                if captureSession.isRunning {
                    captureSession.stopRunning()
                }
                Task { @MainActor in completion(nil, false) }
                return
            }

            let running = captureSession.isRunning
            Task { @MainActor in
                completion(running ? captureSession : nil, running)
            }
        }
    }

    func stop(generation: UInt64, completion: @escaping @MainActor () -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.activeGeneration = generation
            if let s = self.session, s.isRunning {
                s.stopRunning()
            }
            Task { @MainActor in
                completion()
            }
        }
    }
}

@MainActor
final class NotchCameraManager: ObservableObject {
    static let shared = NotchCameraManager()

    @Published var isExpanded: Bool = false
    @Published var isMirrored: Bool = true
    @Published private(set) var isSessionRunning: Bool = false
    @Published private(set) var isStarting: Bool = false
    @Published private(set) var authorizationStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published private(set) var cameraAvailable: Bool = false
    @Published private(set) var session: AVCaptureSession?

    private let sessionBox = NotchCameraSessionBox()
    private var generation: UInt64 = 0

    private init() {
        checkCameraAvailability()
    }

    func checkCameraAvailability() {
        authorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .continuityCamera, .external],
            mediaType: .video,
            position: .unspecified
        )
        cameraAvailable = !discovery.devices.isEmpty || AVCaptureDevice.default(for: .video) != nil
    }

    func toggleMirror() {
        checkCameraAvailability()
        switch authorizationStatus {
        case .authorized:
            if isExpanded {
                collapseIfNeeded()
            } else if cameraAvailable {
                isExpanded = true
                startSession()
            }
        case .notDetermined:
            Task { @MainActor in
                let ok = await requestCameraAccess()
                if ok && self.cameraAvailable {
                    self.isExpanded = true
                    self.startSession()
                }
            }
        case .denied, .restricted:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                NSWorkspace.shared.open(url)
            }
        @unknown default:
            break
        }
    }

    @discardableResult
    func requestCameraAccess() async -> Bool {
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        checkCameraAvailability()
        return granted
    }

    func startSession() {
        // The Caméra miroir plugin: removed, the camera is never turned on.
        guard PluginRegistry.shared.isInstalled("camera") else { return }
        checkCameraAvailability()
        guard authorizationStatus == .authorized, cameraAvailable else { return }
        if isSessionRunning && session != nil { return }
        generation &+= 1
        let gen = generation
        isStarting = true
        sessionBox.start(generation: gen) { [weak self] activeSession, running in
            guard let self, self.generation == gen else { return }
            self.isStarting = false
            self.session = activeSession
            self.isSessionRunning = running
            if !running {
                self.isExpanded = false
            }
        }
    }

    func stopSession() {
        generation &+= 1
        let gen = generation
        isStarting = false
        isSessionRunning = false
        session = nil
        sessionBox.stop(generation: gen) { [weak self] in
            guard let self, self.generation == gen else { return }
            self.isSessionRunning = false
        }
    }

    func collapseIfNeeded() {
        if isExpanded || isSessionRunning || isStarting {
            isExpanded = false
            stopSession()
        }
    }
}

private final class CameraPreviewHostView: NSView {
    nonisolated(unsafe) let previewLayer = AVCaptureVideoPreviewLayer()
    var isMirrored: Bool = true {
        didSet {
            if oldValue != isMirrored { applyMirroring() }
        }
    }
    private nonisolated(unsafe) var sessionObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .duringViewResize
        let root = layer ?? CALayer()
        root.backgroundColor = NSColor.black.cgColor
        root.masksToBounds = true
        self.layer = root
        previewLayer.videoGravity = .resizeAspectFill
        previewLayer.backgroundColor = NSColor.black.cgColor
        syncLayerGeometry()
        root.addSublayer(previewLayer)

        sessionObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.didStartRunningNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let runningSession = note.object as? AVCaptureSession
            MainActor.assumeIsolated {
                guard let self, let runningSession, self.previewLayer.session === runningSession else { return }
                self.applyMirroring()
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let token = sessionObserver {
            NotificationCenter.default.removeObserver(token)
        }
        previewLayer.session = nil
    }

    func attach(session: AVCaptureSession?, mirrored: Bool) {
        isMirrored = mirrored
        if previewLayer.session !== session {
            previewLayer.session = session
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
        applyMirroring()
        // Re-apply once CoreMediaIO connects the preview connection asynchronously after session attach.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.applyMirroring()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.40) { [weak self] in
            self?.applyMirroring()
        }
    }

    override func layout() {
        super.layout()
        syncLayerGeometry()
        applyMirroring()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        syncLayerGeometry()
    }

    private func syncLayerGeometry() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Set bounds + position (not frame) because previewLayer may carry a mirror transform.
        previewLayer.bounds = bounds
        previewLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    func applyMirroring() {
        previewLayer.videoGravity = .resizeAspectFill
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let conn = previewLayer.connection, conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = isMirrored
            previewLayer.setAffineTransform(.identity)
        } else {
            previewLayer.setAffineTransform(isMirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity)
        }
        CATransaction.commit()
    }
}

struct NotchCameraPreviewLayerView: NSViewRepresentable {
    let session: AVCaptureSession
    let isMirrored: Bool

    func makeNSView(context: Context) -> NSView {
        let host = CameraPreviewHostView(frame: .zero)
        host.attach(session: session, mirrored: isMirrored)
        return host
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let host = nsView as? CameraPreviewHostView else { return }
        host.attach(session: session, mirrored: isMirrored)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
        (nsView as? CameraPreviewHostView)?.previewLayer.session = nil
    }
}

struct NotchCameraMirrorCard: View {
    @ObservedObject private var camera = NotchCameraManager.shared
    @State private var isHovered: Bool = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let session = camera.session, camera.isSessionRunning {
                NotchCameraPreviewLayerView(session: session, isMirrored: camera.isMirrored)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Color(white: 0.06)
                VStack(spacing: 5) {
                    if camera.isStarting {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    } else {
                        Image(systemName: "web.camera")
                            .font(.system(size: 18))
                            .foregroundColor(.secondary)
                    }
                    Text(camera.isStarting ? tr("Caméra…") : tr("Miroir"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if isHovered && camera.isSessionRunning {
                HStack(spacing: 4) {
                    Button {
                        camera.isMirrored.toggle()
                    } label: {
                        Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(camera.isMirrored ? .white : Color(hex: "#9CA3AF"))
                            .frame(width: 22, height: 22)
                            .background(Color.black.opacity(0.68))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(camera.isMirrored ? tr("Miroir activé (clic : vue normale)") : tr("Vue normale (clic : mode miroir)"))

                    Button {
                        camera.collapseIfNeeded()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 22, height: 22)
                            .background(Color.black.opacity(0.68))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(tr("Fermer le miroir"))
                }
                .padding(6)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
        .help(tr("Miroir caméra"))
    }
}

// MARK: - Nook Battery Monitor (IOKit)

@MainActor
final class NotchBatteryMonitor: ObservableObject {
    static let shared = NotchBatteryMonitor()

    @Published private(set) var hasBattery: Bool = false
    @Published private(set) var level: Int = 100
    @Published private(set) var isCharging: Bool = false
    @Published private(set) var isPluggedIn: Bool = false
    @Published private(set) var isLowBattery: Bool = false
    @Published private(set) var lowBatteryAlertVisible: Bool = false
    /// The battery takes the right of the closed notch for a moment, now and then, while it is low.
    @Published private(set) var iconVisible: Bool = false
    private var lastIcon = Date.distantPast

    private var timer: Timer?
    private var alertDismissWork: DispatchWorkItem?
    private var lastAlertThreshold: Int?

    private init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
        if let timer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func refresh() {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
              !list.isEmpty else {
            hasBattery = false
            isLowBattery = false
            return
        }

        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            hasBattery = true
            let cur = desc[kIOPSCurrentCapacityKey] as? Int ?? 100
            let maxCap = max(1, desc[kIOPSMaxCapacityKey] as? Int ?? 100)
            let newLevel = min(100, max(0, Int((Double(cur) / Double(maxCap) * 100.0).rounded())))
            let charging = desc[kIOPSIsChargingKey] as? Bool ?? false
            let sourceState = desc[kIOPSPowerSourceStateKey] as? String ?? ""
            let plugged = sourceState == kIOPSACPowerValue

            level = newLevel
            isCharging = charging
            isPluggedIn = plugged

            let lowNow = !charging && !plugged && newLevel <= 20
            isLowBattery = lowNow
            blinkIcon(lowNow)

            if charging || plugged || newLevel > 22 {
                lastAlertThreshold = nil
                if lowBatteryAlertVisible {
                    alertDismissWork?.cancel()
                    lowBatteryAlertVisible = false
                }
            } else if lowNow {
                let threshold: Int? = newLevel <= 5 ? 5 : (newLevel <= 10 ? 10 : 20)
                if let threshold, threshold != lastAlertThreshold && (lastAlertThreshold == nil || threshold < lastAlertThreshold!) {
                    lastAlertThreshold = threshold
                    triggerLowBatteryAlert()
                }
            }
            return
        }
        hasBattery = false
        isLowBattery = false
    }

    /// Every 30 seconds, for 5 seconds.
    private func blinkIcon(_ low: Bool) {
        guard low else {
            if iconVisible { iconVisible = false }
            lastIcon = .distantPast
            return
        }
        guard Date.now.timeIntervalSince(lastIcon) > 28 else { return }
        lastIcon = .now
        iconVisible = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            self?.iconVisible = false
        }
    }

    func dismissLowBatteryAlert() {
        alertDismissWork?.cancel()
        alertDismissWork = nil
        lowBatteryAlertVisible = false
    }

    private func triggerLowBatteryAlert() {
        alertDismissWork?.cancel()
        lowBatteryAlertVisible = true
        SoundEngine.shared.play("tick")
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                self?.lowBatteryAlertVisible = false
            }
        }
        alertDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.0, execute: work)
    }
}

/// iPhone Dynamic Island-inspired low-battery alert pill shown in red when <= 20%
struct NotchLowBatteryDynamicAlertView: View {
    @ObservedObject private var battery = NotchBatteryMonitor.shared

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: battery.level <= 10 ? "battery.0" : "battery.25")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(Color(hex: "#FF453A"))

            Text(tr("Batterie faible"))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(.white)

            Spacer(minLength: 6)

            Text("\(battery.level) %")
                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                .foregroundColor(Color(hex: "#FF453A"))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color(hex: "#FF453A").opacity(0.18))
                .clipShape(Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(width: 248)
        .background(Color.black.opacity(0.96))
        .overlay(
            Capsule()
                .strokeBorder(Color(hex: "#FF453A").opacity(0.55), lineWidth: 1)
        )
        .clipShape(Capsule())
        .shadow(color: Color(hex: "#FF453A").opacity(0.28), radius: 10, y: 3)
    }
}
