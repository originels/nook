import AppKit
import CoreGraphics
import Foundation

// MARK: - Screen Share & Privacy Shield Manager
// Detects active screen sharing / mirroring / capture on macOS,
// immediately cloaks Mark's windows (`sharingType = .none` so only you see Mark),
// and prompts in the Notch whether to keep Mark hidden or share it cleanly.

@MainActor
final class ScreenShareManager: ObservableObject {
    static let shared = ScreenShareManager()

    @Published private(set) var isScreenShared: Bool = false
    @Published private(set) var activeSourceLabel: String = ""
    @Published var shareNotchVisible: Bool = false {
        didSet { applyPrivacyToAllWindows() }
    }
    @Published var showPrivacyPrompt: Bool = false
    @Published var alwaysHideDuringCapture: Bool = UserDefaults.standard.bool(forKey: "notch-always-hide-capture") {
        didSet {
            UserDefaults.standard.set(alwaysHideDuringCapture, forKey: "notch-always-hide-capture")
            applyPrivacyToAllWindows()
        }
    }

    var effectiveSharingType: NSWindow.SharingType {
        if alwaysHideDuringCapture {
            return .none
        }
        if isScreenShared {
            return shareNotchVisible ? .readOnly : .none
        }
        return .readOnly
    }

    private var pollTimer: Timer?
    private var launchObserver: Any?
    private var termObserver: Any?

    private init() {
        startMonitoring()
    }

