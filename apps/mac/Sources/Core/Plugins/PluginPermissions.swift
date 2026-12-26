import AppKit
import AuthenticationServices
import AVFoundation
import CoreBluetooth
import CoreGraphics
import CoreLocation
import EventKit
import UserNotifications

/// Where a permission stands. Reading it never shows a macOS prompt.
enum PluginPermissionStatus: String {
    case granted
    case denied
    case notAsked
    /// macOS gives no way to check it without asking (system audio, an app that isn't running):
    /// the feature may run and macOS asks on first use.
    case unknown

    /// A feature can be on with this status.
    var allowsFeature: Bool { self == .granted || self == .unknown }
}

/// Reads the status of every plugin permission, without ever asking.
@MainActor
enum PluginPermissions {
    /// Values that need an async read, refreshed by `refreshAsync()`.
    private static var notifications: PluginPermissionStatus = .unknown
    private static var passwordProvider: PluginPermissionStatus = .unknown
    private static var automation: [PluginPermission: PluginPermissionStatus] = [:]

    static func status(_ permission: PluginPermission) -> PluginPermissionStatus {
        switch permission {
        case .screenRecording:
            return CGPreflightScreenCaptureAccess() ? .granted : .notAsked
        case .microphone:
            return av(AVCaptureDevice.authorizationStatus(for: .audio))
        case .camera:
            return av(AVCaptureDevice.authorizationStatus(for: .video))
        case .systemAudio:
            return .unknown
        case .bluetooth:
            switch CBManager.authorization {
            case .allowedAlways: return .granted
            case .notDetermined: return .notAsked
            default: return .denied
            }
        case .notifications:
            return notifications
        case .keychain:
            return .granted
        case .passwordProvider:
            return passwordProvider
        case .automationMusic, .automationSpotify:
            return automation[permission] ?? .unknown
        case .calendars:
            return ek(EKEventStore.authorizationStatus(for: .event))
        case .reminders:
            return ek(EKEventStore.authorizationStatus(for: .reminder))
        case .location:
            switch CLLocationManager().authorizationStatus {
            case .authorizedAlways, .authorized: return .granted
            case .notDetermined: return .notAsked
            default: return .denied
            }
        case .fullDiskAccess:
            // No way to ask: a protected file can be read or not.
            return FocusReader.canRead ? .granted : .notAsked
        }
    }

    /// Reads the statuses macOS only gives asynchronously.
    static func refreshAsync() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: notifications = .granted
        case .notDetermined: notifications = .notAsked
        default: notifications = .denied
        }
        let state = await ASCredentialIdentityStore.shared.state()
        passwordProvider = state.isEnabled ? .granted : .notAsked
        let music = await automationStatus("com.apple.Music")
        let spotify = await automationStatus("com.spotify.client")
        automation[.automationMusic] = music
        automation[.automationSpotify] = spotify
    }

    private static func av(_ s: AVAuthorizationStatus) -> PluginPermissionStatus {
        switch s {
        case .authorized: return .granted
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    private static func ek(_ s: EKAuthorizationStatus) -> PluginPermissionStatus {
        switch s {
        case .fullAccess: return .granted
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    /// Apple Events permission for an app, without the prompt. Off the main thread:
    /// macOS can take a moment to answer.
    private static func automationStatus(_ bundleID: String) async -> PluginPermissionStatus {
        await Task.detached(priority: .utility) { () -> PluginPermissionStatus in
            var target = AEAddressDesc()
            let id = Array(bundleID.utf8)
            let made = id.withUnsafeBufferPointer {
                AECreateDesc(DescType(typeApplicationBundleID), $0.baseAddress, $0.count, &target)
            }
            guard made == noErr else { return .unknown }
            defer { AEDisposeDesc(&target) }
            let err = AEDeterminePermissionToAutomateTarget(&target, AEEventClass(typeWildCard),
                                                            AEEventID(typeWildCard), false)
            switch Int(err) {
            case Int(noErr): return .granted
            case -1743: return .denied        // errAEEventNotPermitted
            case -1744: return .notAsked      // errAEEventWouldRequireUserConsent
            default: return .unknown          // the app isn't running or isn't installed
            }
        }.value
    }
}

extension PluginPermissions {
    /// « Autoriser… »: shows macOS's own prompt when it was never asked, otherwise opens the
    /// right pane of Réglages Système. Only ever called from a click of the user.
    static func request(_ permission: PluginPermission) async {
        if status(permission) == .notAsked {
            switch permission {
            case .screenRecording:
                _ = CGRequestScreenCaptureAccess()
                return
            case .microphone:
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                return
            case .camera:
                _ = await AVCaptureDevice.requestAccess(for: .video)
                return
            case .calendars:
                _ = try? await EKEventStore().requestFullAccessToEvents()
                return
            case .reminders:
                _ = try? await EKEventStore().requestFullAccessToReminders()
                return
            case .notifications:
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                await refreshAsync()
                return
            default:
                break
            }
        }
        openSettings(permission)
    }

    static func openSettings(_ permission: PluginPermission) {
        let pane: String
        switch permission {
        case .screenRecording:   pane = "com.apple.preference.security?Privacy_ScreenCapture"
        case .microphone:        pane = "com.apple.preference.security?Privacy_Microphone"
        case .camera:            pane = "com.apple.preference.security?Privacy_Camera"
        case .systemAudio:       pane = "com.apple.preference.security?Privacy_AudioCapture"
        case .bluetooth:         pane = "com.apple.preference.security?Privacy_Bluetooth"
        case .notifications:     pane = "com.apple.preference.notifications"
        case .keychain:          return
        case .passwordProvider:  pane = "com.apple.Passwords-Settings.extension"
        case .automationMusic, .automationSpotify:
                                 pane = "com.apple.preference.security?Privacy_Automation"
        case .calendars:         pane = "com.apple.preference.security?Privacy_Calendars"
        case .reminders:         pane = "com.apple.preference.security?Privacy_Reminders"
        case .location:          pane = "com.apple.preference.security?Privacy_LocationServices"
        case .fullDiskAccess:    pane = "com.apple.preference.security?Privacy_AllFiles"
        }
        if let url = URL(string: "x-apple.systempreferences:" + pane) {
            NSWorkspace.shared.open(url)
        }
    }
}
