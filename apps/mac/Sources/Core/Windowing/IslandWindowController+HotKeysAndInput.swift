import AppKit
import Carbon
import SwiftUI

extension IslandWindowController {
    // MARK: - Global hot keys (Carbon)

    func startHotKeys() {
        HotKeyCenter.shared.start { [weak self] action in
            self?.handleHotKey(action)
        }
    }

    func handleHotKey(_ action: ShortcutAction) {
        switch action {
        case .toggleIsland:
            if state.mode == .expanded {
                collapse(allowPendingApproval: true)
            } else {
                islandPanel.makeKey()
                fsm.openedExternally()
                expand(to: defaultView())
            }

        case .openChat:
            islandPanel.makeKey()
            expand(to: .prompt)

        case .goToAlert:
            if state.pendingApproval != nil {
                islandPanel.makeKey()
                fsm.openedExternally()
                expand(to: .approval)
            } else if state.pendingQuestion != nil {
                islandPanel.makeKey()
                expand(to: .question)
            } else {
                NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.annoyed)
                SoundEngine.shared.play("error")
            }

        case .jumpToTerminal:
            // Bringing an app to the front works sandboxed too (App Store build).
            performJumpToTerminal()

        case .attachFrontWindow:
            #if !APPSTORE
            performAttachFrontWindow()
            #endif

        case .nextPill:
            cyclePill(by: +1)

        case .prevPill:
            cyclePill(by: -1)

        case .muteToggle:
            state.soundEnabled.toggle()
            if state.soundEnabled { SoundEngine.shared.play("tick") }
            NotificationCenter.default.post(
                name: .triggerEmote,
                object: state.soundEnabled ? BotEmote.happy : BotEmote.annoyed)

        case .desktopToggle:
            DesktopMochiController.shared.flyOutOrHome()

        case .wardrobeToggle:
            if state.mode == .expanded && state.view == .wardrobe {
                collapse()
            } else {
                islandPanel.makeKey()
                expand(to: .wardrobe)
            }

        case .talkToCoucou:
            #if !APPSTORE
            VoiceSpeaker.shared.stop()
            VoiceEngine.shared.startListeningDirectly()
            #endif

        case .captureScreen:
            #if !APPSTORE
            appendAppLog("nb.log", "[Capture] shortcut pressed")
            ScreenCapture.shared.begin()
            #endif

        case .newSession:
            #if !APPSTORE
            islandPanel.makeKey()
            fsm.openedExternally()
            expand(to: .launch)
            #endif

        case .quickScreenshot:
            #if !APPSTORE
            appendAppLog("nb.log", "[Screenshot] shortcut pressed")
            QuickScreenshot.shared.take()
            #endif
        }
    }

    // MARK: - Island-local shortcuts

    func startLocalKeyMonitor() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.islandPanel.isKeyWindow else { return event }
            return self.handleIslandKey(event) ? nil : event
        }
    }

    @discardableResult
    func handleIslandKey(_ event: NSEvent) -> Bool {
        let raw = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let cmd = raw == .command

        // ⌘→ — next pill
        if cmd && event.keyCode == 124 { cyclePill(by: +1); return true }
        // ⌘← — previous pill
        if cmd && event.keyCode == 123 { cyclePill(by: -1); return true }
        // ⌘↓ — navigate list down
        if cmd && event.keyCode == 125 { navigateCard(by: +1); return true }
        // ⌘↑ — navigate list up
        if cmd && event.keyCode == 126 { navigateCard(by: -1); return true }
        // ⌘O — open selected card item
        if cmd && event.keyCode == 31  { openCardSelection(); return true }
        // ⌘E — toggle diff
        if cmd && event.keyCode == 14 && state.view == .overview {
            NotificationCenter.default.post(name: .islandToggleDiff, object: nil)
            return true
        }
        // ⌘↩ — send chat message
        if cmd && event.keyCode == 36 && state.view == .prompt {
            NotificationCenter.default.post(name: .islandSendMessage, object: nil)
            return true
        }
        // ⌘K — new conversation
        if cmd && event.keyCode == 40 && state.view == .prompt {
            NotificationCenter.default.post(name: .islandNewConversation, object: nil)
            return true
        }
        // ⌘, — open Settings
        if cmd && event.keyCode == 43 {
            NotificationCenter.default.post(name: .openFullSettings, object: nil)
            return true
        }
        // ⌘P — pin / unpin
        if cmd && event.keyCode == 35 {
            state.isPinned.toggle()
            return true
        }
        // ⌘1–⌘9 — switch to pill by number
        let digitCodes: [UInt16: Int] = [18:1,19:2,20:3,21:4,23:5,22:6,26:7,28:8,25:9]
        if cmd, let n = digitCodes[event.keyCode] {
            switchToPill(number: n); return true
        }
        // ⎋ Escape — focused views (.onExitCommand) have first crack; fall back to collapse
        if event.keyCode == 53 && raw.isEmpty {
            let consumed = NSApp.sendAction(Selector(("cancelOperation:")), to: nil, from: nil)
            let canCollapse = !state.isPinned || state.pendingApproval != nil || state.view == .passkeyPrompt
            if !consumed && state.mode == .expanded && canCollapse {
                if state.view == .passkeyPrompt {
                    KeePassManager.shared.cancelBrowserPrompts()
                }
                collapse(allowPendingApproval: true)
            }
            return true
        }
        return false
    }

    // MARK: - Pill cycling helpers

    func cyclePill(by delta: Int) {
        guard !state.tasks.isEmpty else { return }
        let ids = state.tasks.map { $0.id }
        let cur = ids.firstIndex(of: state.focusId ?? "") ?? 0
        state.setFocus(ids[(cur + delta + ids.count) % ids.count])
        state.cardSelection = nil
        expand(to: .overview)
    }

    func switchToPill(number: Int) {
        guard number >= 1, number <= state.tasks.count else { return }
        state.setFocus(state.tasks[number - 1].id)
        state.cardSelection = nil
        expand(to: .overview)
    }

    func navigateCard(by delta: Int) {
        guard state.cardItemCount > 0 else { return }
        state.cardSelection = ShortcutLogic.navigate(
            selection: state.cardSelection, delta: delta, itemCount: state.cardItemCount)
    }

    func openCardSelection() {
        guard state.cardSelection != nil else { return }
        NotificationCenter.default.post(name: .islandActivateCardSelection, object: nil)
    }

    // MARK: - Terminal jump

    func performJumpToTerminal() {
        guard state.focusTask != nil else {
            SoundEngine.shared.play("error")
            NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.annoyed)
            return
        }
        if !TerminalTarget.activate(sessionBundleId: state.focusTask?.sessionBundleId) {
            NSWorkspace.shared.open(
                URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
        }
        collapse(allowPendingApproval: true)
    }

    #if !APPSTORE
    func performAttachFrontWindow() {
        guard let app = state.lastExternalApp else {
            SoundEngine.shared.play("error"); return
        }
        guard let ctx = WindowContextCapture.captureActive(from: app) else {
            SoundEngine.shared.play("error"); return
        }
        state.promptContext = ctx
        SoundEngine.shared.play("approve")
        NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.happy)
        islandPanel.makeKey()
        expand(to: .prompt)
    }
    #endif

    // MARK: - Keyboard (Escape closes)

    func startKeyMonitor() {
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Every key typed anywhere lands here: only Escape goes further (no Task per key).
            guard event.keyCode == 53 else { return }
            Task { @MainActor in
                guard let self = self else { return }
                // Escape typed in another app (Claude Code's own interrupt, an editor…)
                // never folds a pending approval away: only Escape in the notch does.
                if self.state.mode == .expanded && !self.state.isPinned {
                    self.collapse()
                }
            }
        }

        // Hook server expand requests (alerts only)
        NotificationCenter.default.addObserver(forName: .hookExpand, object: nil, queue: .main) { [weak self] note in
            guard let self, let view = note.object as? IslandView else { return }
            // An approval or a question waits for an answer; anything else folds on its own.
            self.fsm.openedExternally(autoClose: view != .approval && view != .question)
            self.expand(to: view)
        }

        // Filming the README's demos: only with `defaults write io.github.originels.nook nook.demo -bool true`,
        // another process can open a page ("audioMixer"), say hello ("hello") or close ("close").
        if UserDefaults.standard.bool(forKey: "nook.demo") {
            DistributedNotificationCenter.default().addObserver(forName: .init("io.github.originels.nook.demo"), object: nil, queue: .main) { [weak self] note in
                guard let self, let what = note.object as? String else { return }
                MainActor.assumeIsolated {
                    switch what {
                    case "close": self.collapse(force: true)
                    case "hello": self.fsm.launch()
                    case "lock": LockScreenNotch.shared.demoLock()
                    case "unlock": LockScreenNotch.shared.demoUnlock()
                    case "recStart": ReplayBufferManager.shared.demoRecord(true)
                    case "recStop": ReplayBufferManager.shared.demoRecord(false)
                    case _ where what.hasPrefix("capture:"):
                        ScreenCapture.shared.demoShow(URL(fileURLWithPath: String(what.dropFirst(8))))
                    case "island", "notch":
                        // as if Nook went to a screen without a notch, or back
                        let toIsland = what == "island"
                        UserDefaults.standard.set(toIsland, forKey: "nook.demo.noNotch")
                        withAnimation(toIsland ? .spring(response: 0.5, dampingFraction: 0.62) : .easeIn(duration: 0.26)) {
                            self.relocate(to: IslandWindowController.islandScreen())
                        }
                    default:
                        guard let view = IslandView(rawValue: what) else { return }
                        self.fsm.openedExternally(autoClose: false)
                        self.expand(to: view)
                    }
                }
            }
        }

        // Hook server compact reveal (non-alert work events: session start, tool use, etc.)
        NotificationCenter.default.addObserver(forName: .hookReveal, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.fsm.reveal()
        }

        // Music started playing: reveal silently (no peek sound)
        NotificationCenter.default.addObserver(forName: .musicReveal, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.silentNextReveal = true
            self.fsm.reveal()
            self.silentNextReveal = false
        }

        // Email prepared by voice: open the mail card, filled in, for me to check and send.
        NotificationCenter.default.addObserver(forName: .voiceShowMailCard, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.fsm.openedExternally()
            self.expand(to: .mail)
        }

        // Collapse requests from views (OK button, forced before screenshot, etc.)
        NotificationCenter.default.addObserver(forName: .islandCollapse, object: nil, queue: .main) { [weak self] note in
            let force = (note.object as? Bool) == true
            self?.collapse(force: force)
        }

        // Browser Extension / Passkey prompts: open compact card cleanly without trapping the user if they dismiss
        NotificationCenter.default.addObserver(forName: .notchBrowserPrompt, object: nil, queue: .main) { [weak self] note in
            let targetView = (note.object as? IslandView) ?? .passkeyPrompt
            Task { @MainActor in
                guard let self else { return }
                self.fsm.openedExternally(autoClose: false)
                self.expand(to: targetView)
                NSApp.activate(ignoringOtherApps: true)
                self.islandPanel.makeKeyAndOrderFront(nil)
            }
        }
        NotificationCenter.default.addObserver(forName: .notchBrowserPromptEnd, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let kp = KeePassManager.shared
                guard kp.pendingPasskey == nil,
                      kp.pendingAssociation == nil,
                      kp.browserUnlockReason == nil,
                      !kp.isAwaitingBrowserFollowup else { return }
                if !ScreenShareManager.shared.showPrivacyPrompt {
                    let wasPasskey = (self.state.view == .passkeyPrompt)
                    self.state.isPinned = false
                    if wasPasskey || !self.wasInIsland {
                        self.collapse(allowPendingApproval: true)
                    }
                    #if !APPSTORE
                    let hubVisible = FlowHubController.shared.windowState.visible
                    #else
                    let hubVisible = false
                    #endif
                    if wasPasskey && !hubVisible {
                        self.state.lastExternalApp?.activate()
                    }
                }
            }
        }

        // Screen Share Privacy prompt: cloak window immediately and ask user in Notch
        NotificationCenter.default.addObserver(forName: .notchScreenSharePrompt, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                ScreenShareManager.shared.applyPrivacyToAllWindows()
                let targetView = (self.state.mode == .expanded) ? self.state.view : self.defaultView()
                self.state.isPinned = true
                self.fsm.openedExternally()
                self.expand(to: targetView)
                self.islandPanel.makeKeyAndOrderFront(nil)
            }
        }
        NotificationCenter.default.addObserver(forName: .notchScreenSharePromptEnd, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let kp = KeePassManager.shared
                if kp.pendingAssociation == nil && kp.pendingPasskey == nil {
                    self.state.isPinned = false
                    if !self.wasInIsland {
                        self.fsm.mouseLeft()
                    }
                }
            }
        }

        NotificationCenter.default.addObserver(forName: Notification.Name("forceHideNotch"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.state.isPinned = false
                self.collapse()
            }
        }

        // Wardrobe open/close from desktop Mochi right-click (does NOT post .hookExpand)
        NotificationCenter.default.addObserver(forName: .openWardrobeFromDesktop, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.state.mode == .expanded && self.state.view == .wardrobe {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    self.state.view = .overview
                }
            } else {
                self.expand(to: .wardrobe)
            }
        }

        // .botDizzy — posted by BotEngine.slap() on 3rd hit; show confused view + recover after 3.3s
        NotificationCenter.default.addObserver(forName: .botDizzy, object: nil, queue: .main) { [weak self] _ in
            self?.handleDizzy()
        }

        // Eye tracking at the mouse's own rate: Mochi's look target follows every mouse move
        // instead of the island poll (8 to 20 Hz away from the island, which made the head step).
        // Nothing runs while the mouse is still, and a hidden island skips the work.
        NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { _ in
            MainActor.assumeIsolated { IslandWindowController.trackMouseLook() }
        }
        NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { event in
            MainActor.assumeIsolated { IslandWindowController.trackMouseLook() }
            return event
        }

        // Window attach drag.
        // Uses MainActor.assumeIsolated (synchronous) to avoid race with pollFrame().
        // Global mouseUp is the reliable fallback when cursor is outside our panel frame.
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self else { return event }
            var consume = false
            MainActor.assumeIsolated {
                guard self.wasInIsland else { return }
                let now = ProcessInfo.processInfo.systemUptime
                if self.threeFingerSwipe.beginMouseEventIfThreeFinger(
                    event: event,
                    panel: self.islandPanel,
                    canSwipe: self.canHandleTrackpadNavigation(),
                    now: now
                ) {
                    self.pendingIslandClick = false
                    self.attachDragStart = nil
                    consume = true
                    return
                }
                self.fsm.userInteracted()
                self.pendingIslandClick = true
                self.hoverTimer?.cancel()
                self.botHoverTimer?.cancel()
                self.botHovering = false
                if self.prepareMove(event) { return }
                // Drag only starts when clicking directly on the bot head
                guard self.isBotHit(event.locationInWindow) else { return }
                // Notch Mochi is invisible when on desktop — no drag, no slap
                guard !self.state.mochiOnDesktop else { return }
                self.attachDragStart = NSEvent.mouseLocation
                // Post slap only when expanded
                guard self.state.mode == .expanded else { return }
                NotificationCenter.default.post(name: .triggerSlap, object: nil)
            }
            return consume ? nil : event
        }
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDragged) { [weak self] event in
            guard let self else { return event }
            var consume = false
            MainActor.assumeIsolated {
                let now = ProcessInfo.processInfo.systemUptime
                let dragResult = self.threeFingerSwipe.handleMouseDraggedIfThreeFinger(
                    event: event,
                    panel: self.islandPanel,
                    canSwipe: self.canHandleTrackpadNavigation(),
                    now: now
                )
                if dragResult.consumed {
                    self.pendingIslandClick = false
                    self.attachDragStart = nil
                    if let step = dragResult.step {
                        self.advanceSwipeMenu(by: step)
                    }
                    consume = true
                    return
                }
                if self.moveStart != nil { consume = self.continueMove(); return }
                guard let start = self.attachDragStart, !self.inAttachDrag else { return }
                let m = NSEvent.mouseLocation
                guard hypot(m.x - start.x, m.y - start.y) > 3 else { return }
                self.inAttachDrag = true
                NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.love)
                self.showDragGhost()
            }
            return consume ? nil : event
        }

        // mouseUp — local (cursor still in panel) + global (cursor moved outside panel frame)
        let finishDrag: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in
                guard let self, self.inAttachDrag else { return }
                let mouse = NSEvent.mouseLocation
                self.inAttachDrag = false
                self.attachDragStart = nil
                self.state.stateOverride = nil

                // Dropped near a corner of its screen (or back at the top centre): the island
                // moves there (both builds).
                if let here = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
                   here == Self.islandScreen(),
                   let target = IslandPlacement.snap(mouse, screen: here.frame),
                   target != self.state.islandPlacement {
                    self.hideDragGhost()
                    self.state.islandPlacement = target
                    SoundEngine.shared.play("pop")
                    NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.happy)
                    return
                }

                #if !APPSTORE
                let windowCtx = self.windowContextAtPoint(mouse)
                let inNotchZone = self.window?.frame.contains(mouse) == true

                if let ctx = windowCtx {
                    // Drop on a window → attach context as before
                    self.hideDragGhost()
                    self.state.promptContext = ctx
                    SoundEngine.shared.play("approve")
                    NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.happy)
                    self.expand(to: .prompt)
                } else if !inNotchZone {
                    // Drop outside notch zone → install Mochi on the desktop.
                    // Prevent hideDragGhost from closing the ghost panel so we can promote it.
                    let ghost = self.dragGhostPanel
                    self.dragGhostPanel = nil   // nil first so hideDragGhost skips close
                    self.hideDragGhost()        // resets isDraggingBot, closes highlight panel
                    DesktopMochiController.shared.install(ghostPanel: ghost, at: mouse)
                } else {
                    // Drop back in notch zone → Mochi returns to notch
                    self.hideDragGhost()
                }
                #else
                let inNotchZoneAS = self.window?.frame.contains(mouse) == true
                if !inNotchZoneAS {
                    let ghost = self.dragGhostPanel
                    self.dragGhostPanel = nil
                    self.hideDragGhost()
                    DesktopMochiController.shared.install(ghostPanel: ghost, at: mouse)
                } else {
                    self.hideDragGhost()
                }
                #endif
            }
        }
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            guard let self else { return event }
            var consume = false
            MainActor.assumeIsolated {
                if self.threeFingerSwipe.endMouseDragIfActive() {
                    self.pendingIslandClick = false
                    self.attachDragStart = nil
                    consume = true
                    return
                }
                // Moved, not clicked: the button under the pointer is left alone.
                if self.endMove() { self.pendingIslandClick = false; consume = true; return }
                let hadPendingClick = self.pendingIslandClick
                let wasDragging     = self.inAttachDrag
                self.pendingIslandClick = false
                if wasDragging {
                    finishDrag()
                } else {
                    self.attachDragStart = nil
                    if hadPendingClick && self.state.mode != .expanded {
                        if self.fsm.state == .home {
                            // FSM already thinks it's open (e.g. the view folded it): just reopen.
                            self.expand(to: self.defaultView())
                        } else {
                            self.fsm.click()   // FSM petit/hidden→home; onTransition calls expand(to:)
                        }
                    }
                }
            }
            return consume ? nil : event
        }
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            Task { @MainActor in
                _ = self?.threeFingerSwipe.endMouseDragIfActive()
                _ = self?.endMove()
            }
            finishDrag()
        }

        NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            guard let self else { return event }
            MainActor.assumeIsolated {
                guard self.wasInIsland, self.isBotHit(event.locationInWindow) else { return }
                guard !self.state.mochiOnDesktop else { return }
                if self.state.mode == .expanded && self.state.view == .wardrobe {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        self.state.view = .overview
                    }
                } else {
                    self.expand(to: .wardrobe)
                }
            }
            return event
        }

        // Track last external app for window context capture
        let ourBundle = Bundle.main.bundleIdentifier ?? ""
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            guard let self else { return }
            if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               app.bundleIdentifier != ourBundle {
                self.state.lastExternalApp = app
            }
        }

        // Outside click closes unpinned expanded island immediately (Spotlight / Control Center feel)
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard self.state.mode == .expanded,
                      !self.state.isPinned,
                      self.fsm.isHeldOpen?() != true,
                      !self.inAttachDrag,
                      !self.pendingIslandClick,
                      !self.isAnyPopupMenuOpen() else { return }
                let clickPt = NSEvent.mouseLocation
                guard !self.isClickInsideMarkUI(clickPt) else { return }
                self.collapse()
            }
        }

        // 3-finger trackpad horizontal swipe to navigate Mark menus (2-finger scroll stays free for page content)
        NSEvent.addLocalMonitorForEvents(matching: [.swipe, .gesture, .endGesture]) { [weak self] event in
            var consume = false
            MainActor.assumeIsolated {
                guard let self else { return }
                consume = self.handleTrackpadNavigationEvent(event)
            }
            return consume ? nil : event
        }

        // Mark Carbon global hotkeys (Clipboard, KeePass, Audio Mixer, Split, Pin, etc.)
        HotkeyManager.shared.onAction = { [weak self] action in
            self?.handleShortcutAction(action)
        }
    }

    // MARK: - Mark Popups, Outside-Click, Trackpad Swipe & Shortcuts

    func handleShortcutAction(_ action: MarkShortcutAction) {
        switch action {
        case .toggleSplit:
            if state.mode != .expanded {
                fsm.openedExternally()
                expand(to: .overview)
            }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                state.toggleSplit()
            }
            if state.isInteractiveInputView { islandPanel.makeKey() }
        case .togglePin:
            if state.mode != .expanded {
                fsm.openedExternally()
                expand(to: defaultView())
                state.isPinned = true
            } else {
                state.togglePin()
            }
        case .toggleMicMute:
            AudioManager.shared.toggleDefaultMicMute()
        case .appVolumeUp:
            AudioManager.shared.adjustActiveAppVolume(delta: 0.06)
        case .appVolumeDown:
            AudioManager.shared.adjustActiveAppVolume(delta: -0.06)
        case .appVolumeMute:
            AudioManager.shared.toggleActiveAppMute()
        default:
            guard let target = action.targetView else { return }
            if state.mode == .expanded && state.view == target {
                collapse()
            } else {
                fsm.openedExternally()
                expand(to: target)
            }
        }
    }

    enum PopupKind { case never, always, byLevel }
    private static var popupKinds: [ObjectIdentifier: PopupKind] = [:]

    /// Read from the window's class name, once per class: this is asked up to 60 times a second.
    private static func popupKind(of window: NSWindow) -> PopupKind {
        let type = type(of: window)
        if let known = popupKinds[ObjectIdentifier(type)] { return known }
        let name = String(describing: type)
        let kind: PopupKind = name.contains("StatusBar") ? .never
            : ["PopupMenu", "MenuWindow", "ContextMenu", "Popover"].contains(where: name.contains) ? .always : .byLevel
        popupKinds[ObjectIdentifier(type)] = kind
        return kind
    }

    func isAnyPopupMenuOpen() -> Bool {
        for w in NSApp.windows where w.isVisible && w !== self.window {
            switch Self.popupKind(of: w) {
            case .never: continue
            case .always: return true
            case .byLevel: if w.level.rawValue >= NSWindow.Level.popUpMenu.rawValue { return true }
            }
        }
        return false
    }

    func islandHitRect(for panel: IslandPanel) -> CGRect {
        let rawRect = panel.currentIslandFrame(nw: notchW, nh: notchH)
        switch state.mode {
        case .hidden:
            return CGRect(x: rawRect.minX - 20, y: rawRect.minY - 14, width: rawRect.width + 40, height: rawRect.height + 16)
        case .compact:
            return CGRect(x: rawRect.minX - 12, y: rawRect.minY - 12, width: rawRect.width + 24, height: rawRect.height + 14)
        case .expanded:
            let island = rawRect.insetBy(dx: -8, dy: -8)
            return FloatingButtons.shared.area(island: rawRect).map(island.union) ?? island
        }
    }

    func isClickInsideMarkUI(_ screenPoint: NSPoint) -> Bool {
        if let panel = window as? IslandPanel {
            let local = CGPoint(x: screenPoint.x - panel.frame.minX, y: screenPoint.y - panel.frame.minY)
            if islandHitRect(for: panel).insetBy(dx: -4, dy: -4).contains(local) { return true }
        }
        for w in NSApp.windows where w !== self.window && w.isVisible {
            if w.frame.contains(screenPoint) { return true }
        }
        return false
    }

    func canHandleTrackpadNavigation() -> Bool {
        guard state.mode == .expanded, !state.isSplitMode else { return false }
        let blocked: Set<IslandView> = [.confused, .greeting, .uploading, .choose, .approval, .question, .error, .finished]
        return !blocked.contains(state.view)
    }

    func handleTrackpadNavigationEvent(_ event: NSEvent) -> Bool {
        guard canHandleTrackpadNavigation() else {
            threeFingerSwipe.reset()
            return false
        }
        guard event.window === self.islandPanel || (event.window == nil && wasInIsland) else {
            return false
        }

        let now = ProcessInfo.processInfo.systemUptime

        switch event.type {
        case .swipe:
            guard event.deltaX != 0 else { return false }
            guard threeFingerSwipe.canAcceptSystemSwipe(now: now) else { return true }
            // In AppKit .swipe events, +1 is swipe left and -1 is swipe right.
            let step = event.deltaX > 0 ? 1 : -1
            advanceSwipeMenu(by: step)
            return true

        case .gesture:
            guard let step = threeFingerSwipe.handleGestureTouches(event, now: now) else {
                return false
            }
            advanceSwipeMenu(by: step)
            return true

        case .endGesture:
            threeFingerSwipe.handleEndGesture(now: now)
            return false

        default:
            return false
        }
    }

    func advanceSwipeMenu(by step: Int) {
        let order = IslandView.swipeOrder.filter { $0 == .overview || FeatureConfigManager.shared.isViewEnabled($0) }
        guard !order.isEmpty else { return }
        let normalizedView: IslandView = (state.view == .menuGrid) ? .overview : state.view
        let currentIndex = order.firstIndex(of: normalizedView) ?? 0
        let nextIndex = (currentIndex + step + order.count) % order.count
        let target = order[nextIndex]

        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        state.swipeDirection = step
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            state.view = target
            state.lastActivity = .now
        }
    }


}

