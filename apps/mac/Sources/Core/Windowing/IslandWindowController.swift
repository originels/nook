import AppKit
import Combine
import SwiftUI

@MainActor
final class IslandWindowController: NSWindowController {

    var islandPanel: IslandPanel!
    var state: AppState { AppState.shared }

    // State machine (replaces all hover/absence/auto-close timers)
    let fsm = IslandStateMachine()

    var wasInIsland = false
    var frameTimer: Timer?
    var dockWatch: Timer?
    var keyMonitor: Any?
    var viewSubscription: AnyCancellable?
    var displaySubscription: AnyCancellable?
    var placementSubscription: AnyCancellable?
    var autoCloseSubscription: AnyCancellable?
    var absenceSubscription: AnyCancellable?
    var openOnHoverSubscription: AnyCancellable?
    var cancellables: Set<AnyCancellable> = []

    // Mark trackpad 3-finger horizontal swipe navigation
    var threeFingerSwipe = ThreeFingerSwipeTracker()

    // Confused recovery timer (set by handleDizzy)
    var confusedRecoveryTimer: DispatchWorkItem?

    // Voice result auto-dismiss timer
    #if !APPSTORE
    var voiceResultWork: DispatchWorkItem?
    /// True only while Coucou listens for the answer to a question it asked.
    var isInConversation = false
    /// Context (last action, on-device model session) is kept a little after a turn so
    /// "OK Nook, et Stripe aussi" still works; this resets it.
    var voiceContextExpiry: DispatchWorkItem?
    var conversationContext = ConversationContext()
    var consecutiveFailures = 0
    var hasSpokenPasCompris = false
    #endif

    // Suppress peek sound on next reveal (e.g. musicReveal)
    var silentNextReveal = false

    // Finished-pin timer
    var finishedPinTimer: DispatchWorkItem?

    // Bot-head hover (love emote — mirrors prototype botHover())
    var hoverTimer: DispatchWorkItem?
    var botHoverTimer: DispatchWorkItem?
    var botHovering: Bool = false
    var lastLoveTime: Double = 0
    var botHoverStartPos: CGPoint = .zero

    // Window attach drag (M8)
    var attachDragStart: NSPoint? = nil
    var pendingIslandClick = false   // any island click → expand on mouseUp
    var inAttachDrag = false
    var dragGhostPanel: NSPanel? = nil
    var dragGhostSize: CGFloat = 0
    var ghostCurrentOrigin: NSPoint = .zero
    var highlightPanel: NSPanel? = nil
    /// While Mochi is dragged near a corner (or the top centre): the place he will take.
    var snapPanel: NSPanel? = nil
    var snapShown: IslandPlacement? = nil
    var lastGhostTick: CFTimeInterval = 0
    var highlightWindowPid: pid_t = 0

    // Notch real dimensions (set on init)
    var notchW: CGFloat = IslandConst.notchWidth
    var notchH: CGFloat = IslandConst.notchHeight
    var hasNotch = true

    /// The notch dragged to another place (IslandWindowController+Move).
    var moveStart: NSPoint?
    var moveGrab = CGSize.zero
    var moveSpot: NotchSpot?
    var travel: NotchTravel?

    // Island-local key monitor (active only when island is key window)
    var localKeyMonitor: Any?

