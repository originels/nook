import SwiftUI
import AppKit

@main
struct NookApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    /// The menus at the top of the screen are written again when the language changes.
    @ObservedObject private var language = LiveLanguage.shared

    var body: some Scene {
        Settings {
            EmptyView()
        }
        #if !APPSTORE
        .commands {
            let _ = language.epoch
            // ⌘, and Nook → Settings… open the Hub settings window.
            CommandGroup(replacing: .appSettings) {
                Button(NSLocalizedString("Settings…", comment: "")) {
                    delegate.openSettings()
                }
                .keyboardShortcut(",")
            }
            // ⌘Q closes the Hub and takes Nook out of the Dock; the notch keeps running.
            CommandGroup(replacing: .appTermination) {
                Button(tr("Fermer le Hub")) { FlowHubController.shared.hide() }
                    .keyboardShortcut("q")
                Button(tr("Quitter Nook")) { NSApp.terminate(nil) }
                    .keyboardShortcut("q", modifiers: [.command, .option])
            }
        }
        #endif
    }
}
