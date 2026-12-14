import AppKit
import SwiftUI

extension IslandWindowController {
    // MARK: - Drag ghost window (Mochi follows cursor during drag)

    func showDragGhost() {
        guard dragGhostPanel == nil else { return }
        // Same size as compact bot: diameter=20 → canvasSize≈33, scale 2× for grab comfort
        let canvasSize: CGFloat = 40 / 0.6      // ~67
        dragGhostSize = canvasSize

        let mouse = NSEvent.mouseLocation
        let s = dragGhostSize
        // He leaves from where he is, then glides to the pointer (updateDragGhost).
        let from = botScreenCenter() ?? mouse
        ghostCurrentOrigin = NSPoint(x: from.x - s/2, y: from.y - s/2)
        lastGhostTick = CACurrentMediaTime()

        let panel = NSPanel(
            contentRect: NSRect(x: ghostCurrentOrigin.x, y: ghostCurrentOrigin.y, width: s, height: s),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 4)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true

        let hosting = NSHostingView(
            rootView: GhostBotView(canvasSize: canvasSize)
        )
        hosting.frame = NSRect(x: 0, y: 0, width: s, height: s)
        panel.contentView = hosting
        panel.alphaValue = 0
        panel.orderFront(nil)
        dragGhostPanel = panel
        AppState.shared.isDraggingBot = true

        // Fade + scale-in handled by GhostBotView SwiftUI animation;
        // also fade in the window itself for extra smoothness
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    func hideDragGhost() {
        dragGhostPanel?.close()
        dragGhostPanel = nil
        showSnapTarget(nil)
        highlightPanel?.close()
        highlightPanel = nil
        highlightWindowPid = 0
        AppState.shared.isDraggingBot = false
    }

    func updateDragGhost() {
        guard let panel = dragGhostPanel else { return }
        let s = dragGhostSize
        let mouse = NSEvent.mouseLocation
        let now = CACurrentMediaTime()
        let dt = min(0.05, max(0.001, now - lastGhostTick))
        lastGhostTick = now
        var target = NSPoint(x: mouse.x - s/2, y: mouse.y - s/2)
        // Near a corner (or the top centre): the place shows, and the nearer the pointer gets,
        // the harder Mochi is pulled into it (a gradual magnet, no jump at the zone's edge).
        if let snap = snapTarget(at: mouse) {
            let rect = snap.1
            showSnapTarget(snap.0, rect: rect)
            let d = hypot(mouse.x - rect.midX, mouse.y - rect.midY)
            let x = max(0, min(1, 1 - (d - 20) / IslandPlacement.snapDistance))
            let w = x * x * (3 - 2 * x)
            target = NSPoint(x: target.x + (rect.midX - s/2 - target.x) * w,
                             y: target.y + (rect.midY - s/2 - target.y) * w)
        } else {
            showSnapTarget(nil)
        }
        // Eased towards the target, the same however fast the screen refreshes: he catches up
        // with the pointer in a few frames (no jump), then follows it closely.
        let k = CGFloat(1 - exp(-dt / 0.045))
        ghostCurrentOrigin = NSPoint(x: ghostCurrentOrigin.x + (target.x - ghostCurrentOrigin.x) * k,
                                     y: ghostCurrentOrigin.y + (target.y - ghostCurrentOrigin.y) * k)
        panel.setFrameOrigin(ghostCurrentOrigin)
    }

    /// Mochi's centre on the screen, where the island draws him now.
    func botScreenCenter() -> NSPoint? {
        let s = state
        let (w, h) = islandSize(mode: s.mode, view: s.view, progress: s.uploadProgress, nw: notchW, nh: notchH)
        let (cx, cy, _, _) = botPosition(mode: s.mode, view: s.view, islandW: w, islandH: h,
                                         uploadProgress: s.uploadProgress, hasNotch: s.hasNotch)
        let rect = Self.islandScreenRect(size: CGSize(width: w, height: h))
        guard rect.width > 0 else { return nil }
        return NSPoint(x: rect.minX + cx, y: rect.maxY - cy)
    }

    /// The placement a drop at `mouse` would move the island to (not the one it has), and the
    /// tile it will take on the screen.
    func snapTarget(at mouse: NSPoint) -> (IslandPlacement, CGRect)? {
        guard let here = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
              here == Self.islandScreen(),
              let target = IslandPlacement.snap(mouse, screen: here.frame),
              target != state.islandPlacement else { return nil }
        return (target, target.dropTarget(screen: here.frame, visible: here.visibleFrame,
                                          panelSize: Self.panelFrame.size))
    }

    func showSnapTarget(_ target: IslandPlacement?, rect: CGRect = .zero) {
        guard let target else {
            snapPanel?.close()
            snapPanel = nil
            snapShown = nil
            return
        }
        if snapShown == target, snapPanel != nil { return }
        snapPanel?.close()
        let p = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        p.ignoresMouseEvents = true
        let host = NSHostingView(rootView: SnapTargetView(corner: target.isCorner))
        host.frame = NSRect(origin: .zero, size: rect.size)
        p.contentView = host
        p.orderFront(nil)
        snapPanel = p
        snapShown = target
        SoundEngine.shared.play("tick")
    }

    // MARK: - Window highlight overlay (white border on target window during drag)

    func updateWindowHighlight() {
        // Over a corner's place: no window to attach to.
        if snapShown != nil {
            highlightPanel?.close()
            highlightPanel = nil
            highlightWindowPid = 0
            return
        }
        let mouse = NSEvent.mouseLocation
        // Listing every window is costly: skip while the pointer stays put (a window
        // moving under a still pointer is caught within a quarter second).
        let now = CACurrentMediaTime()
        if hypot(mouse.x - lastHighlightMouse.x, mouse.y - lastHighlightMouse.y) < 2,
           now - lastHighlightScan < 0.25 { return }
        lastHighlightMouse = mouse
        lastHighlightScan = now
        guard let (appKitBounds, pid) = windowBoundsAtScreenPoint(mouse) else {
            // Fade out + close if no window under cursor
            if let old = highlightPanel {
                let captured = old
                highlightPanel = nil
                highlightWindowPid = 0
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.12
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                    captured.animator().alphaValue = 0
                }, completionHandler: { captured.close() })
            }
            return
        }

