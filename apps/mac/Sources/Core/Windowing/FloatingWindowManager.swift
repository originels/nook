import AppKit
import SwiftUI

@MainActor
final class FloatingWindowManager: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = FloatingWindowManager()

    @Published private(set) var openViews: Set<IslandView> = []
    @Published private(set) var pinnedOnTop: Set<IslandView> = []

    private var windows: [IslandView: NSWindow] = [:]

    static let popoutableViews: [IslandView] = [
        .clipboard, .keepass, .prompt, .audioMixer
    ]

    private override init() {
        super.init()
    }

    func isPoppedOut(_ view: IslandView) -> Bool {
        openViews.contains(view)
    }

    func isAlwaysOnTop(_ view: IslandView) -> Bool {
        pinnedOnTop.contains(view)
    }

    func togglePopout(for view: IslandView) {
        if let existing = windows[view], existing.isVisible {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        openPopout(for: view)
    }

    func openPopout(for view: IslandView) {
        guard Self.popoutableViews.contains(view) else {
            #if !APPSTORE
            FlowHubController.shared.show()
            #endif
            return
        }
        let target = view
        if let existing = windows[target] {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let size = defaultSize(for: target)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Nook — \(target.displayTitle)"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        window.minSize = NSSize(width: 340, height: 240)
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.sharingType = ScreenShareManager.shared.effectiveSharingType
        window.delegate = self

        let host = NSHostingView(
            rootView: FloatingToolHostView(view: target, state: AppState.shared).liveLanguage()
        )
        window.contentView = host

        if !window.setFrameAutosaveName("mark.floating.\(target.rawValue)") {
            window.center()
        } else if window.frame.origin == .zero {
            window.center()
        }

        windows[target] = window
        openViews.insert(target)
        pinnedOnTop.insert(target)

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func toggleAlwaysOnTop(for view: IslandView) {
        guard let win = windows[view] else { return }
        if pinnedOnTop.contains(view) {
            pinnedOnTop.remove(view)
            win.level = .normal
        } else {
            pinnedOnTop.insert(view)
            win.level = .floating
        }
    }

    func dockBackToIsland(_ view: IslandView) {
        if let win = windows[view] {
            win.close()
        }
        AppState.shared.view = view
        NotificationCenter.default.post(name: .hookExpand, object: view)
    }

    func closeAll() {
        for (_, win) in windows {
            win.close()
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow,
              let match = windows.first(where: { $0.value === closed })?.key else { return }
        windows.removeValue(forKey: match)
        openViews.remove(match)
        pinnedOnTop.remove(match)
    }

    private func defaultSize(for view: IslandView) -> NSSize {
        switch view {
        case .keepass:
            return NSSize(width: 860, height: 580)
        case .clipboard, .activity:
            return NSSize(width: 440, height: 400)
        case .notes, .audioMixer, .audioDevices:
            return NSSize(width: 520, height: 420)
        case .audioEQ, .systemOverview, .menuGrid:
            return NSSize(width: 540, height: 380)
        case .prompt:
            return NSSize(width: 480, height: 420)
        case .overview:
            return NSSize(width: 640, height: 240)
        default:
            return NSSize(width: 460, height: 360)
        }
    }
}

private struct FloatingToolHostView: View {
    let view: IslandView
    @ObservedObject var state: AppState
    @ObservedObject private var floating = FloatingWindowManager.shared

    private var onTop: Bool {
        floating.isAlwaysOnTop(view)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Spacer().frame(width: 56) // room for macOS traffic lights

                Image(systemName: view.systemIcon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))
                Text(view.displayTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)

                Spacer()

                Button(action: { floating.toggleAlwaysOnTop(for: view) }) {
                    Image(systemName: onTop ? "pin.fill" : "pin")
                        .font(.system(size: 11))
                        .foregroundColor(onTop ? Color.accentColor : .secondary)
                        .frame(width: 24, height: 20)
                        .background(Color.white.opacity(onTop ? 0.14 : 0.06))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(onTop ? tr("Désactiver toujours au-dessus") : tr("Garder toujours au-dessus"))

                Button(action: { floating.dockBackToIsland(view) }) {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .frame(width: 24, height: 20)
                        .background(Color.white.opacity(0.06))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(tr("Ramener dans l'encoche"))
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Color.black.opacity(0.45))

            Divider().opacity(0.2)

            IslandViewContent(view: view, state: state)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(8)
        }
        .background(Color(hex: "#0A0B0D"))
        .foregroundColor(Color(hex: "#F5F6F8"))
    }
}