/// Hosts the expanded/collapsed notch views and enables indirect trackpad touch delivery.
final class IslandTouchContainerView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        allowedTouchTypes = [.indirect]
        wantsRestingTouches = false
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Recognizes 3-finger horizontal swipes via indirect NSTouch packets and suppresses/bridges
/// macOS Three-Finger Drag synthetic mouse events inside the notch panel.
@MainActor
struct ThreeFingerSwipeTracker {
    private enum TouchKey: Hashable {
        case object(NSObject)
        case pointer(ObjectIdentifier)

        init(_ touch: NSTouch) {
            if let obj = touch.identity as? NSObject {
                self = .object(obj)
            } else {
                self = .pointer(ObjectIdentifier(touch.identity))
            }
        }
    }

    private var lastTouchPositions: [TouchKey: NSPoint] = [:]
    private var isTrackingThreeFingers: Bool = false
    private var accumX: CGFloat = 0
    private var accumY: CGFloat = 0
    private var triggeredThisGesture: Bool = false

    private var lastSwipeTime: TimeInterval = 0
    private var lastThreeTouchTimestamp: TimeInterval = 0
    private var dragFallbackDeadline: TimeInterval = 0
    private var suppressMouseEventsUntil: TimeInterval = 0

    private(set) var inThreeFingerMouseDrag: Bool = false
    private var dragAlreadyTriggered: Bool = false
    private var dragAccumX: CGFloat = 0
    private var dragAccumY: CGFloat = 0

