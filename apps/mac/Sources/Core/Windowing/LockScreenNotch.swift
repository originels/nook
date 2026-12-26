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
    /// Where the unlock animation is.
    private let motion = LockNotchMotion()
    private var unlockWork: [DispatchWorkItem] = []
    private lazy var calls = Calls()

    func start() {
        let locked = DistributedNotificationCenter.default()
        locked.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LockScreenNotch.shared.show() }
        }
        locked.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LockScreenNotch.shared.unlock() }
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
        // locked again in the middle of the unlock animation: the padlock closes back
        if let panel {
            cancelUnlock()
            panel.alphaValue = 1
            withAnimation(.smooth(duration: 0.3)) { motion.phase = .locked }
            return
        }
        motion.phase = .locked
        let state = AppState.shared
        guard NotchLayout.shared.showWhenLocked, !state.islandPlacement.isCorner, let calls else { return }
        let screen = IslandWindowController.islandScreen().frame
        let notch = IslandWindowController.screenGeometry(for: IslandWindowController.islandScreen())
        let gap = notch.hasNotch ? 0 : IslandScreenGeometry.islandGap
        let size = CGSize(width: notch.width + 170, height: notch.height + gap)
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
        panel.contentView = NSHostingView(rootView: LockedNotchView(state: state, motion: motion).preferredColorScheme(.dark).liveLanguage())
        panel.orderFrontRegardless()
        if space == 0 { space = calls.makeSpace() }
        guard space != 0, calls.move(window: panel.windowNumber, to: space) else {
            NSLog("[Nook] encoche sur l'écran verrouillé : refusé par macOS")
            panel.close()
            return
        }
        self.panel = panel
    }

    /// Unlocked: the notch stays over the lock screen while it goes away. The padlock opens,
    /// the sides slide back into the notch, then it fades into Nook's own notch underneath.
    private func unlock() {
        guard let panel else { return }
        cancelUnlock()
        withAnimation(.spring(duration: 0.45, bounce: 0.3)) { motion.phase = .open }
        let retract = DispatchWorkItem { [weak self] in
            withAnimation(.spring(duration: 0.5, bounce: 0.12)) { self?.motion.phase = .retracted }
        }
        let fade = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.28
                panel.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated { if self?.panel === panel { self?.hide() } }
            })
        }
        unlockWork = [retract, fade]
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: retract)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: fade)
    }

    // MARK: Demo (filming the README, `nook.demo` on)

    /// The locked notch drawn in Nook's own window, without locking the Mac.
    let demoMotion = LockNotchMotion()

    func demoLock() {
        demoMotion.phase = .locked
        demoMotion.faded = false
        demoMotion.shown = true
    }

    /// The same steps as a real unlock.
    func demoUnlock() {
        guard demoMotion.shown else { return }
        let m = demoMotion
        withAnimation(.spring(duration: 0.45, bounce: 0.3)) { m.phase = .open }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            withAnimation(.spring(duration: 0.5, bounce: 0.12)) { m.phase = .retracted }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            withAnimation(.easeOut(duration: 0.28)) { m.faded = true }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { m.shown = false; m.phase = .locked }
    }

    private func cancelUnlock() {
        unlockWork.forEach { $0.cancel() }
        unlockWork = []
    }

    private func hide() {
        cancelUnlock()
        panel?.close()
        panel = nil
        motion.phase = .locked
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

/// The steps of the unlock animation.
@MainActor
final class LockNotchMotion: ObservableObject {
    enum Phase { case locked, open, retracted }
    @Published var phase = Phase.locked
    /// Demo only: drawn over the island, and fading away.
    @Published var shown = false
    @Published var faded = false
}

/// Demo only: the locked notch over the island, as if the Mac were locked.
struct DemoLockOverlay: View {
    @ObservedObject var state: AppState
    @ObservedObject var motion = LockScreenNotch.shared.demoMotion

    var body: some View {
        if motion.shown {
            LockedNotchView(state: state, motion: motion)
                .opacity(motion.faded ? 0 : 1)
                .allowsHitTesting(false)
        }
    }
}

/// The closed notch while locked: Mark or the music, and the padlock.
struct LockedNotchView: View {
    @ObservedObject var state: AppState
    @ObservedObject var motion: LockNotchMotion
    @ObservedObject private var media = NotchMediaCenter.shared
    @ObservedObject private var battery = NotchBatteryMonitor.shared

    var body: some View {
        // The Mac's own notch, even when Nook's is elsewhere.
        let notch = IslandWindowController.screenGeometry(for: IslandWindowController.islandScreen())
        let open = ClosedNotchDisplayMode.closedWidth(physicalNotchWidth: notch.width, height: notch.height)
        // at the end of the unlock, the sides go back into the Mac's notch, or into the resting island
        let width = motion.phase == .retracted ? notch.width : open
        NookClosedNotchView(state: state, width: open, height: notch.height, physicalNotchWidth: notch.width,
                            locked: true, unlocking: motion.phase != .locked)
            .frame(width: open, height: notch.height)
            .opacity(motion.phase == .retracted ? 0 : 1)
            .frame(width: width, height: notch.height)
            .clipped()
            // a small nod when the padlock opens
            .scaleEffect(motion.phase == .open ? 1.04 : 1, anchor: .top)
            .background(Color.black)
            .clipShape(notch.hasNotch
                ? AnyShape(NookNotchShape(topCornerRadius: IslandConst.closedTopCorner, bottomCornerRadius: IslandConst.roundedCorner))
                : AnyShape(Capsule(style: .continuous)))
            .foregroundColor(Color(hex: "#F5F6F8"))
            .padding(.top, notch.hasNotch ? 0 : IslandScreenGeometry.islandGap)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}
#endif
