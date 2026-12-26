import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem?
    private(set) var islandController: IslandWindowController?
    private var demoMenuItem: NSMenuItem?
    private var clipMenuItem: NSMenuItem?
    private var menuAvatarIslandItem: NSMenuItem?
    private var menuAvatarModulesItem: NSMenuItem?
    private var avatarNameWatch: AnyCancellable?
    #if !APPSTORE
    private var updateMenuItem: NSMenuItem?
    private var updateMenuSeparator: NSMenuItem?
    private var updateHintWatch: AnyCancellable?
    #endif

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Before any text is drawn: Nook's language can then change without relaunching.
        _ = LiveLanguage.shared
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ignore SIGPIPE — prevents crash when nb-hook closes socket before we write response
        signal(SIGPIPE, SIG_IGN)
        #if !APPSTORE
        OnboardingCenter.shared.noteLaunch()
        WhatsNewCenter.shared.noteLaunch()
        #endif
        // Warm up Keychain cache on main thread BEFORE any poller or view touches it
        _ = KeychainStore.shared
        // Which plugins are installed and which of their features may run
        _ = PluginRegistry.shared
        // Mark runs cleanly in background (accessory) until the user opens the Hub window
        #if APPSTORE
        NSApp.setActivationPolicy(.accessory)
        #else
        NSApp.setActivationPolicy(FlowHubController.showInDock ? .regular : .accessory)
        #endif

        // Start Mark core modules
        _ = HotkeyManager.shared
        _ = ActivityFeedManager.shared
        _ = ClipboardManager.shared
        _ = NotesManager.shared
        _ = AudioManager.shared
        LiveCodeFeed.shared.checkRest()
        _ = NowPlayingManager.shared
        _ = NotchMediaCenter.shared
        _ = NotchCalendarManager.shared
        SideNotch.shared.start()
        _ = NotchClock.shared
        _ = NotchCameraManager.shared
        _ = NotchBatteryMonitor.shared
        _ = QuickToolsManager.shared
        _ = ArgosTranslateService.shared
        _ = KeePassManager.shared
        _ = FeatureConfigManager.shared
        _ = ScreenShareManager.shared
        _ = ReplayBufferManager.shared
        _ = AIUsageManager.shared
        // Stops a plugin's work the moment it is removed, wakes it when it is added
        PluginLifecycle.shared.start()
        FeatureConfigManager.shared.syncEnabledModulesOnStartup()
        SystemMonitorManager.shared.runAutoLaunchOnStartupIfNeeded()

        setupMenuBarItem()
        setupIsland()
        avatarNameWatch = FeatureConfigManager.shared.$avatarName
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshMenuBarAvatarTitles() }
            }

        // Start Coucou modules
        MachineVitals.shared.start()
        #if !APPSTORE
        // ClipboardManager.shared owns pasteboard history; avoid duplicate ClipKeeper polling.
        if NookTouchBar.isAvailable {
            NotificationCenter.default.addObserver(self, selector: #selector(openNotchPage), name: .nookOpenNotch, object: nil)
            NookTouchBar.shared.start()
        }
        #endif

        // `-nook.showInstaller YES` at launch shows the installer again, without forgetting setup.
        if UserDefaults.standard.bool(forKey: "nook.showInstaller") {
            #if !APPSTORE
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { PluginInstallerController.shared.show() }
            #endif
        } else if !FeatureConfigManager.shared.hasCompletedSetup {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                #if !APPSTORE
                // Choose the plugins, give their permissions, install: before anything else.
                PluginInstallerController.shared.show()
                #else
                MarkWelcomeController.shared.show()
                #endif
            }
        } else {
            #if !APPSTORE
            if FlowHubController.openAtLaunch && !FlowHubController.launchedAtLogin() {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(600))
                    FlowHubController.shared.show()
                }
            }
            #endif
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AudioManager.shared.teardownAllTaps()
        SystemMonitorManager.shared.releaseAssertions()
        ArgosTranslateService.shared.terminateDaemon()
        KeePassDaemonBridge.shared.shutdown()
        #if !APPSTORE
        MenuBarManager.shared.stop()
        NoteTaker.shared.shutdown()
        SystemMute.shared.releaseNow()
        // A checked update waiting: it takes this Nook's place for the next launch.
        MacUpdater.shared.installOnQuit()
        #endif
        DemoEngine.shared.stop()
        HotKeyCenter.shared.unregisterAll()
    }

    /// The Dock's Quitter while the Hub is open closes the Hub only. A quit from the menu bar,
    /// an update, or the Mac logging out still quits.
    private var hubClosedByQuit = Date.distantPast

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        #if !APPSTORE
        if let event = NSAppleEventManager.shared().currentAppleEvent,
           event.eventClass == AEEventClass(kCoreEventClass), event.eventID == AEEventID(kAEQuitApplication),
           event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) == nil,
           FlowHubController.shared.isWindowVisible,
           Date().timeIntervalSince(hubClosedByQuit) > 10 {
            // A second Quitter right after: that one quits.
            hubClosedByQuit = Date()
            FlowHubController.shared.hide()
            return .terminateCancel
        }
        #endif
        return .terminateNow
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        #if APPSTORE
        openIsland()
        #else
        FlowHubController.shared.show()
        #endif
        return true
    }

    #if !APPSTORE
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            let scheme = url.scheme?.lowercased()
            guard scheme == NookLink.scheme || scheme == "mark" else { continue }
            if let page = NookLink.page(for: url) {
                FlowHubController.shared.show(page)
            } else if url.host?.lowercased() != "pair" {
                FlowHubController.shared.show()
            }
        }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        add(tr("Accueil Encoche (%1$@)", FeatureConfigManager.shared.displayAvatarName), #selector(openIsland))
        add("Nook Hub — Flow", #selector(openFlowHub))
        add("Nook Hub — Notetaker", #selector(openFlowNotes))
        add(NoteTaker.shared.isRecording ? tr("Arrêter enregistrement appel") : tr("Enregistrer un appel"),
            #selector(toggleCallRecording))
        menu.addItem(.separator())
        add(tr("Ouvrir l'encoche"), #selector(openIsland))
        add(tr("Réglages…"), #selector(openSettings))
        return menu
    }

    @objc private func openFlowHub() {
        if AppState.shared.mode == .expanded { islandController?.collapse() }
        FlowHubController.shared.show(.explorer)
    }

    @objc private func openFlowNotes() {
        FlowHubController.shared.show(.notes)
    }

    @objc private func toggleCallRecording() {
        let taker = NoteTaker.shared
        if taker.isRecording {
            taker.stop()
        } else {
            FlowHubController.shared.show(.notes)
            Task { await taker.start() }
        }
    }
    #endif

    // MARK: - Menu bar

    private func setupMenuBarItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem?.button else { return }
        button.image = NSImage(named: "MenuBarIcon") ?? NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "Nook")
        button.image?.size = NSSize(width: 24, height: 18)
        button.image?.accessibilityDescription = "Nook"
        button.image?.isTemplate = true

        buildStatusMenu()

        #if !APPSTORE
        updateHintWatch = MacUpdater.shared.$hintActive
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] on in
                MainActor.assumeIsolated { self?.setMenuBarUpdateHint(on) }
            }
        #endif
    }

    /// The menu under Nook's icon, in the app's language (built again when the language changes).
    func buildStatusMenu() {
        let menu = NSMenu()
        menu.delegate = self

        #if !APPSTORE
        let updateItem = NSMenuItem(title: "", action: #selector(openUpdate), keyEquivalent: "")
        updateItem.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
        updateItem.isHidden = true
        updateMenuItem = updateItem
        menu.addItem(updateItem)
        let updateSeparator = NSMenuItem.separator()
        updateSeparator.isHidden = true
        updateMenuSeparator = updateSeparator
        menu.addItem(updateSeparator)
        #endif

        #if !APPSTORE
        menu.addItem(.sectionHeader(title: tr("Nook App (Hub complet)")))
        menu.addItem(withTitle: tr("Ouvrir Nook Hub"), action: #selector(openFlowHub), keyEquivalent: "")
        menu.addItem(withTitle: tr("Usage IA & Traduction"), action: #selector(openHubAI), keyEquivalent: "")
        menu.addItem(withTitle: tr("Presse-papier & Notes"), action: #selector(openHubClipboardNotes), keyEquivalent: "")
        menu.addItem(withTitle: tr("Captures & Clips Vidéo"), action: #selector(openHubCaptures), keyEquivalent: "")
        menu.addItem(withTitle: "Audio Studio", action: #selector(openHubAudio), keyEquivalent: "")
        menu.addItem(withTitle: tr("Mots de passe"), action: #selector(openHubKeePass), keyEquivalent: "")
        menu.addItem(withTitle: tr("Système & Cleaner"), action: #selector(openHubDevSystem), keyEquivalent: "")
        menu.addItem(.separator())
        #endif

        menu.addItem(.sectionHeader(title: tr("Actions rapides (Encoche)")))
        let avatarIsland = NSMenuItem(
            title: tr("Accueil Encoche (%1$@)", FeatureConfigManager.shared.displayAvatarName),
            action: #selector(openIsland),
            keyEquivalent: ""
        )
        menuAvatarIslandItem = avatarIsland
        menu.addItem(avatarIsland)
        let clipItem = NSMenuItem(
            title: ReplayBufferManager.shared.isDirectRecording
                ? tr("⏹ Arrêter & Sauver Clip Vidéo")
                : tr("⏺ Enregistrer Clip Vidéo (1 clic)"),
            action: #selector(toggleDirectClipRecording),
            keyEquivalent: ""
        )
        clipMenuItem = clipItem
        menu.addItem(clipItem)
        menu.addItem(withTitle: tr("Capture écran (Zone / Écrans)"), action: #selector(triggerScreenshot), keyEquivalent: "")
        menu.addItem(withTitle: tr("Capture rapide (⌘⇧2)"), action: #selector(triggerQuickCapture), keyEquivalent: "")
        menu.addItem(withTitle: tr("Pipette Couleur (HEX)"), action: #selector(triggerColorPicker), keyEquivalent: "")
        #if !APPSTORE
        menu.addItem(withTitle: tr("Enregistrer un appel (Notes)"), action: #selector(toggleCallRecording), keyEquivalent: "")
        #endif

        menu.addItem(.separator())
        let demoItem = NSMenuItem(title: tr("Mode Démo"), action: #selector(toggleDemoMode), keyEquivalent: "")
        demoMenuItem = demoItem
        menu.addItem(demoItem)
        menu.addItem(withTitle: tr("Installation & Autorisations…"), action: #selector(openHelloOnboarding), keyEquivalent: "")
        let avatarMods = NSMenuItem(
            title: tr("Modules & Mascotte (%1$@)…", FeatureConfigManager.shared.displayAvatarName),
            action: #selector(openSetupConfigurator),
            keyEquivalent: ""
        )
        menuAvatarModulesItem = avatarMods
        menu.addItem(avatarMods)
        menu.addItem(withTitle: tr("Réglages…"), action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: tr("Quitter Nook"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        statusItem?.menu = menu
    }

    #if !APPSTORE
    private func setMenuBarUpdateHint(_ on: Bool) {
        guard let button = statusItem?.button else { return }
        let size = NSSize(width: 24, height: 18)
        guard on, let base = NSImage(named: "MenuBarIcon"),
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            let icon = NSImage(named: "MenuBarIcon") ?? NSImage(systemSymbolName: "circle.fill", accessibilityDescription: "Nook")
            icon?.size = size
            icon?.isTemplate = true
            icon?.accessibilityDescription = "Nook"
            button.image = icon
            return
        }
        rep.size = size
        let rect = NSRect(origin: .zero, size: size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        base.draw(in: rect)
        NSColor(srgbRed: 0.231, green: 0.510, blue: 0.965, alpha: 1).set()
        rect.fill(using: .sourceAtop)
        NSGraphicsContext.restoreGraphicsState()
        let blue = NSImage(size: size)
        blue.addRepresentation(rep)
        blue.isTemplate = false
        blue.accessibilityDescription = "Nook"
        button.image = blue
    }
    #endif

    private func refreshMenuBarAvatarTitles() {
        let name = FeatureConfigManager.shared.displayAvatarName
        menuAvatarIslandItem?.title = "Accueil Encoche (\(name))"
        menuAvatarModulesItem?.title = "Modules & Mascotte (\(name))…"
    }

    // MARK: - Actions

    @objc private func toggleDemoMode() {
        if DemoEngine.shared.isActive { DemoEngine.shared.stop() }
        else { DemoEngine.shared.start() }
    }

    @objc private func openMenuGrid() {
        islandController?.fsm.openedExternally()
        islandController?.expand(to: .overview)
    }

    @objc private func openIsland() {
        islandController?.fsm.openedExternally()
        islandController?.expand(to: islandController?.defaultView() ?? .overview)
    }

    #if !APPSTORE
    @objc private func openNotchPage(_ note: Notification) {
        islandController?.fsm.openedExternally()
        islandController?.expand(to: note.object as? IslandView ?? islandController?.defaultView() ?? .overview)
    }

    @objc private func openHubAI() {
        if AppState.shared.mode == .expanded { islandController?.collapse() }
        FlowHubController.shared.show(.markChatAI)
    }
    @objc private func openHubClipboardNotes() {
        if AppState.shared.mode == .expanded { islandController?.collapse() }
        FlowHubController.shared.show(.markClipboard)
    }
    @objc private func openHubCaptures() {
        if AppState.shared.mode == .expanded { islandController?.collapse() }
        FlowHubController.shared.show(.captures)
    }
    @objc private func openHubAudio() {
        if AppState.shared.mode == .expanded { islandController?.collapse() }
        FlowHubController.shared.show(.markAudioMixer)
    }
    @objc private func openHubKeePass() {
        if AppState.shared.mode == .expanded { islandController?.collapse() }
        FlowHubController.shared.show(.vaultKeePass)
    }
    @objc private func openHubDevSystem() {
        if AppState.shared.mode == .expanded { islandController?.collapse() }
        FlowHubController.shared.show(.markSystem)
    }
    #endif

    @objc private func toggleDirectClipRecording() {
        ReplayBufferManager.shared.toggleDirectRecording()
    }

    @objc private func triggerScreenshot() { ScreenshotOverlayManager.shared.startCapture() }
    @objc private func triggerQuickCapture() { QuickScreenshot.shared.take() }
    @objc private func triggerColorPicker() { QuickToolsManager.shared.pickScreenColor() }

    #if !APPSTORE
    @objc private func openUpdate() { MacUpdater.shared.show() }
    #endif

    private var settingsWindow: NSWindow?
    private var setupWindow: NSWindow?

    @objc private func openHelloOnboarding() {
        #if !APPSTORE
        if AppState.shared.mode == .expanded { islandController?.collapse() }
        FlowHubController.shared.show(.setupPermissions)
        #else
        MarkWelcomeController.shared.show()
        #endif
    }

    @objc private func openSetupConfigurator() {
        #if !APPSTORE
        if AppState.shared.mode == .expanded { islandController?.collapse() }
        FlowHubController.shared.show(.modules)
        #else
        if let w = setupWindow, w.isVisible {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 500),
                           styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.title = "Configuration — Nook (\(FeatureConfigManager.shared.displayAvatarName))"
        win.appearance = NSAppearance(named: .darkAqua)
        win.contentView = NSHostingView(rootView: SetupConfiguratorView(onDone: { [weak win] in
            win?.close()
            self.setupMenuBarItem()
            self.islandController?.expand(to: .overview)
        }))
        win.center()
        win.isReleasedWhenClosed = false
        setupWindow = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        #endif
    }

    @objc private func openSettingsFromNotification(_ notification: Notification) {
        if let section = notification.object as? String {
            UserDefaults.standard.set(section, forKey: "settingsSection")
        }
        openSettings()
    }

    @objc func openSettings() {
        if AppState.shared.mode == .expanded { islandController?.collapse() }
        #if !APPSTORE
        let section = UserDefaults.standard.string(forKey: "settingsSection") ?? "general"
        FlowHubController.shared.show(HubPage.forSettings(section))
        #else
        if let w = settingsWindow, w.isVisible {
            placeBelowIsland(w)
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable],
                           backing: .buffered, defer: false)
        win.title = tr("Réglages — Nook")
        let host = NSHostingView(rootView: SettingsView())
        host.sizingOptions = [.minSize]
        win.contentView = host
        win.contentMinSize = NSSize(width: 640, height: 420)
        win.isReleasedWhenClosed = false
        placeBelowIsland(win)
        settingsWindow = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        #endif
    }

    private func placeBelowIsland(_ win: NSWindow) {
        let screen = IslandWindowController.islandScreen()
        let visible = screen.visibleFrame
        let islandBottom = screen.frame.maxY - 320 - 12
        let top = min(visible.maxY, islandBottom)
        var frame = win.frame
        frame.size.height = min(frame.height, max(top - visible.minY - 12, win.minSize.height))
        frame.origin.x = visible.midX - frame.width / 2
        frame.origin.y = max(visible.minY + 12, top - frame.height)
        win.setFrame(frame, display: true)
    }

    // MARK: - Weekly recap trigger

    func checkMondayRecap() {
        let cal = Calendar(identifier: .iso8601)
        let now = Date()
        guard cal.component(.weekday, from: now) == 2,
              cal.component(.hour,    from: now) >= 8 else { return }
        let s = AppState.shared
        guard s.pendingApproval == nil, s.pendingQuestion == nil else { return }
        let weekYear = cal.component(.yearForWeekOfYear, from: now)
        let weekNum  = cal.component(.weekOfYear,        from: now)
        let weekKey  = weekYear * 100 + weekNum
        let lastShown = UserDefaults.standard.integer(forKey: "recapLastShownWeek")
        guard weekKey != lastShown else { return }
        guard RecapStore.shared.weeklySummary() != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            let s = AppState.shared
            guard s.pendingApproval == nil, s.pendingQuestion == nil else { return }
            self?.islandController?.expand(to: .recap)
            UserDefaults.standard.set(weekKey, forKey: "recapLastShownWeek")
        }
    }

    // MARK: - Island setup

    /// When Nook opens, the notch opens, writes "Hello" and closes. Not before the first-run
    /// setup is done, and not on the lock screen.
    private func sayHello() {
        #if !APPSTORE
        guard UserDefaults.standard.bool(forKey: OnboardingCenter.doneKey),
              !FaceUnlockManager.screenIsLocked() else { return }
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            self?.islandController?.fsm.launch()
        }
    }

    private func setupIsland() {
        islandController = IslandWindowController()
        islandController?.showWindow(nil)
        islandController?.fsm.reveal()
        sayHello()
        HookServer.shared.start()
        #if !APPSTORE
        ServiceWatcher.shared.start()
        MenuBarManager.shared.start()
        WindowSnap.shared.start()
        _ = VoiceEngine.shared
        FlowDictation.shared.start()
        #endif
        NotificationCenter.default.addObserver(self, selector: #selector(openSettingsFromNotification(_:)),
                                               name: .openFullSettings, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(openSetupConfigurator),
                                               name: .openSetupConfigurator, object: nil)
        NotificationCenter.default.addObserver(forName: .greetComplete, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                DesktopMochiController.shared.launchFlyIfNeeded()
                self?.checkMondayRecap()
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkMondayRecap() }
        }
        NotificationCenter.default.addObserver(forName: .checkMondayRecap, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkMondayRecap() }
        }
        #if !APPSTORE
        _ = MusicController.shared
        _ = SpotifyController.shared
        _ = YandexMusicController.shared
        FaceUnlockManager.shared.start()
        LockScreenNotch.shared.start()
        MacUpdater.shared.start()
        // New plugin versions on GitHub, signed with the same key as Nook's updates.
        PluginStore.shared.start()
        ClaudeDesktopChatWatcher.shared.start()
        #endif
    }
}

// MARK: - NSMenuDelegate

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        demoMenuItem?.title = DemoEngine.shared.isActive
            ? NSLocalizedString("demo.stop", comment: "")
            : tr("Mode Démo")
        clipMenuItem?.title = ReplayBufferManager.shared.isDirectRecording
            ? tr("⏹ Arrêter & Sauver Clip Vidéo")
            : tr("⏺ Enregistrer Clip Vidéo (1 clic)")
        #if !APPSTORE
        if let r = MacUpdater.shared.latest, MacUpdate.isNewer(r.version, than: MacUpdater.currentVersion) {
            updateMenuItem?.title = String(format: String(localized: "update.menu %@"), r.version)
            updateMenuItem?.isHidden = false
            updateMenuSeparator?.isHidden = false
        } else {
            updateMenuItem?.isHidden = true
            updateMenuSeparator?.isHidden = true
        }
        #endif
    }
}
