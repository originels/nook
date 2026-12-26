import AppKit

/// Starts this process again (Screen Recording only takes effect in a new one): Nook does it once it has quit.
@MainActor
enum AppRelauncher {
    static func relaunch() {
        HubLink.shared.send(.relaunch)
        NSApp.terminate(nil)
    }
}