        if pid == highlightWindowPid, let existing = highlightPanel {
            // Same window — just track position (windows rarely move, instant is fine)
            existing.setFrame(appKitBounds, display: false)
        } else {
            // New window — close old immediately, fade-in new
            highlightPanel?.close()
            highlightPanel = nil
            highlightWindowPid = pid

            let panel = NSPanel(
                contentRect: appKitBounds,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false
            )
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            panel.ignoresMouseEvents = true

            let hosting = NSHostingView(rootView:
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.white.opacity(0.75), lineWidth: 3)
                    .shadow(color: Color.white.opacity(0.5), radius: 16)
                    .padding(2)
                    .ignoresSafeArea()
            )
            hosting.frame = CGRect(origin: .zero, size: appKitBounds.size)
            hosting.autoresizingMask = [.width, .height]
            panel.contentView = hosting
            panel.alphaValue = 0
            panel.orderFront(nil)
            highlightPanel = panel

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
    }

    func windowBoundsAtScreenPoint(_ screenPoint: NSPoint) -> (CGRect, pid_t)? {
        guard let screen = window?.screen ?? NSScreen.main else { return nil }
        let screenMaxY = screen.frame.maxY
        let cgPoint = CGPoint(x: screenPoint.x, y: screenMaxY - screenPoint.y)

        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return nil }

        let ourBundle = Bundle.main.bundleIdentifier ?? ""
        for info in list {
            guard let b = info[kCGWindowBounds as String] as? [String: Any],
                  let x = b["X"] as? CGFloat, let y = b["Y"] as? CGFloat,
                  let w = b["Width"] as? CGFloat, let h = b["Height"] as? CGFloat else { continue }
            guard CGRect(x: x, y: y, width: w, height: h).contains(cgPoint) else { continue }
            let pid = info[kCGWindowOwnerPID as String] as? pid_t ?? 0
            guard let app = NSRunningApplication(processIdentifier: pid),
                  app.bundleIdentifier != ourBundle,
                  app.activationPolicy == .regular else { continue }
            // CG → AppKit: flip Y
            return (CGRect(x: x, y: screenMaxY - y - h, width: w, height: h), pid)
        }
        return nil
    }


}

// MARK: - Ghost bot view (animated scale-in on appear)

struct GhostBotView: View {
    let canvasSize: CGFloat
    @State private var scale: CGFloat = 0.35

    var body: some View {
        BotCanvasView(state: AppState.shared)
            .frame(width: canvasSize, height: canvasSize)
            .scaleEffect(scale)
            .onAppear {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.55)) {
                    scale = 1.0
                }
            }
    }
}
