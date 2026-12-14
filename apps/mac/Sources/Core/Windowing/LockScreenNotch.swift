#if !APPSTORE
import AppKit
import SwiftUI

/// The closed notch, kept on screen while the Mac is locked.
///
/// macOS hides every app's window behind the lock screen. Only a window placed in a "space" above
/// it stays in sight, which takes private calls: looked up by name, so that a macOS without them
/// simply shows nothing. The window is a separate one, made when the Mac locks and closed when it
/// unlocks, and it takes no click: nothing can be opened from the lock screen.
@MainActor
final class LockScreenNotch {
    static let shared = LockScreenNotch()

    private var panel: NSPanel?
    private var space: Int32 = 0
    private lazy var calls = Calls()

    func start() {
        let locked = DistributedNotificationCenter.default()
        locked.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LockScreenNotch.shared.show() }
        }
        locked.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LockScreenNotch.shared.hide() }
        }
        // Nothing is drawn while the screen is off.
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LockScreenNotch.shared.hide() }
        }
        workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if FaceUnlockManager.screenIsLocked() { LockScreenNotch.shared.show() } }
        }
    }

    private func show() {
        let state = AppState.shared
        guard panel == nil, NotchLayout.shared.showWhenLocked, !state.islandPlacement.isCorner, let calls else { return }
        let screen = IslandWindowController.islandScreen().frame
        let notch = IslandWindowController.screenGeometry(for: IslandWindowController.islandScreen())
        let size = CGSize(width: notch.width + 170, height: notch.height)
        let panel = NSPanel(contentRect: CGRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height,
                                                width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: LockedNotchView(state: state).preferredColorScheme(.dark))
        panel.orderFrontRegardless()
        if space == 0 { space = calls.makeSpace() }
        guard space != 0, calls.move(window: panel.windowNumber, to: space) else {
            NSLog("[Nook] encoche sur l'écran verrouillé : refusé par macOS")
            panel.close()
            return
        }
        self.panel = panel
    }

    private func hide() {
        panel?.close()
        panel = nil
    }

    // MARK: Private calls

    private struct Calls {
        private typealias Connection = @convention(c) () -> Int32
        private typealias Create = @convention(c) (Int32, Int32, Int32) -> Int32
        private typealias SetLevel = @convention(c) (Int32, Int32, Int32) -> Int32
        private typealias Show = @convention(c) (Int32, CFArray) -> Int32
        private typealias Move = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32

        /// Above the lock screen, where macOS puts its own notifications while locked.
        private static let aboveLockScreen: Int32 = 400

        private let connection: Int32
        private let create: Create, setLevel: SetLevel, show: Show, move: Move

        init?() {
            guard let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW) else { return nil }
            func find<T>(_ name: String, _ type: T.Type) -> T? { dlsym(lib, name).map { unsafeBitCast($0, to: type) } }
            guard let main = find("SLSMainConnectionID", Connection.self),
                  let create = find("SLSSpaceCreate", Create.self),
                  let setLevel = find("SLSSpaceSetAbsoluteLevel", SetLevel.self),
                  let show = find("SLSShowSpaces", Show.self),
                  let move = find("SLSSpaceAddWindowsAndRemoveFromSpaces", Move.self) else { return nil }
            connection = main()
            (self.create, self.setLevel, self.show, self.move) = (create, setLevel, show, move)
        }

        func makeSpace() -> Int32 {
            let space = create(connection, 1, 0)
            guard space != 0 else { return 0 }
            _ = setLevel(connection, space, Self.aboveLockScreen)
            _ = show(connection, [space] as CFArray)
            return space
        }

        func move(window: Int, to space: Int32) -> Bool {
            move(connection, space, [window] as CFArray, 7) == 0
        }
    }
}

/// The closed notch while locked: Mark or the music, and the padlock.
private struct LockedNotchView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var media = NotchMediaCenter.shared
    @ObservedObject private var battery = NotchBatteryMonitor.shared

    var body: some View {
        // The Mac's own notch, even when Nook's is elsewhere.
        let notch = IslandWindowController.screenGeometry(for: IslandWindowController.islandScreen())
        let width = ClosedNotchDisplayMode.closedWidth(physicalNotchWidth: notch.width, height: notch.height)
        NookClosedNotchView(state: state, width: width, height: notch.height, physicalNotchWidth: notch.width, locked: true)
            .frame(width: width, height: notch.height)
            .background(Color.black)
            .clipShape(notch.hasNotch
                ? AnyShape(NookNotchShape(topCornerRadius: IslandConst.closedTopCorner, bottomCornerRadius: IslandConst.roundedCorner))
                : AnyShape(RoundedRectangle(cornerRadius: max(14, notch.height / 2), style: .continuous)))
            .foregroundColor(Color(hex: "#F5F6F8"))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
#endif