    func startMonitoring() {
        guard pollTimer == nil else { return }

        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.evaluateScreenShare()
            }
        }
        if let pollTimer {
            RunLoop.main.add(pollTimer, forMode: .common)
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        launchObserver = wsCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 350_000_000)
                self?.evaluateScreenShare()
            }
        }
        termObserver = wsCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.evaluateScreenShare()
            }
        }

        evaluateScreenShare()
    }

    // MARK: - User Decisions

    func chooseHidden() {
        shareNotchVisible = false
        showPrivacyPrompt = false
        applyPrivacyToAllWindows()
        NotificationCenter.default.post(name: .notchScreenSharePromptEnd, object: nil)
    }

    func chooseShared() {
        alwaysHideDuringCapture = false
        shareNotchVisible = true
        showPrivacyPrompt = false
        applyPrivacyToAllWindows()
        NotificationCenter.default.post(name: .notchScreenSharePromptEnd, object: nil)
    }

    func togglePrivacyMode() {
        if alwaysHideDuringCapture {
            alwaysHideDuringCapture = false
            if isScreenShared {
                shareNotchVisible = true
            }
        } else if isScreenShared {
            shareNotchVisible.toggle()
        } else {
            alwaysHideDuringCapture = true
        }
        showPrivacyPrompt = false
        applyPrivacyToAllWindows()
    }

    func dismissPrompt() {
        showPrivacyPrompt = false
        NotificationCenter.default.post(name: .notchScreenSharePromptEnd, object: nil)
    }

    // MARK: - Window Cloak Application

    func applyPrivacyToAllWindows() {
        let targetType = effectiveSharingType
        for window in NSApp.windows {
            let className = String(describing: type(of: window))
            if className.contains("StatusBar") || className.contains("PopupMenu") {
                continue
            }
            if window.sharingType != targetType {
                window.sharingType = targetType
            }
        }
    }

    // MARK: - Detection Engine

    func evaluateScreenShare() {
        let (detected, source) = detectActiveCaptureSource()

        if detected && !isScreenShared {
            isScreenShared = true
            activeSourceLabel = source
            shareNotchVisible = false
            applyPrivacyToAllWindows()

            if !alwaysHideDuringCapture {
                showPrivacyPrompt = true
                NotificationCenter.default.post(name: .notchScreenSharePrompt, object: nil)
            }
        } else if detected && isScreenShared {
            if activeSourceLabel != source && !source.isEmpty {
                activeSourceLabel = source
            }
            applyPrivacyToAllWindows()
        } else if !detected && isScreenShared {
            isScreenShared = false
            activeSourceLabel = ""
            shareNotchVisible = false
            showPrivacyPrompt = false
            applyPrivacyToAllWindows()
            NotificationCenter.default.post(name: .notchScreenSharePromptEnd, object: nil)
        } else {
            applyPrivacyToAllWindows()
        }
    }

    /// The apps already looked at: asking macOS for every name each time was most of this check.
    /// By object, which macOS keeps as long as the app runs: even comparing two of them is slow.
    private var checkedApps: [ObjectIdentifier: (app: NSRunningApplication, source: String?)] = [:]

    private func sharingHelper() -> String? {
        var now: [ObjectIdentifier: (app: NSRunningApplication, source: String?)] = [:]
        var found: String? = nil
        for app in NSWorkspace.shared.runningApplications {
            let source: String?
            if let known = checkedApps[ObjectIdentifier(app)] {
                source = known.source
            } else {
                let name = app.localizedName ?? "", bundle = app.bundleIdentifier ?? ""
                if bundle == "us.zoom.CptHost" || name == "CptHost" {
                    source = tr("Zoom (Partage d'écran)")
                } else if bundle == "com.apple.ScreenSharingViewService" || name == "ScreenSharingViewService" || name == "ScreenSharingAgent" {
                    source = tr("Partage d'écran macOS")
                } else {
                    source = nil
                }
                if name.isEmpty && bundle.isEmpty { continue }   // still starting: asked again next time
            }
            now[ObjectIdentifier(app)] = (app, source)
            if found == nil { found = source }
        }
        checkedApps = now
        return found
    }

    private func detectActiveCaptureSource() -> (Bool, String) {
        // 1. Hardware/AirPlay display mirroring
        if CGDisplayIsInMirrorSet(CGMainDisplayID()) != 0 {
            return (true, tr("Recopie vidéo / AirPlay"))
        }

        // 2. Explicit screen-share helper processes spawned only while actively sharing
        if let source = sharingHelper() { return (true, source) }

        // 3. On-screen sharing HUDs, Control Center capture pills, and browser share bars
        // Only inspect window titles once Screen Capture or Accessibility consent exists.
        guard CGPreflightScreenCaptureAccess() || AXIsProcessTrusted() else {
            return (false, "")
        }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return (false, "")
        }

        for info in list {
            let owner = (info[kCGWindowOwnerName as String] as? String) ?? ""
            let title = (info[kCGWindowName as String] as? String) ?? ""
            let ownerLow = owner.lowercased()
            let titleLow = title.lowercased()

            // Exclude Nook / Mark and system screenshot overlay
            if ownerLow == "nook" || ownerLow == "mark" { continue }

            // macOS Control Center / System Screen Capture & Sharing indicators
            if ownerLow.contains("control center") || ownerLow.contains("centre de contrôle") || ownerLow == "uikitsystem" || ownerLow == "window server" {
                let ccIndicators = [
                    "screen sharing", "partage d'écran", "partage d’écran",
                    "screen recording", "enregistrement", "capture d'écran",
                    "screen mirroring", "recopie", "en train de partager",
                    "is sharing", "is observing", "observe votre écran"
                ]
                if ccIndicators.contains(where: { titleLow.contains($0) }) {
                    return (true, tr("Partage / Capture macOS"))
                }
            }

            // Browser WebRTC screen share floating bars (Chrome Meet/Discord/Teams Web, Brave, Arc, Firefox, Safari)
            if ["google chrome", "brave browser", "arc", "microsoft edge", "firefox", "safari"].contains(where: { ownerLow.contains($0) }) {
                let browserBars = [
                    "is sharing your screen", "partage votre écran",
                    "is sharing a window", "partage une fenêtre",
                    "is sharing a tab", "partage un onglet"
                ]
                if browserBars.contains(where: { titleLow.contains($0) }) {
                    return (true, tr("%1$@ (Partage)", owner))
                }
            }

            // Zoom active floating share control bar
            if ownerLow.contains("zoom") && (titleLow.contains("screen sharing") || titleLow.contains("partage") || titleLow.contains("floating")) {
                return (true, "Zoom")
            }

            // Microsoft Teams screen share indicator
            if (ownerLow.contains("teams") || ownerLow.contains("msteams")) && (titleLow.contains("sharing") || titleLow.contains("partage")) {
                return (true, "Microsoft Teams")
            }

            // Discord stream overlay / Go Live mini-window
            if ownerLow == "discord" && (titleLow.contains("stream") || titleLow.contains("partage") || titleLow.contains("screen")) {
                return (true, "Discord")
            }

            // QuickTime / Apple native screen recording control bar
            if ownerLow == "quicktime player" && (titleLow.contains("enregistrement") || titleLow.contains("screen recording")) {
                return (true, "QuickTime")
            }

            // macOS screenshot / recording HUD when actively presenting bar
            if ownerLow == "screencaptureui" {
                if let bounds = info[kCGWindowBounds as String] as? [String: Any],
                   let height = bounds["Height"] as? CGFloat,
                   let width = bounds["Width"] as? CGFloat,
                   width > 80 && height > 24 {
                    return (true, tr("Capture / Enregistrement écran"))
                }
            }
        }

        return (false, "")
    }
}