    private let requiredFingers = 3
    private let normalizedSwipeThreshold: CGFloat = 0.05
    private let dragSwipeThreshold: CGFloat = 34
    private let cooldownSeconds: TimeInterval = 0.22

    mutating func reset() {
        lastTouchPositions.removeAll()
        isTrackingThreeFingers = false
        accumX = 0
        accumY = 0
        triggeredThisGesture = false
        dragFallbackDeadline = 0
        suppressMouseEventsUntil = 0
        inThreeFingerMouseDrag = false
        dragAlreadyTriggered = false
        dragAccumX = 0
        dragAccumY = 0
    }

    mutating func canAcceptSystemSwipe(now: TimeInterval) -> Bool {
        guard now - lastSwipeTime >= cooldownSeconds else { return false }
        lastSwipeTime = now
        suppressMouseEventsUntil = now + 0.35
        return true
    }

    mutating func handleGestureTouches(_ event: NSEvent, now: TimeInterval) -> Int? {
        let touches = event.allTouches().filter { $0.type == .indirect && !$0.isResting }
        guard !touches.isEmpty else { return nil }

        let activePhases: NSTouch.Phase = [.began, .moved, .stationary]
        let active = touches.filter { $0.phase.intersection(activePhases) != [] }
        let hasCancelled = touches.contains { $0.phase.contains(.cancelled) }

        if active.count > requiredFingers {
            resetTouchPhaseState(allowDragFallback: false, now: now)
            return nil
        }

        if active.count != requiredFingers {
            if isTrackingThreeFingers {
                resetTouchPhaseState(allowDragFallback: hasCancelled, now: now)
            } else {
                lastTouchPositions.removeAll()
            }
            return nil
        }

        lastThreeTouchTimestamp = now
        var currentPositions: [TouchKey: NSPoint] = [:]
        currentPositions.reserveCapacity(requiredFingers)
        for touch in active {
            currentPositions[TouchKey(touch)] = touch.normalizedPosition
        }

        if !isTrackingThreeFingers {
            isTrackingThreeFingers = true
            accumX = 0
            accumY = 0
            triggeredThisGesture = false
            dragFallbackDeadline = 0
            lastTouchPositions = currentPositions
            return nil
        }

        var dxSum: CGFloat = 0
        var dySum: CGFloat = 0
        var matchedCount = 0
        for (key, pos) in currentPositions {
            if let prev = lastTouchPositions[key] {
                dxSum += pos.x - prev.x
                dySum += pos.y - prev.y
                matchedCount += 1
            }
        }
        lastTouchPositions = currentPositions

        guard matchedCount > 0, !triggeredThisGesture else { return nil }

        accumX += dxSum / CGFloat(matchedCount)
        accumY += dySum / CGFloat(matchedCount)

        guard abs(accumX) >= normalizedSwipeThreshold,
              abs(accumX) > abs(accumY) * 1.25,
              now - lastSwipeTime >= cooldownSeconds else {
            return nil
        }

        triggeredThisGesture = true
        lastSwipeTime = now
        suppressMouseEventsUntil = now + 0.35
        let step = accumX < 0 ? 1 : -1
        accumX = 0
        accumY = 0
        return step
    }