    convenience init() {
        let screen = Self.targetScreen(for: AppState.shared.islandDisplay)
        Self.currentScreen = screen
        Self.use(screen)
        let geometry = Self.restingGeometry(for: screen)
        let nW = geometry.width
        let nH = geometry.height

        let panelW: CGFloat = 980
        let panelH: CGFloat = 560
        let origin = AppState.shared.islandPlacement.panelOrigin(
            screen: screen.frame, visible: screen.visibleFrame, panelSize: CGSize(width: panelW, height: panelH))
        Self.panelFrame = NSRect(origin: origin, size: CGSize(width: panelW, height: panelH))
        let panel = IslandPanel(
            contentRect: NSRect(x: origin.x, y: origin.y,
                                width: panelW, height: panelH),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.notchWidth  = nW
        panel.notchHeight = nH

        self.init(window: panel)
        self.islandPanel = panel
        self.notchW = nW
        self.notchH = nH
        self.hasNotch = geometry.hasNotch
        setupPanel(screen: screen)
    }

    func setupPanel(screen: NSScreen) {
        guard let panel = window as? IslandPanel else { return }
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.colorSpace = screen.colorSpace
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true

        // Propagate real notch dimensions to AppState
        AppState.shared.notchWidth  = notchW
        AppState.shared.notchHeight = notchH
        AppState.shared.hasNotch = hasNotch
        IslandPlacement.topGap = hasNotch ? 0 : IslandScreenGeometry.islandGap

        let contentSize = panel.contentRect(forFrameRect: panel.frame).size

        // Apple-recommended pattern: put NSHostingView and drag destination as siblings
        // inside a common superview, rather than embedding one inside the other.
        let container = IslandTouchContainerView(frame: NSRect(origin: .zero, size: contentSize))
        container.autoresizingMask = [.width, .height]

        let hosting = NSHostingView(rootView: IslandRootView()
            .environmentObject(AppState.shared)
            .environment(\.layoutDirection, .leftToRight)
            .preferredColorScheme(.dark)
            .modifier(AppReviewAsker())
            .liveLanguage())
        hosting.frame = NSRect(origin: .zero, size: contentSize)
        hosting.autoresizingMask = [.width, .height]
        hosting.allowedTouchTypes.insert(.indirect)
        hosting.wantsRestingTouches = false

        // FileDropNSView sits below the hosting view (hitTest returns nil → no mouse interference).
        // AppKit routes NSDraggingDestination events to registered views independently of hitTest.
        let dropView = FileDropNSView(frame: NSRect(origin: .zero, size: contentSize))
        dropView.autoresizingMask = [.width, .height]
        dropView.onDragEntered = { [weak self] loc in
            Task { @MainActor in
                let iLoc = self?.windowToIsland(loc) ?? CGPoint(x: 320, y: 88)
                AppState.shared.fileDragOver = true
                // The voice mail card stays on screen: the file will be its attachment.
                if AppState.shared.voiceMailDraft != nil && AppState.shared.view == .mail {
                    NotificationCenter.default.post(name: .botMorphTo, object: CGFloat(1))
                    return
                }
                // Étagère: the notch opens on the shelf, unless sessions wait for a file.
                let shelf = ShelfStore.shared
                #if !APPSTORE
                let sessions = !SessionDrop.targets(AppState.shared).isEmpty
                #else
                let sessions = false
                #endif
                if shelf.isActive, shelf.opensOnDrag, !sessions {
                    NotificationCenter.default.post(name: .hookExpand, object: IslandView.shelf)
                    return
                }
                UploadSequenceEngine.shared.enterZone(x: iLoc.x, y: iLoc.y)
                NotificationCenter.default.post(name: .hookExpand, object: IslandView.upload)
                NotificationCenter.default.post(name: .botMorphTo, object: CGFloat(1))
            }
        }
        dropView.onDragUpdated = { [weak self, weak container] loc in
            Task { @MainActor in
                let iLoc = self?.windowToIsland(loc) ?? CGPoint(x: 320, y: 88)
                UploadSequenceEngine.shared.updateCursor(x: iLoc.x, y: iLoc.y)
                #if !APPSTORE
                let top = CGPoint(x: loc.x, y: (container?.bounds.height ?? 0) - loc.y)
                let target = SessionDrop.hit(top, state: AppState.shared)
                if AppState.shared.dropSessionTarget != target { AppState.shared.dropSessionTarget = target }
                #endif
            }
        }
        dropView.onDragExited = {
            Task { @MainActor in
                AppState.shared.fileDragOver = false
                AppState.shared.dropSessionTarget = nil
                NotificationCenter.default.post(name: .botMorphTo, object: CGFloat(0))
                UploadSequenceEngine.shared.exitZone()
            }
        }
        dropView.onFilesDropped = { [weak self] urls in
            Task { @MainActor in
                #if !APPSTORE
                if VoiceActionRunner.shared.isMailInProgress, let url = urls.first {
                    await self?.attachVoiceMailFile(url)
                    return
                }
                if AppState.shared.voiceMailDraft != nil, AppState.shared.view == .mail, let url = urls.first {
                    self?.attachToVoiceMailCard(url)
                    return
                }
                if let target = AppState.shared.dropSessionTarget {
                    SessionDrop.send(urls, to: target, state: AppState.shared)
                    return
                }
                #endif
                if ShelfStore.shared.isActive {
                    UploadSequenceEngine.shared.exitZone()
                    ShelfStore.shared.take(urls, state: AppState.shared)
                    return
                }
                await FileDropHandler.handle(urls: urls, state: AppState.shared)
            }
        }

        container.addSubview(hosting)    // z-bottom: SwiftUI + mouse events
        container.addSubview(dropView)   // z-top: drag only (hitTest→nil, transparent to mouse)
        panel.contentView = container

        startPolling()
        observeScreenForPolling()
        startKeyMonitor()
        startLocalKeyMonitor()
        startHotKeys()
        wireFSM()
        #if !APPSTORE
        VoiceActionRunner.shared.configureLive()
        #endif

        // Make panel key whenever an interactive view needs keyboard input
        // (nonactivatingPanel never auto-becomes key, but TextFields/lists need it)
        viewSubscription = state.$view
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newView in
                guard let self else { return }
                let transient: Set<IslandView> = [.greeting, .confused, .upload, .uploading, .choose, .approval, .question, .error, .finished, .update, .whatsNew, .listening, .voiceResult, .announce,
                                                  .empty, .note, .integrationEvent, .passkeyPrompt]
                if !transient.contains(newView) {
                    self.state.lastUserView = newView
                }
                if self.islandPanel.firstResponder != nil && self.islandPanel.firstResponder !== self.islandPanel {
                    self.islandPanel.makeFirstResponder(nil)
                }
                if self.state.mode == .expanded && (self.state.isInteractiveInputView || newView == .prompt || newView == .launch) {
                    self.islandPanel.makeKey()
                }
            }

        // Screen choice changed in Settings: move right away (explicit user action).
        displaySubscription = state.$islandDisplay
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] choice in
                self?.moveToTargetScreen(choice: choice)
            }

        // The notch or a corner (Settings, or Mochi dropped near a corner).
        placementSubscription = state.$islandPlacement
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.relocate(to: Self.islandScreen())
            }

        watchDock()
        // Screen plugged/unplugged, lid closed, arrangement or resolution changed.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.moveToTargetScreen(choice: AppState.shared.islandDisplay) }
        }
    }

    // MARK: - Screen choice

    func moveToTargetScreen(choice: IslandDisplayChoice) {
        guard !inAttachDrag, attachDragStart == nil else { return }
        relocate(to: Self.targetScreen(for: choice))
    }

    /// Recomputes the resting geometry for `screen` and moves the panel to its top centre, or to
    /// the corner the island lives in.
    /// Always re-applied, even on the same screen: its menu bar or resolution may have changed.
    func relocate(to screen: NSScreen) {
        guard let panel = window as? IslandPanel else { return }
        Self.use(screen)
        let geometry = Self.restingGeometry(for: screen)
        notchW = geometry.width
        notchH = geometry.height
        hasNotch = geometry.hasNotch
        panel.notchWidth  = notchW
        panel.notchHeight = notchH
        panel.colorSpace = screen.colorSpace
        AppState.shared.notchWidth  = notchW
        AppState.shared.notchHeight = notchH
        AppState.shared.hasNotch = hasNotch
        IslandPlacement.topGap = hasNotch ? 0 : IslandScreenGeometry.islandGap
        Self.currentScreen = screen

        let size = panel.frame.size
        let origin = state.islandPlacement.panelOrigin(screen: screen.frame, visible: screen.visibleFrame,
                                                       panelSize: size)
        Self.panelFrame = NSRect(origin: origin, size: size)
        panel.setFrame(Self.panelFrame, display: true)
        // notchWidth/hasNotch are not @Published: tell the views to resize the island.
        NotificationCenter.default.post(name: .islandScreenChanged, object: nil)
        state.objectWillChange.send()
    }

    /// Follow-the-mouse mode: hop to the cursor's screen while the island is not open,
    /// so an approval or a chat never jumps away mid-click.
    func followMouseIfNeeded(_ mouse: NSPoint) {
        guard state.islandDisplay == .followMouse,
              state.mode != .expanded, !inAttachDrag, attachDragStart == nil, moveStart == nil else { return }
        if let current = Self.currentScreen, current.frame.contains(mouse) { return }
        guard let target = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
              target != Self.currentScreen else { return }
        relocate(to: target)
    }

    // MARK: - FSM wiring

    func wireFSM() {
        // Apply the persisted preference immediately and keep live edits in sync.
        autoCloseSubscription = state.$autoCloseInterval.sink { [weak self] delay in
            self?.fsm.homeToPetitDelay = delay
        }
        absenceSubscription = state.$absenceInterval.sink { [weak self] delay in
            self?.fsm.petitToHiddenDelay = delay
        }
        // Unlocked, it waits for a click: opening under the pointer, it could not be taken.
        openOnHoverSubscription = state.$openOnHover.combineLatest(NotchPosition.shared.$locked).sink { [weak self] on, locked in
            self?.fsm.openOnHover = on && locked
        }

        fsm.onTransition = { [weak self] from, to in
            guard let self else { return }
            switch to {
            case .hidden:
                self.setMode(.hidden)

            case .petit:
                if from == .coucou {
                    // Fire interrupt first so canvas collapse starts before mode change
                    NotificationCenter.default.post(name: .greetingInterrupt, object: nil)
                } else if from == .hidden {
                    if self.silentNextReveal {
                        self.silentNextReveal = false
                    } else {
                        SoundEngine.shared.play("peek")
                    }
                } else if from == .listening {
                    // Voice session ended — no peek sound, just compact
                    #if !APPSTORE
                    VoiceEngine.shared.cancelListening()
                    #endif
                }
                // setMode BEFORE changing view: onChange(of: state.view) guards on .expanded,
                // so setting view while already compact won't trigger a spurious open animation.
                self.setMode(.compact)
                // Reset view when leaving .coucou or .listening so stale views
                // (e.g. .voiceResult) never linger on a collapsed island.
                if from == .coucou || from == .listening { self.state.view = self.defaultView() }
                // Start 60s hide timer if mouse is not currently over the island
                if !self.wasInIsland { self.fsm.mouseLeft() }

            case .home:
                self.expand(to: self.defaultView())
                // Start collapse timer if mouse not currently hovering
                if !self.wasInIsland {
                    self.fsm.mouseLeft()
                }

            case .coucou:
                self.expand(to: .greeting)

            case .listening:
                // Island stays compact; caption panel handles display.
                #if !APPSTORE
                let screen = IslandWindowController.islandScreen()
                VoiceCaptionManager.shared.show(on: screen, notchHeight: AppState.shared.notchHeight)
                #endif
            }
        }

        // FSM observes greetComplete notification
        NotificationCenter.default.addObserver(
            forName: .greetComplete, object: nil, queue: .main
        ) { [weak self] _ in
            self?.fsm.greetComplete()
        }

        // FSM keeps closed notch gently visible for music, active AI pages, low-battery alerts, or idle Mark on notch Macs
        fsm.keepPetitVisible = {
            !IslandPlacement.current.isCorner && (
                AppState.shared.hasNotch || IslandPlacement.current == .edge
                || NotchMediaCenter.shared.closedState.hasTrack
                || AIUsageManager.shared.isAIPageActive
                || NotchBatteryMonitor.shared.lowBatteryAlertVisible
            )
        }

        // Pin / Screen share / KeePass / Approval / Mail / WhatsApp hold island open
        #if !APPSTORE
        fsm.isHeldOpen = {
            AppState.shared.isPinned
            || AppState.shared.pendingApproval != nil
            || AppState.shared.pendingQuestion != nil
            || AppState.shared.voiceMailDraft != nil
            || ScreenShareManager.shared.showPrivacyPrompt
            || KeePassManager.shared.pendingAssociation != nil
            || KeePassManager.shared.pendingPasskey != nil
            || KeePassManager.shared.browserUnlockReason != nil
            || KeePassManager.shared.isAwaitingBrowserFollowup
            || ClipboardManager.shared.isAuthenticating
        }
        #else
        fsm.isHeldOpen = {
            AppState.shared.isPinned
            || AppState.shared.pendingApproval != nil
            || AppState.shared.pendingQuestion != nil
            || AppState.shared.voiceMailDraft != nil
            || ScreenShareManager.shared.showPrivacyPrompt
            || KeePassManager.shared.pendingAssociation != nil
            || KeePassManager.shared.pendingPasskey != nil
            || KeePassManager.shared.browserUnlockReason != nil
            || KeePassManager.shared.isAwaitingBrowserFollowup
            || ClipboardManager.shared.isAuthenticating
        }
        #endif

        state.$isPinned
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] pinned in
                guard let self else { return }
                if !pinned && self.state.mode == .expanded && !self.wasInIsland {
                    self.fsm.mouseLeft()
                }
            }
            .store(in: &cancellables)

        state.$isSplitMode
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if self.state.mode == .expanded && self.state.isInteractiveInputView {
                    self.islandPanel.makeKey()
                }
            }
            .store(in: &cancellables)

        // Voice: wake phrase detected → open listening island
        #if !APPSTORE
        NotificationCenter.default.addObserver(
            forName: .voiceWoke, object: nil, queue: .main
        ) { [weak self] note in
            let isDirect = (note.object as? String) == "direct"
            Task { @MainActor [weak self] in
                // Genuine wake phrase (not programmatic re-listen) → clear any pending question
                AppState.shared.voiceActive = true
                AppState.shared.voiceSubState = .listening
                self?.voiceContextExpiry?.cancel()
                if !isDirect {
                    VoiceActionRunner.shared.pendingQuestion = nil
                    // The island stays compact now: the tick says "I heard OK Nook".
                    if AppState.shared.soundEnabled { SoundEngine.shared.play("tick") }
                }
                self?.fsm.voiceWoke()
            }
        }
        // Voice: command session ended — run intent, show result for 2 s, then collapse.
        NotificationCenter.default.addObserver(
            forName: .voiceFinished, object: nil, queue: .main
        ) { [weak self] note in
            let transcript = note.object as? String ?? ""
            Task { @MainActor [weak self] in
                guard let self else { return }
                if transcript.isEmpty {
                    if VoiceActionRunner.shared.isMailInProgress {
                        // Silence during the voice email: "no attachment" → the card opens,
                        // or the mail is cancelled. Say it, like any other answer.
                        let result = await VoiceActionRunner.shared.handleAnswer(
                            "", availablePills: PillCatalog.available)
                        VoiceCaptionManager.shared.appendResponse(result.message)
                        AppState.shared.voiceResult = result
                        self.speakAndContinueConversation(result)
                    } else if VoiceActionRunner.shared.pendingQuestion != nil {
                        // Re-listen timed out with no answer → show cancellation message
                        let result = await VoiceActionRunner.shared.handleAnswer(
                            "", availablePills: PillCatalog.available)
                        AppState.shared.voiceResult = result
                        self.expand(to: .voiceResult)
                        self.scheduleVoiceDismiss(delay: 1.5)
                    } else if self.isInConversation {
                        // No answer to Coucou's question: stop listening.
                        self.closeVoiceTurn()
                    } else {
                        self.fsm.voiceFinished()
                    }
                } else {
                    await self.handleVoiceCommand(transcript)
                }
            }
        }
        #endif
    }

    // MARK: - Polling loop
    // 60 Hz while the island is on screen, Mochi is on the desktop, a drag is under way or the
    // pointer is near the island; 8 Hz (with timer tolerance) while it is hidden and the pointer
    // is elsewhere, so a hidden island costs next to nothing (CLAUDE.md: 0 % CPU when hidden).

    static let fastPoll: TimeInterval = 1.0 / 60.0
    /// Mochi held by the pointer: 120 Hz, so he glides on a ProMotion screen.
    static let dragPoll: TimeInterval = 1.0 / 120.0
    static let nearPoll: TimeInterval = 1.0 / 20.0
    static let idlePoll: TimeInterval = 1.0 / 8.0
    var pollInterval: TimeInterval = 0

    /// Screen asleep or locked: nothing to hover, the poll stops entirely.
    var screenOff = false

    func startPolling(interval: TimeInterval = IslandWindowController.fastPoll) {
        frameTimer?.invalidate()
        frameTimer = nil
        pollInterval = interval
        guard !screenOff else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            // Scheduled on the main run loop: already on the main actor, no Task per tick.
            MainActor.assumeIsolated { self?.pollFrame() }
        }
        // A few ms of slack lets macOS group our wakeups with others; hover is unaffected.
        timer.tolerance = interval == Self.idlePoll ? 0.04 : interval == Self.nearPoll ? 0.01 : 0.004
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    /// Picks the polling rate for the next ticks (see startPolling).
    /// Three rates for a hidden or resting island: 60 Hz close to the island itself, 20 Hz in the
    /// wide band around the panel (a pointer flicked up still reaches the close zone
    /// within one tick), 8 Hz elsewhere. Before, the whole band ran at 60 Hz, so a hidden
    /// island polled at 60 Hz most of the time. Desktop Mochi has its own poll.
    func adjustPollRate(mouse: NSPoint, panelFrame: NSRect, islandRect: NSRect) {
        let island = islandRect.offsetBy(dx: panelFrame.minX, dy: panelFrame.minY)
        let nearIsland = island.insetBy(dx: -200, dy: -160).contains(mouse)
        let inBand = panelFrame.insetBy(dx: -120, dy: -120).contains(mouse)
        // The resting (compact) island is treated like the hidden one: Mochi reads the
        // pointer itself every frame, so only hover and clicks need this poll, and those
        // only near the island. 60 Hz while open, dragging or close to it.
        let busy = state.mode == .expanded || inAttachDrag || attachDragStart != nil
            || fsm.state == .home || fsm.state == .coucou || fsm.state == .listening || nearIsland
        let wanted = inAttachDrag ? Self.dragPoll : busy ? Self.fastPoll : inBand ? Self.nearPoll : Self.idlePoll
        if wanted != pollInterval { startPolling(interval: wanted) }
    }

    func pollFrame() {
        guard let panel = window as? IslandPanel else { return }

        let mouse = NSEvent.mouseLocation
        followMouseIfNeeded(mouse)

        // Convert mouse to panel-local coords (macOS: origin bottom-left)
        let pf = panel.frame
        let local = CGPoint(x: mouse.x - pf.minX, y: mouse.y - pf.minY)

        // Island rect in panel coords
        let islandRect = panel.currentIslandFrame(nw: notchW, nh: notchH)
        // On a screen without a notch, the resting bar must not intercept clicks
        // in the app window immediately below the menu bar.
        var hoverRect = !hasNotch && state.mode != .expanded
            ? islandRect : islandRect.insetBy(dx: -6, dy: -6)
        // Compact in a corner with the pills out of the tile: they count as the island.
        let placement = state.islandPlacement
        if placement.isCorner && state.mode == .compact && state.cornerPeek {
            let n = CornerBubbles.count(state)
            if n > 0 {
                let b = placement.bubblesRect(count: n)   // tile coordinates, y down
                hoverRect = hoverRect.union(CGRect(x: islandRect.minX + b.minX, y: islandRect.maxY - b.maxY,
                                                   width: b.width, height: b.height))
            }
        }
        if let below = FloatingButtons.shared.area(island: islandRect) { hoverRect = hoverRect.union(below) }
        let popupOpen = isAnyPopupMenuOpen()
        let inIsland = hoverRect.contains(local) || popupOpen
        // On a button beside the closed notch: it takes the click, but the notch doesn't open.
        let onBeside = FloatingButtons.shared.besideAreas(island: islandRect).contains { $0.contains(local) }
        let peek = placement.isCorner && state.mode == .compact && inIsland
        if state.cornerPeek != peek { state.cornerPeek = peek }

        // Toggle click-through (keep active during pending clicks, drags, or SwiftUI menu popups)
        let shouldAcceptMouse = inIsland || onBeside || pendingIslandClick || inAttachDrag || attachDragStart != nil || moveStart != nil || popupOpen
        if panel.ignoresMouseEvents == shouldAcceptMouse {
            panel.ignoresMouseEvents = !shouldAcceptMouse
            if shouldAcceptMouse, let cv = panel.contentView {
                panel.invalidateCursorRects(for: cv)
            }
        }

        // Mouse in desktop space (y-down from the menu-bar screen top) for Bot look-at
        let newPos = DesktopSpace.topDown(mouse, desktopTop: Self.desktopTop)
        let cur = AppState.shared.mousePosition
        if abs(newPos.x - cur.x) > 1 || abs(newPos.y - cur.y) > 1 {
            AppState.shared.mousePosition = newPos
        }

        // AppState can hide the island by itself (last task ended): keep the FSM in step.
        if state.mode == .hidden && fsm.state == .petit { fsm.hiddenExternally() }

        // Feed FSM hover enter/leave
        // Update the hit test before feeding the FSM: its transitions read wasInIsland
        // (a hover-opened island must not start its close timer while the pointer is on it).
        let captureBusy = ScreenshotOverlayManager.shared.isPreparingOrCapturing
        let previouslyInIsland = wasInIsland
        wasInIsland = inIsland
        if inIsland && !previouslyInIsland {
            #if !APPSTORE
            // A window is being dragged to the notch: it shows where to put it instead of opening.
            if WindowSnap.shared.isOpen { wasInIsland = false; return }
            #endif
            guard !inAttachDrag, !NotchPosition.shared.moving, !captureBusy else { return }
            // If in coucou: tell greeting to stay open (tc → infinity)
            if fsm.state == .coucou {
                NotificationCenter.default.post(name: .greetingHover, object: nil)
            }
            fsm.mouseEntered()
        }
        if !inIsland && previouslyInIsland {
            fsm.mouseLeft()
        }

        // Bot-head hover (love emote)
        let overBot = !captureBusy && state.mode == .expanded && state.stateOverride == nil && isBotHit(local)
        if overBot && !botHovering { botHoverIn(mousePos: NSEvent.mouseLocation) }
        if !overBot && botHovering { botHoverOut() }
        botHovering = overBot
        // The pointer on Mochi (or on the resting island): the line about the Mac shows under it.
        let vitalsHover = !captureBusy && ((state.mode == .compact && inIsland) || overBot)
        if MachineVitals.shared.hovered != vitalsHover { MachineVitals.shared.hovered = vitalsHover }
        if botHovering {
            let m = NSEvent.mouseLocation
            let dist = hypot(m.x - botHoverStartPos.x, m.y - botHoverStartPos.y)
            if dist > 40 {
                botHoverStartPos = m
                botHoverTimer?.cancel()
                scheduleLoveTimer()
            }
        }

        // Ghost Mochi follows cursor + window highlight during drag (60 Hz, no throttle)
        if inAttachDrag {
            updateDragGhost()
            updateWindowHighlight()
        }

        adjustPollRate(mouse: mouse, panelFrame: pf, islandRect: islandRect)
    }

    /// Screen asleep or locked: stop polling; back at the idle rate when it wakes.
    func observeScreenForPolling() {
        let ws = NSWorkspace.shared.notificationCenter
        let dc = DistributedNotificationCenter.default()
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.pausePollingForScreenOff() }
        }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.resumePollingAfterScreenOff() }
        }
        dc.addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.pausePollingForScreenOff() }
        }
        dc.addObserver(forName: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.resumePollingAfterScreenOff() }
        }
    }

    func pausePollingForScreenOff() {
        screenOff = true
        frameTimer?.invalidate()
        frameTimer = nil
    }

    func resumePollingAfterScreenOff() {
        guard screenOff else { return }
        screenOff = false
        startPolling(interval: Self.idlePoll)
    }

    var lastMouse: CGPoint = .zero
    var lastHighlightMouse: CGPoint = .zero
    var lastHighlightScan: CFTimeInterval = 0

    // MARK: - Bot-head hover (love emote — mirrors prototype botHover())

    func botHoverIn(mousePos: CGPoint) {
        guard state.mode == .expanded, state.stateOverride == nil else { return }
        guard CACurrentMediaTime() - lastLoveTime > 6 else { return }
        botHoverStartPos = mousePos
        NotificationCenter.default.post(name: .botBlink, object: nil)
        NotificationCenter.default.post(name: .botSetTgEs, object: CGFloat(1.08))
        SoundEngine.shared.play("hover")
        scheduleLoveTimer()
    }

    func botHoverOut() {
        botHoverTimer?.cancel()
        NotificationCenter.default.post(name: .botSetTgEs, object: CGFloat(1))
    }

    func scheduleLoveTimer() {
        botHoverTimer?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.botHovering, self.state.stateOverride == nil else { return }
            guard CACurrentMediaTime() - self.lastLoveTime > 6 else { return }
            self.lastLoveTime = CACurrentMediaTime()
            NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.love)
            SoundEngine.shared.play("love")
        }
        botHoverTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.9, execute: item)
    }

    func scheduleHover(after delay: TimeInterval, action: @escaping () -> Void) {
        hoverTimer?.cancel()
        let item = DispatchWorkItem(block: action)
        hoverTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    // MARK: - Mode transitions

    func modeLevel(_ m: IslandMode) -> Int {
        switch m { case .hidden: return 0; case .compact: return 1; case .expanded: return 2 }
    }

    func setMode(_ mode: IslandMode) {
        let prev = state.mode
        guard mode != prev else { return }
        let shrinking = modeLevel(mode) < modeLevel(prev)
        let anim: Animation = shrinking
            ? .spring(response: 0.45, dampingFraction: 1.0, blendDuration: 0)
            : .spring(response: 0.42, dampingFraction: 0.8, blendDuration: 0)
        withAnimation(anim) { state.mode = mode }
        if mode != .expanded {
            NotchCameraManager.shared.collapseIfNeeded()
        }
        if mode == .expanded {
            SoundEngine.shared.play("open")
            ScreenShareManager.shared.applyPrivacyToAllWindows()
        }
        if prev == .expanded {
            SoundEngine.shared.play("close")
            if fsm.isHeldOpen?() != true { state.isPinned = false }
            HookServer.shared.restoreAlertFocus()
        }
    }

    func expand(to view: IslandView) {
        if state.mode == .expanded {
            if state.view != view {
                let order = IslandView.swipeOrder
                if let fromIdx = order.firstIndex(of: state.view),
                   let toIdx = order.firstIndex(of: view) {
                    state.swipeDirection = toIdx >= fromIdx ? 1 : -1
                }
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    state.view = view
                }
            }
        } else {
            state.view = view
            setMode(.expanded)
        }
        if state.isInteractiveInputView && !islandPanel.isKeyWindow {
            islandPanel.makeKey()
        }
        ScreenShareManager.shared.applyPrivacyToAllWindows()
        state.lastActivity = .now
    }

    func collapse(allowPendingApproval: Bool = false, force: Bool = false) {
        if allowPendingApproval && state.view == .passkeyPrompt {
            let kp = KeePassManager.shared
            if kp.pendingPasskey != nil || kp.pendingAssociation != nil || kp.browserUnlockReason != nil || kp.isAwaitingBrowserFollowup {
                kp.cancelBrowserPrompts()
            }
        }
        let keepsApprovalPending = allowPendingApproval && state.pendingApproval != nil
        if !force {
            guard fsm.isHeldOpen?() != true || keepsApprovalPending else { return }
        }
        if force || !keepsApprovalPending { state.isPinned = false }
        hoverTimer?.cancel()
        pendingIslandClick = false
        attachDragStart = nil
        inAttachDrag = false
        threeFingerSwipe.reset()
        finishedPinTimer?.cancel()
        #if !APPSTORE
        VoiceSpeaker.shared.stop()
        if isInConversation || AppState.shared.voiceActive {
            // Closing the island ends the voice exchange (speech was just cut, so its
            // "finished" callback will not come): reset everything that it would have.
            isInConversation = false
            voiceResultWork?.cancel()
            voiceResultWork = nil
            VoiceEngine.shared.endConversation()
            VoiceCaptionManager.shared.hide(after: 0)
            AppState.shared.voiceResult = nil
            AppState.shared.voiceActive = false
        }
        #endif
        // Keep the FSM in step with what is on screen (home/coucou → petit now).
        fsm.collapse()
        setMode(.compact)
        NotchCameraManager.shared.collapseIfNeeded()
        window?.resignKey()
    }


}

