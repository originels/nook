import SwiftUI
import AppKit

extension SettingsView {
    // MARK: - General section

    @ViewBuilder var generalSection: some View {
        if shows("general.notch") {
        GroupBox(String(localized: "demo.groupbox.title")) {
            VStack(alignment: .leading, spacing: 8) {
                Text(String(localized: "demo.description"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(demoEngine.isActive ? String(localized: "demo.stop") : String(localized: "demo.start")) {
                    if demoEngine.isActive { DemoEngine.shared.stop() }
                    else { DemoEngine.shared.start() }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(6)
        }
            .settingsAnchor("general.demo")

        GroupBox("Sound") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Enable sounds", isOn: $state.soundEnabled)
                HStack(spacing: 8) {
                    Text("Volume")
                        .frame(width: 56, alignment: .leading)
                    Slider(value: $state.soundVolume, in: 0...0.2)
                        .disabled(!state.soundEnabled)
                    Text("\(Int(state.soundVolume / 0.2 * 100)) %")
                        .frame(width: 36, alignment: .trailing)
                        .monospacedDigit()
                }
                HStack(spacing: 8) {
                    Button("Open sounds folder") { SoundEngine.shared.revealCustomFolder() }
                    Button("Reload sounds") {
                        SoundEngine.shared.reload()
                        customSoundCount = SoundEngine.shared.customized.count
                        SoundEngine.shared.play("pop")
                    }
                    if customSoundCount > 0 {
                        Text(String(format: String(localized: "%lld custom"), Int64(customSoundCount)))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
                .disabled(!state.soundEnabled)
                Text("Drop a file named like one of agent's sounds (finish.wav, approval.mp3, greet.m4a…) in the sounds folder to replace it, then Reload.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        }
            .settingsAnchor("general.sound")

        GroupBox(String(localized: "nook.lang.section")) {
            VStack(alignment: .leading, spacing: 8) {
                Picker(String(localized: "nook.lang.row"), selection: $state.appLanguage) {
                    Text(String(localized: "nook.lang.system")).tag("")
                    Text("English").tag("en")
                    Text("Français").tag("fr")
                    Text("Deutsch").tag("de")
                    Text("Español").tag("es")
                }
                .pickerStyle(.menu)
                Button(String(localized: "nook.lang.relaunch.btn")) {
                    state.relaunchForLanguageChange()
                }
            }
            .padding(6)
        }

        GroupBox("Sons & Animations IA") {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Son quand l’IA a fini", isOn: $state.aiCompletionSoundEnabled)
                if state.aiCompletionSoundEnabled {
                    HStack(spacing: 8) {
                        Picker("Bruit de fin", selection: $state.aiCompletionSoundName) {
                            ForEach(AgentAlerts.sounds, id: \.id) { Text($0.label).tag($0.id) }
                        }
                        .frame(width: 180)
                        Button("Tester") {
                            if state.aiCompletionSoundName != "none" {
                                SoundEngine.shared.play(state.aiCompletionSoundName)
                            }
                        }
                    }
                }
                Toggle("Animation sur l’encoche (fin IA)", isOn: $state.aiCompletionAnimationEnabled)
            }
            .padding(6)
        }

        #if !APPSTORE
        FaceUnlockSettingsView()
        #endif

        GroupBox("Behavior") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Open on hover", isOn: $state.openOnHover)
                    .help("Hovering the island opens it; it folds again shortly after the pointer leaves. Click inside to keep it open.")
                Toggle(String(localized: "alerts.all-pills"), isOn: $state.alertsFromAllPills)
                    .help(String(localized: "alerts.all-pills.help"))
                Toggle("Clicking an agent opens its window", isOn: $state.clickOpensWindow)
                    .help("A click on a session's pill brings its terminal or editor forward, as Open terminal does.")
                HStack(spacing: 8) {
                    Text("Close after")
                    TextField("60", value: $state.autoCloseInterval, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 64)
                    Text("s inactive")
                }
                HStack(spacing: 8) {
                    Text("Hide after")
                    TextField("3", value: absenceMinutes, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 48)
                    Text("min without movement")
                }
            }
            .padding(6)
        }
            .settingsAnchor("general.behavior")

        GroupBox("Display") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Show Mark on", selection: $state.islandDisplay) {
                    Text("Screen with the notch").tag(IslandDisplayChoice.notch)
                    Text("Main screen (menu bar)").tag(IslandDisplayChoice.menuBar)
                    Text("Follow the mouse").tag(IslandDisplayChoice.followMouse)
                    Divider()
                    ForEach(connectedScreens, id: \.uuid) { screen in
                        Text(screen.name).tag(IslandDisplayChoice.display(uuid: screen.uuid))
                    }
                    if case .display(let uuid) = state.islandDisplay,
                       !connectedScreens.contains(where: { $0.uuid == uuid }) {
                        Text("Saved screen (not connected)").tag(state.islandDisplay)
                    }
                }
                .frame(maxWidth: 360)
                Text("On a screen without a notch, Mark sits in a small bar at the top. Follow the mouse moves it to your cursor's screen while it is closed.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                // The notch or a corner of the screen (IslandPlacement), both builds.
                Picker(String(localized: "island.position"), selection: $state.islandPlacement) {
                    Text("island.position.notch").tag(IslandPlacement.notch)
                    if state.islandPlacement == .edge { Text("Sur un bord de l’écran").tag(IslandPlacement.edge) }
                    Divider()
                    Text("island.position.top-left").tag(IslandPlacement.topLeft)
                    Text("island.position.top-right").tag(IslandPlacement.topRight)
                    Text("island.position.bottom-left").tag(IslandPlacement.bottomLeft)
                    Text("island.position.bottom-right").tag(IslandPlacement.bottomRight)
                }
                .frame(maxWidth: 360)
                Text("island.position.hint")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
            .onAppear { refreshConnectedScreens() }
            .onReceive(NotificationCenter.default.publisher(
                for: NSApplication.didChangeScreenParametersNotification)) { _ in
                refreshConnectedScreens()
            }
        }
            .settingsAnchor("general.display")

        GroupBox(String(localized: "vitals.title")) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(String(localized: "vitals.toggle"), isOn: Binding(
                    get: { MachineVitals.shared.enabled },
                    set: { MachineVitals.shared.enabled = $0 }))
                Text("vitals.about")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        }
            .settingsAnchor("general.vitals")

        GroupBox("Hotkey") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Show island with shortcut", isOn: $state.hotkeyEnabled)
                    .onChange(of: state.hotkeyEnabled) { _, _ in
                        HotKeyCenter.shared.reregister(.toggleIsland)
                    }
                if state.hotkeyEnabled {
                    HStack(spacing: 8) {
                        Text("Shortcut")
                            .frame(width: 70, alignment: .leading)
                        ShortcutRecorderButton(flags: $hotkeyFlags, code: $hotkeyCode)
                            .onChange(of: hotkeyFlags) { _, v in
                                state.hotkeyFlags = v
                                HotKeyCenter.shared.reregister(.toggleIsland)
                            }
                            .onChange(of: hotkeyCode) { _, v in
                                state.hotkeyCode = v
                                HotKeyCenter.shared.reregister(.toggleIsland)
                            }
                        Text("presses this → island opens")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                }
            }
            .padding(6)
        }
            .settingsAnchor("general.hotkey")

        GroupBox("Nook · Mascotte & Modules") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Nom du compagnon")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Affiché dans l’encoche au repos et les menus (« Mark » par défaut).")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    TextField("Mark", text: Binding(
                        get: { FeatureConfigManager.shared.avatarName },
                        set: { FeatureConfigManager.shared.avatarName = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
                    if FeatureConfigManager.shared.displayAvatarName != "Mark" {
                        Button("Mark") {
                            FeatureConfigManager.shared.avatarName = "Mark"
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Modules actifs")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Choisissez les modules actifs : Nook prépare automatiquement vos outils hors-ligne.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("Configurer…") {
                        NotificationCenter.default.post(name: .openSetupConfigurator, object: nil)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(6)
        }
        }

        if shows("general.app") {
        GroupBox("Startup") {
            Toggle("Launch at Mac startup", isOn: $launchAtStartup)
                .onChange(of: launchAtStartup) { _, on in toggleStartup(on) }
                .padding(6)
        }
            .settingsAnchor("general.startup")

        #if !APPSTORE
        UpdateSettingsSection()
            .settingsAnchor("general.update")
        #endif

        GroupBox(String(localized: "Weekly recap")) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(String(localized: "Keep a history of my coding sessions"), isOn: $state.recapEnabled)
                Text(String(localized: "Stored locally on your Mac. Nothing leaves your Mac. Retained for 12 weeks."))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(String(localized: "Hide project names in shared images"), isOn: $state.recapHideProjects)
                    .disabled(!state.recapEnabled)
                Button(String(localized: "Clear history")) { RecapStore.shared.clearHistory() }
            }
            .padding(6)
        }
            .settingsAnchor("general.recap")

        GroupBox(String(localized: "Language")) {
            VStack(alignment: .leading, spacing: 10) {
                Picker("", selection: $state.appLanguage) {
                    Text(String(localized: "System")).tag("")
                    Text("English").tag("en")
                    Text("简体中文").tag("zh-Hans")
                    Text("繁體中文").tag("zh-Hant")
                    Text("हिन्दी").tag("hi")
                    Text("Español").tag("es")
                    Text("العربية").tag("ar")
                    Text("Français").tag("fr")
                    Text("বাংলা").tag("bn")
                    Text("Português (Brasil)").tag("pt-BR")
                    Text("Русский").tag("ru")
                    Text("Bahasa Indonesia").tag("id")
                    Text("Deutsch").tag("de")
                    Text("Türkçe").tag("tr")
                    Text("ไทย").tag("th")
                    Text("한국어").tag("ko")
                    Text("日本語").tag("ja")
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .onChange(of: state.appLanguage) { _, code in
                    if code.isEmpty {
                        UserDefaults.standard.removeObject(forKey: "AppleLanguages")
                    } else {
                        UserDefaults.standard.set([code], forKey: "AppleLanguages")
                    }
                    UserDefaults.standard.synchronize()
                }
                HStack(spacing: 8) {
                    Button(String(localized: "Restart Nook")) {
                        #if APPSTORE
                        // Sandboxed: no helper process that outlives the app (guideline 2.4.5).
                        // Launch a fresh copy through Launch Services, then quit once it is on its way.
                        let config = NSWorkspace.OpenConfiguration()
                        config.createsNewApplicationInstance = true
                        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
                            DispatchQueue.main.async { NSApp.terminate(nil) }
                        }
                        #else
                        let appPath = Bundle.main.bundleURL.path
                        let pid = ProcessInfo.processInfo.processIdentifier
                        let task = Process()
                        task.executableURL = URL(fileURLWithPath: "/bin/sh")
                        task.arguments = ["-c", "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; open \"$1\"", "--", appPath]
                        try? task.run()
                        NSApp.terminate(nil)
                        #endif
                    }
                    .buttonStyle(.bordered)
                    Text(String(localized: "Applies on next launch"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
            .padding(6)
        }
            .settingsAnchor("general.language")
        }

        if shows("general.devices") {
        #if PHONE_LINK
        GroupBox("iPhone") {
            VStack(alignment: .leading, spacing: 6) {
                Toggle(String(localized: "iphone.sync.toggle"), isOn: $iPhoneSyncEnabled)
                    .onChange(of: iPhoneSyncEnabled) { _, on in CloudProbe.shared.setEnabled(on) }
                Text(String(localized: "iphone.sync.description"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(String(localized: "iphone.live-activity.toggle"), isOn: $iPhoneLiveActivityEnabled)
                    .disabled(!iPhoneSyncEnabled)
                    .onChange(of: iPhoneLiveActivityEnabled) { _, on in LiveActivityRelay.shared.setEnabled(on) }
                Toggle(String(localized: "iphone.live-activity.unlocked"), isOn: $iPhoneLiveActivityWhileUnlocked)
                    .disabled(!iPhoneSyncEnabled || !iPhoneLiveActivityEnabled)
                    .padding(.leading, 18)
                    .onChange(of: iPhoneLiveActivityWhileUnlocked) { _, on in LiveActivityRelay.shared.setWhileUnlocked(on) }
                Text(String(localized: "iphone.live-activity.description"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                #if !APPSTORE
                Toggle(String(localized: "iphone.instruction.toggle"), isOn: $iPhoneInstructionsEnabled)
                    .disabled(!iPhoneSyncEnabled)
                    .onChange(of: iPhoneInstructionsEnabled) { _, on in InstructionRunner.shared.setEnabled(on) }
                Text(String(localized: "iphone.instruction.description"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                #endif
            }
            .padding(6)
        }
            .settingsAnchor("general.iphone")
        #else
        GroupBox("iPhone / Android — Connexion rapide") {
            VStack(alignment: .leading, spacing: 8) {
                Text("• Android (Wi-Fi local + QR code) : installez Coucou-Android-0.6.0.apk sur Android 11+, activez le toggle ci-dessous puis scannez le QR code.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Releases Nook sur GitHub") {
                        if let url = URL(string: "https://github.com/originels/nook/releases") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                Text("Note iPhone (TestFlight / Dynamic Island) : la synchro iCloud CloudKit native nécessite un compte Apple Developer signé avec le même conteneur iCloud sur Mac + iPhone dans Xcode.")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        }
            .settingsAnchor("general.iphone")
        #endif

        #if !APPSTORE
        AndroidLinkSettingsBox()
            .settingsAnchor("general.android")
        #endif
        }
    }

    func refreshConnectedScreens() {
        connectedScreens = NSScreen.screens.compactMap { screen in
            guard let uuid = IslandWindowController.displayUUID(screen) else { return nil }
            return (uuid, screen.localizedName)
        }
    }

    // MARK: - Active pills section

    @ViewBuilder var activePillsSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("Choose the tools you use. Nook only shows what you declare here.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)

                Text(String(format: String(localized: "settings.slots-used %lld"), Int64(state.activeIntegrations.count)))
                    .font(.system(size: 11))
                    .foregroundColor(state.activeIntegrations.count >= 4 ? .orange : .secondary)

                Picker(String(localized: "settings.main-pill"), selection: $state.mainPillId) {
                    ForEach(PillCatalog.available.filter { $0.canBeMain }, id: \.id) { def in
                        Text(def.name).tag(def.id)
                    }
                }
                .onChange(of: state.mainPillId) { _, newId in
                    state.setMainPill(newId)
                }

                ForEach(PillCategory.allCases, id: \.self) { cat in
                    let catPills = PillCatalog.available.filter { $0.category == cat }
                    if !catPills.isEmpty {
                        Divider()
                        Text(cat.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.secondary)
                        ForEach(catPills, id: \.id) { def in
                            pillRow(def)
                        }
                    }
                }
            }
            .padding(6)
        }
            .settingsAnchor("pills.main")
    }


}