    mutating func handleEndGesture(now: TimeInterval) {
        if isTrackingThreeFingers {
            resetTouchPhaseState(allowDragFallback: false, now: now)
        }
    }

    mutating func beginMouseEventIfThreeFinger(
        event: NSEvent,
        panel: NSWindow,
        canSwipe: Bool,
        now: TimeInterval
    ) -> Bool {
        guard canSwipe, event.window === panel else { return false }
        let isThreeFingerRecent = isTrackingThreeFingers
            || (now - lastThreeTouchTimestamp <= 0.25)
            || (now <= dragFallbackDeadline)
            || (now <= suppressMouseEventsUntil)
        guard isThreeFingerRecent else { return false }

        inThreeFingerMouseDrag = true
        dragAlreadyTriggered = (now <= suppressMouseEventsUntil) || triggeredThisGesture
        dragAccumX = 0
        dragAccumY = 0
        return true
    }

    mutating func handleMouseDraggedIfThreeFinger(
        event: NSEvent,
        panel: NSWindow,
        canSwipe: Bool,
        now: TimeInterval
    ) -> (consumed: Bool, step: Int?) {
        if !inThreeFingerMouseDrag {
            let canAdopt = canSwipe
                && event.window === panel
                && (isTrackingThreeFingers || now <= dragFallbackDeadline || now <= suppressMouseEventsUntil || (now - lastThreeTouchTimestamp <= 0.25))
            guard canAdopt else { return (false, nil) }
            inThreeFingerMouseDrag = true
            dragAlreadyTriggered = (now <= suppressMouseEventsUntil) || triggeredThisGesture
            dragAccumX = 0
            dragAccumY = 0
        }

        guard canSwipe, !dragAlreadyTriggered else {
            return (true, nil)
        }

        let dx = event.deltaX
        let dy = event.deltaY
        guard abs(dx) > 0.4 || abs(dy) > 0.4 else {
            return (true, nil)
        }
        guard now - lastSwipeTime >= cooldownSeconds else {
            return (true, nil)
        }

        dragAccumX += dx
        dragAccumY += dy
        guard abs(dragAccumX) >= dragSwipeThreshold,
              abs(dragAccumX) > abs(dragAccumY) * 1.25 else {
            return (true, nil)
        }

        dragAlreadyTriggered = true
        lastSwipeTime = now
        suppressMouseEventsUntil = now + 0.35
        let step = dragAccumX < 0 ? 1 : -1
        dragAccumX = 0
        dragAccumY = 0
        return (true, step)
    }

    mutating func endMouseDragIfActive() -> Bool {
        guard inThreeFingerMouseDrag else { return false }
        inThreeFingerMouseDrag = false
        dragAlreadyTriggered = false
        dragAccumX = 0
        dragAccumY = 0
        dragFallbackDeadline = 0
        return true
    }

    private mutating func resetTouchPhaseState(allowDragFallback: Bool, now: TimeInterval) {
        let alreadyTriggered = triggeredThisGesture
        lastTouchPositions.removeAll()
        isTrackingThreeFingers = false
        accumX = 0
        accumY = 0
        triggeredThisGesture = false
        if allowDragFallback && !alreadyTriggered {
            dragFallbackDeadline = now + 0.30
        }
    }
}
