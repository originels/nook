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
        guard eventsAuthorized || remindersAuthorized else {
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
                        title: ev.title ?? "Événement",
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

        if remindersAuthorized {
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
                            title: r.title ?? "Rappel",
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

    func start(completion: @escaping @MainActor (AVCaptureVideoPreviewLayer?, Bool) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let captureSession = self.session ?? AVCaptureSession()
            if !captureSession.isRunning {
                captureSession.beginConfiguration()
                captureSession.sessionPreset = .medium
                if captureSession.inputs.isEmpty {
                    let discovery = AVCaptureDevice.DiscoverySession(
                        deviceTypes: [.builtInWideAngleCamera, .continuityCamera, .external],
                        mediaType: .video,
                        position: .front
                    )
                    let fallback = AVCaptureDevice.default(for: .video)
                    guard let device = discovery.devices.first ?? fallback,
                          let input = try? AVCaptureDeviceInput(device: device),
                          captureSession.canAddInput(input) else {
                        captureSession.commitConfiguration()
                        Task { @MainActor in completion(nil, false) }
                        return
                    }
                    captureSession.addInput(input)
                }
                captureSession.commitConfiguration()
                captureSession.startRunning()
            }
            self.session = captureSession
            let layer = AVCaptureVideoPreviewLayer(session: captureSession)
            layer.videoGravity = .resizeAspectFill
            let running = captureSession.isRunning
            Task { @MainActor in
                completion(layer, running)
            }
        }
    }

    func stop(completion: @escaping @MainActor () -> Void) {
        queue.async { [weak self] in
            self?.session?.stopRunning()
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
    @Published private(set) var isSessionRunning: Bool = false
    @Published private(set) var authorizationStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @Published private(set) var cameraAvailable: Bool = false
    @Published private(set) var previewLayer: AVCaptureVideoPreviewLayer?

    private let sessionBox = NotchCameraSessionBox()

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
        cameraAvailable = !discovery.devices.isEmpty
    }

    func toggleMirror() {
        checkCameraAvailability()
        switch authorizationStatus {
        case .authorized:
            if isExpanded && isSessionRunning {
                stopSession()
                isExpanded = false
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
        checkCameraAvailability()
        guard authorizationStatus == .authorized, cameraAvailable else { return }
        sessionBox.start { [weak self] layer, running in
            guard let self else { return }
            if let layer { self.previewLayer = layer }
            self.isSessionRunning = running
        }
    }

    func stopSession() {
        sessionBox.stop { [weak self] in
            self?.isSessionRunning = false
        }
    }

    func collapseIfNeeded() {
        if isExpanded || isSessionRunning {
            isExpanded = false
            stopSession()
        }
    }
}

struct NotchCameraPreviewLayerView: NSViewRepresentable {
    let previewLayer: AVCaptureVideoPreviewLayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        previewLayer.frame = view.bounds
        view.layer?.addSublayer(previewLayer)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        previewLayer.frame = nsView.bounds
        CATransaction.commit()
    }
}

struct NotchCameraMirrorCard: View {
    @ObservedObject private var camera = NotchCameraManager.shared

    var body: some View {
        ZStack {
            if let layer = camera.previewLayer, camera.isSessionRunning {
                NotchCameraPreviewLayerView(previewLayer: layer)
                    .scaleEffect(x: -1, y: 1)
            } else {
                Color(white: 0.08)
                VStack(spacing: 4) {
                    Image(systemName: "web.camera")
                        .font(.system(size: 20))
                        .foregroundColor(.secondary)
                    Text("Miroir")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8)
        )
        .onTapGesture {
            camera.toggleMirror()
        }
        .help("Miroir caméra (clic pour masquer)")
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

            Text("Batterie faible")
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