extension IslandWindowController {
    // MARK: - Window context at screen point (for drag-attach)

    func windowContextAtPoint(_ screenPoint: NSPoint) -> PromptContext? {
        let screen = window?.screen ?? NSScreen.main
        // CGWindowList uses top-left origin; NSEvent.mouseLocation uses bottom-left
        let screenMaxY = screen?.frame.maxY ?? NSScreen.main!.frame.maxY
        let cgPoint = CGPoint(x: screenPoint.x, y: screenMaxY - screenPoint.y)

        guard let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return nil }

        let ourBundle = Bundle.main.bundleIdentifier ?? ""

        for info in windowList {
            guard let b = info[kCGWindowBounds as String] as? [String: Any],
                  let x = b["X"] as? CGFloat, let y = b["Y"] as? CGFloat,
                  let w = b["Width"] as? CGFloat, let h = b["Height"] as? CGFloat else { continue }
            guard CGRect(x: x, y: y, width: w, height: h).contains(cgPoint) else { continue }

            let pid = info[kCGWindowOwnerPID as String] as? pid_t ?? 0
            guard let app = NSRunningApplication(processIdentifier: pid),
                  app.bundleIdentifier != ourBundle,
                  app.activationPolicy == .regular else { continue }

            return WindowContextCapture.captureActive(from: app)
        }
        return nil
    }

    // MARK: - Coordinate conversion: window (AppKit, y-up) → island coords (y-down, 0,0 = island top-left)

    func windowToIsland(_ loc: CGPoint) -> CGPoint {
        let island = islandPanel.currentIslandFrame(nw: notchW, nh: notchH)
        let panelW = window?.frame.width  ?? 720
        let islandLeft = AppState.shared.islandPlacement != .notch
            ? island.minX : (panelW - IslandConst.expandedWidth) / 2
        return CGPoint(
            x: loc.x - islandLeft,
            y: island.maxY - loc.y           // AppKit y is from bottom; island y from top
        )
    }

    // MARK: - Helpers

    func defaultView() -> IslandView {
        if state.pendingApproval != nil { return .approval }
        if state.pendingQuestion != nil { return .question }
        #if !APPSTORE
        if state.pendingQuestion == nil, MacUpdater.shared.hintActive {
            MacUpdater.shared.prepareCard()
            return .update
        }
        #endif
        // The page the user was on when the notch closed, whatever the agents do meanwhile.
        return state.lastUserView
    }

    func baseMode() -> IslandMode {
        guard state.isPresent else { return .hidden }
        if !state.tasks.isEmpty { return .compact }
        if fsm.keepPetitVisible?() == true { return .compact }
        return .hidden
    }

    // MARK: - Activity reset (call on any user interaction in island)

    func resetActivity() {
        state.lastActivity = .now
    }

    // MARK: - Finished task pin (5.2s)

    func pinForFinished(taskId: String) {
        state.isPinned = true
        finishedPinTimer?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.state.removeTask(id: taskId)
            self.state.isPinned = false
            self.collapse()
        }
        finishedPinTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.2, execute: item)
    }

    // MARK: - Dizzy recovery (triggered by BotEngine.slap via .botDizzy)

    func handleDizzy() {
        let prevView = state.view
        state.stateOverride = .dizzy
        expand(to: .confused)
        confusedRecoveryTimer?.cancel()
        let recovery = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.state.stateOverride = nil
            if self.state.view == .confused {
                let fallback = self.state.tasks.isEmpty ? IslandView.empty : .overview
                self.state.view = (prevView == .confused) ? fallback : prevView
            }
            NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.happy)
        }
        confusedRecoveryTimer = recovery
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.3, execute: recovery)
    }

    // MARK: - Bot hit test (for slap trigger)

    func isBotHit(_ windowPoint: CGPoint) -> Bool {
        let s = AppState.shared
        let panelH = window?.frame.height ?? 320
        let panelW = window?.frame.width  ?? 720
        let (islandW, fixedH) = islandSize(mode: s.mode, view: s.view,
                                            progress: s.uploadProgress, nw: notchW, nh: notchH)
        // Chat view resizes dynamically — must match IslandContainer.chatPromptHeight
        let islandH: CGFloat
        if s.mode == .expanded && s.view == .prompt {
            let base: CGFloat = 240
            let perMsg: CGFloat = 40
            islandH = min(300, base + CGFloat(s.chatHistory.count) * perMsg)
        } else {
            islandH = fixedH
        }
        let rect = s.islandPlacement.islandRect(panelSize: CGSize(width: panelW, height: panelH),
                                                size: CGSize(width: islandW, height: islandH))
        let (cx, cy, diameter, _) = botPosition(mode: s.mode, view: s.view,
                                                  islandW: islandW, islandH: islandH,
                                                  uploadProgress: s.uploadProgress, hasNotch: s.hasNotch)
        let radius = (diameter / 0.6) / 2
        // botPosition cy is from island TOP; panel AppKit coords have y=0 at bottom
        // (the island's top is the panel's top at the notch, lower in a bottom corner).
        let botX = rect.minX + cx
        let botY = rect.maxY - cy
        let dx = windowPoint.x - botX
        let dy = windowPoint.y - botY
        return dx*dx + dy*dy <= radius * radius
    }

    // MARK: - Notch detection (static)

    static func notchScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 }
    }

    /// Top of the menu-bar screen in AppKit coordinates: origin of `DesktopSpace`.
    static var desktopTop: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }

    /// Mochi's look target from the current mouse position (see the mouse-moved monitors).
    static func trackMouseLook() {
        let app = AppState.shared
        guard app.mode != .hidden || app.mochiOnDesktop else { return }
        let pos = DesktopSpace.topDown(NSEvent.mouseLocation, desktopTop: desktopTop)
        let cur = app.mousePosition
        if abs(pos.x - cur.x) > 1 || abs(pos.y - cur.y) > 1 { app.mousePosition = pos }
    }

    /// Screen the island currently sits on (Settings window, desktop Mochi flights).
    private(set) static var currentScreen: NSScreen?
    /// The island panel's frame on the screen (set where it is placed).
    private(set) static var panelFrame: NSRect = .zero

    /// The island's rect on the screen for an island of `size` (AppKit, y up).
    static func islandScreenRect(size: CGSize) -> CGRect {
        AppState.shared.islandPlacement.islandRect(panelSize: panelFrame.size, size: size)
            .offsetBy(dx: panelFrame.minX, dy: panelFrame.minY)
    }

    /// Where Mochi leaves from and flies back to (a square of side `s`): the top centre at the
    /// notch, the resting island in a corner.
    static func homeOrigin(size s: CGFloat) -> NSPoint {
        let app = AppState.shared
        guard app.islandPlacement != .notch else {
            let f = islandScreen().frame
            return NSPoint(x: f.midX - s / 2, y: f.maxY - s)
        }
        let closed = islandSize(mode: .compact, view: .overview, nw: app.notchWidth, nh: app.notchHeight)
        let r = islandScreenRect(size: CGSize(width: closed.0, height: closed.1))
        return NSPoint(x: r.midX - s / 2, y: r.midY - s / 2)
    }

    /// The resting island for `screen`: the notch's size at the notch, or the small bar of a
    /// screen without a notch when the island lives in a corner (it floats, Mochi in sight).
    static func restingGeometry(for screen: NSScreen) -> IslandScreenGeometry {
        if AppState.shared.islandPlacement == .edge { return .onEdge }
        guard AppState.shared.islandPlacement.isCorner else { return screenGeometry(for: screen) }
        return IslandScreenGeometry(screenWidth: screen.frame.width, safeAreaTop: 0,
                                    auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil,
                                    menuBarHeight: NSStatusBar.system.thickness)
    }

    /// What the placement on an edge is worked out from.
    private static func use(_ screen: NSScreen) {
        let real = screenGeometry(for: screen)
        IslandPlacement.screen = screen.frame
        IslandPlacement.realNotch = real.hasNotch ? CGSize(width: real.width, height: real.height) : .zero
        IslandPlacement.dockBar = dockBar(on: screen)
    }

    /// The Dock's bar when it is at the bottom of `screen` and always shown: the room the Mac keeps
    /// for it, its bar being the icons and a little margin around them.
    static func dockBar(on screen: NSScreen) -> (gap: CGFloat, height: CGFloat)? {
        let dock = UserDefaults(suiteName: "com.apple.dock")
        guard (dock?.string(forKey: "orientation") ?? "bottom") == "bottom", dock?.bool(forKey: "autohide") != true else { return nil }
        let room = screen.visibleFrame.minY - screen.frame.minY
        guard room > 20 else { return nil }
        let tile = CGFloat(dock?.object(forKey: "tilesize") as? Double ?? 48)
        let height = min(room, tile + 16)
        return (room - height, height)
    }

    /// The Dock may change size without the screen telling: looked at now and then, only while
    /// the notch sits at the bottom.
    func watchDock() {
        dockWatch?.invalidate()
        dockWatch = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, AppState.shared.islandPlacement == .edge, IslandPlacement.spot.edge == .bottom else { return }
                let screen = Self.islandScreen()
                let bar = Self.dockBar(on: screen)
                if bar?.gap != IslandPlacement.dockBar?.gap || bar?.height != IslandPlacement.dockBar?.height {
                    self.relocate(to: screen)
                }
            }
        }
        dockWatch?.tolerance = 1
    }

    static func islandScreen() -> NSScreen {
        if let s = currentScreen, NSScreen.screens.contains(s) { return s }
        return notchScreen() ?? NSScreen.main!
    }

    /// Screen matching the user's choice; falls back to the notch screen, then the main one.
    static func targetScreen(for choice: IslandDisplayChoice) -> NSScreen {
        let screens = NSScreen.screens
        let mouse = NSEvent.mouseLocation
        let candidates = screens.map {
            IslandDisplayCandidate(uuid: displayUUID($0), hasNotch: $0.safeAreaInsets.top > 0,
                                   containsMouse: $0.frame.contains(mouse))
        }
        if let i = IslandDisplayResolver.index(for: choice, in: candidates) { return screens[i] }
        return notchScreen() ?? NSScreen.main ?? screens[0]
    }

    /// Stable display UUID (the NSScreenNumber can change after a reboot or a replug).
    static func displayUUID(_ screen: NSScreen) -> String? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let number = screen.deviceDescription[key] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
        else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    static func screenGeometry(for screen: NSScreen) -> IslandScreenGeometry {
        let visibleMenuBarHeight = screen.frame.maxY - screen.visibleFrame.maxY
        // visibleFrame includes the menu bar only while it is visible. Keep a
        // small resting bar when menus auto-hide or the app is in full screen.
        let menuBarHeight = visibleMenuBarHeight > 0
            ? visibleMenuBarHeight : NSStatusBar.system.thickness
        return IslandScreenGeometry(
            // `nook.demo.noNotch` films the Dynamic Island on a Mac that has a notch
            screenWidth: screen.frame.width,
            safeAreaTop: UserDefaults.standard.bool(forKey: "nook.demo.noNotch") ? 0 : screen.safeAreaInsets.top,
            auxiliaryLeftWidth: screen.auxiliaryTopLeftArea?.width,
            auxiliaryRightWidth: screen.auxiliaryTopRightArea?.width,
            menuBarHeight: menuBarHeight
        )
    }

    nonisolated func cleanup() {
        // Called explicitly before release if needed
    }

}
