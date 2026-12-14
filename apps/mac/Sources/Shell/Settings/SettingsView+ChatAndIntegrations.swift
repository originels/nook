import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension SettingsView {
    // MARK: - Chat section

    #if !APPSTORE
    /// One provider under "Your AI subscriptions": its switch, and whether its tool is there.
    @ViewBuilder func subscriptionRow(_ provider: ChatProvider) -> some View {
        let installed = provider.installedCLI
        let tool = installed ?? provider.subscriptionCLIs[0]
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Circle().fill(Color(hex: provider.accentHex)).frame(width: 8, height: 8)
                Text(provider.subscriptionName).font(.system(size: 12, weight: .semibold))
                Spacer()
                Toggle(String(localized: "chat.subscriptions.use"), isOn: Binding(
                    get: { state.usesSubscription(provider) },
                    set: { on in
                        state.setUsesSubscription(on, for: provider)
                        cliScan += 1
                    }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            if let installed {
                Text(String(format: String(localized: "chat.subscriptions.found"), installed.displayName))
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: "#22C55E"))
                Text(String(format: String(localized: "chat.subscriptions.sign-in"), installed.signIn))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .textSelection(.enabled)
            } else {
                HStack(spacing: 6) {
                    Text(String(format: String(localized: "chat.subscriptions.missing"), tool.displayName))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Button(String(localized: "chat.subscriptions.install")) {
                        if let url = URL(string: tool.installURL) { NSWorkspace.shared.open(url) }
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                }
            }
            if !provider.subscriptionOnly && !state.usesSubscription(provider) {
                Text(String(localized: "chat.subscriptions.off"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
        }
    }
    #endif

    @ViewBuilder var chatSection: some View {
        #if !APPSTORE
        GroupBox(String(localized: "chat.subscriptions.title")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(String(localized: "chat.subscriptions.description"))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(ChatProvider.subscriptionProviders, id: \.self) { provider in
                    subscriptionRow(provider)
                    if provider != ChatProvider.subscriptionProviders.last { Divider() }
                }
            }
            .padding(6)
            .id(cliScan)
        }
            .settingsAnchor("chat.subscriptions")
        .onAppear { CLILocator.shared.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: CLILocator.changed)) { _ in cliScan += 1 }
        #endif

        GroupBox(String(localized: "chat.anthropic-api.title")) {
            VStack(alignment: .leading, spacing: 8) {
                SecureField(String(localized: "chat.api-key.claude"), text: $apiKey)
                    .textFieldStyle(.roundedBorder)
                Button(String(localized: "Save")) {
                    KeychainStore.shared.set("anthropic-api-key", value: apiKey)
                    statusMessage = String(localized: "status.key-saved")
                }
                .buttonStyle(.borderedProminent)


                Divider().padding(.vertical, 2)

                Picker(String(localized: "chat.model"), selection: $modelChoice) {
                    ForEach(displayModels, id: \.id) { preset in
                        Text(preset.label).tag(preset.id)
                    }
                    Text(String(localized: "chat.model.custom")).tag(Self.customModelTag)
                }
                .onChange(of: modelChoice) { _, choice in
                    if choice != Self.customModelTag {
                        state.claudeModel = choice
                    } else {
                        applyCustomModel(customModel)
                    }
                }

                if modelChoice == Self.customModelTag {
                    TextField(String(localized: "chat.model.custom-id"), text: $customModel)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: customModel) { _, value in applyCustomModel(value) }
                }

                Text(String(localized: "chat.model.description"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .padding(6)
        }
            .settingsAnchor("chat.anthropic")

        GroupBox(String(localized: "chat.other-providers.title")) {
            VStack(alignment: .leading, spacing: 12) {
                Text(String(localized: "chat.other-providers.description"))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)

                HStack(spacing: 8) {
                    Circle().fill(Color(hex: "#4285F4")).frame(width: 8, height: 8)
                    Text(String(localized: "chat.google-ai")).font(.system(size: 12, weight: .semibold))
                }
                SecureField(String(localized: "chat.api-key.google"), text: $googleKey)
                    .textFieldStyle(.roundedBorder)
                Button(String(localized: "Save")) {
                    KeychainStore.shared.set("google-api-key", value: googleKey)
                    statusMessage = String(localized: "status.google-key-saved")
                }
                .buttonStyle(.borderedProminent)

                Divider()

                HStack(spacing: 8) {
                    Circle().fill(Color(hex: "#10A37F")).frame(width: 8, height: 8)
                    Text(String(localized: "chat.openai")).font(.system(size: 12, weight: .semibold))
                }
                SecureField(String(localized: "chat.api-key.openai"), text: $openAIKey)
                    .textFieldStyle(.roundedBorder)
                Button(String(localized: "Save")) {
                    KeychainStore.shared.set("openai-api-key", value: openAIKey)
                    statusMessage = String(localized: "status.openai-key-saved")
                }
                .buttonStyle(.borderedProminent)

                Divider()

                HStack(spacing: 8) {
                    Circle().fill(Color(hex: "#5B8FF9")).frame(width: 8, height: 8)
                    Text("DeepSeek").font(.system(size: 12, weight: .semibold))
                }
                SecureField("API key", text: $deepseekKey)
                    .textFieldStyle(.roundedBorder)
                Button(String(localized: "Save")) {
                    KeychainStore.shared.set("deepseek-api-key", value: deepseekKey)
                    statusMessage = String(localized: "status.deepseek-key-saved")
                }
                .buttonStyle(.borderedProminent)

                Divider()

                HStack(spacing: 8) {
                    Circle().fill(Color(hex: "#FF6A00")).frame(width: 8, height: 8)
                    Text("Qwen (Alibaba)").font(.system(size: 12, weight: .semibold))
                }
                SecureField("API key", text: $qwenKey)
                    .textFieldStyle(.roundedBorder)
                Button(String(localized: "Save")) {
                    KeychainStore.shared.set("qwen-api-key", value: qwenKey)
                    statusMessage = String(localized: "status.qwen-key-saved")
                }
                .buttonStyle(.borderedProminent)

                Divider()

                HStack(spacing: 8) {
                    Circle().fill(Color(hex: "#7C5CFC")).frame(width: 8, height: 8)
                    Text("Moonshot (Kimi)").font(.system(size: 12, weight: .semibold))
                }
                SecureField("API key", text: $moonshotKey)
                    .textFieldStyle(.roundedBorder)
                Button(String(localized: "Save")) {
                    KeychainStore.shared.set("moonshot-api-key", value: moonshotKey)
                    statusMessage = String(localized: "status.moonshot-key-saved")
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.vertical, 4)
        }
            .settingsAnchor("chat.others")

        GroupBox(String(localized: "chat.local.title")) {
            VStack(alignment: .leading, spacing: 12) {
                Text(String(localized: "chat.local.description"))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)

                // ── Ollama ──────────────────────────────────────────────────────
                HStack(spacing: 8) {
                    Circle().fill(Color(hex: "#FACC15")).frame(width: 8, height: 8)
                    Text(tr("Nook IA Locale")).font(.system(size: 12, weight: .semibold))
                    if !state.ollamaServerURL.isEmpty {
                        Text(String(localized: "Connected"))
                            .font(.system(size: 10))
                            .foregroundColor(Color(hex: "#22C55E"))
                    }
                }
                if state.ollamaServerURL.isEmpty {
                    TextField("http://127.0.0.1:11434", text: $ollamaURL)
                        .textFieldStyle(.roundedBorder)
                    Button(connectingOllama ? String(localized: "chat.connecting") : String(localized: "chat.connect")) {
                        Task { await connectLocal(provider: .ollama) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(connectingOllama)
                } else {
                    Text(state.ollamaServerURL)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                    Button(String(localized: "chat.disconnect")) {
                        state.ollamaServerURL = ""
                        ollamaURL = ""
                        state.fetchedProviderModels[.ollama] = nil
                        state.providerModelFetchError[.ollama] = nil
                        if state.chatProvider == .ollama { state.chatProvider = .anthropic }
                        statusMessage = String(localized: "status.local.ollama-disconnected")
                    }
                    .buttonStyle(.bordered)
                }

                Divider()

                // ── LM Studio ───────────────────────────────────────────────────
                HStack(spacing: 8) {
                    Circle().fill(Color(hex: "#A3E635")).frame(width: 8, height: 8)
                    Text(tr("Moteur Local")).font(.system(size: 12, weight: .semibold))
                    if !state.lmstudioServerURL.isEmpty {
                        Text(String(localized: "Connected"))
                            .font(.system(size: 10))
                            .foregroundColor(Color(hex: "#22C55E"))
                    }
                }
                if state.lmstudioServerURL.isEmpty {
                    TextField("http://127.0.0.1:1234", text: $lmstudioURL)
                        .textFieldStyle(.roundedBorder)
                    Button(connectingLMStudio ? String(localized: "chat.connecting") : String(localized: "chat.connect")) {
                        Task { await connectLocal(provider: .lmstudio) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(connectingLMStudio)
                } else {
                    Text(state.lmstudioServerURL)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                    Button(String(localized: "chat.disconnect")) {
                        state.lmstudioServerURL = ""
                        lmstudioURL = ""
                        state.fetchedProviderModels[.lmstudio] = nil
                        state.providerModelFetchError[.lmstudio] = nil
                        if state.chatProvider == .lmstudio { state.chatProvider = .anthropic }
                        statusMessage = String(localized: "status.local.lmstudio-disconnected")
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.vertical, 4)
        }
            .settingsAnchor("chat.local")
    }

    // MARK: - Integrations section

    @ViewBuilder var integrationsSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 14) {

                // KeePassXC DB Path
                VStack(alignment: .leading, spacing: 5) {
                    Text(tr("Coffre d’identifiants (.kdbx)"))
                        .font(.system(size: 12, weight: .semibold))
                    HStack {
                        TextField(tr("Chemin vers votre base .kdbx..."), text: $keepassPath)
                            .textFieldStyle(.roundedBorder)
                        Button(tr("Parcourir")) {
                            NSApp.activate(ignoringOtherApps: true)
                            let panel = NSOpenPanel()
                            if let kdbxType = UTType(filenameExtension: "kdbx") {
                                panel.allowedContentTypes = [kdbxType]
                            }
                            panel.allowsMultipleSelection = false
                            if panel.runModal() == .OK, let url = panel.url {
                                keepassPath = url.path
                                UserDefaults.standard.set(keepassPath, forKey: "keepass-path")
                            }
                        }
                    }
                }

                Button(String(localized: "integrations.save")) {
                    saveIntegrations()
                }
                    .buttonStyle(.borderedProminent)
            }
            .padding(6)
        }
            .settingsAnchor("integrations.all")
    }


    @ViewBuilder
    func pillRow(_ def: PillDefinition) -> some View {
        let isMain = def.id == state.mainPillId
        let isOn   = state.activeIntegrations.contains(def.id)
        let atMax  = state.activeIntegrations.count >= 4 && !isOn && !isMain
        let hint: String? = {
            if isMain { return nil }
            if def.comingSoon { return String(localized: "Coming soon") }
            #if !APPSTORE
            if def.id == "agent_gemini"        && !HookServer.geminiHooksInstalled()      { return String(localized: "Hooks not installed") }
            if def.id == "agent_antigravity"   && !HookServer.agyHooksInstalled()        { return String(localized: "Hooks not installed") }
            if def.id == "agent_codex"         && !HookServer.codexHooksInstalled()      { return String(localized: "Hooks not installed") }
            if def.id == "agent_copilot"       && !HookServer.copilotHooksInstalled()    { return String(localized: "Hooks not installed") }
            if def.id == "agent_muse"          && !HookServer.museHooksInstalled()       { return String(localized: "Hooks not installed") }
            if def.id == "agent_opencode"      && !HookServer.openCodePluginInstalled()  { return String(localized: "Plugin not installed") }
            if def.id == "agent_amp"           && !HookServer.ampPluginInstalled()       { return String(localized: "Plugin not installed") }
            if def.id == SpotifyController.pillId && !SpotifyController.shared.isInstalled { return String(localized: "Not installed") }
            if def.id == YandexMusicController.pillId && !YandexMusicController.shared.isInstalled { return String(localized: "Not installed") }
            #endif
            if def.category == .ai {
                if let provider = ChatProvider(pillID: def.id), provider.isLocal {
                    let url = provider == .ollama ? state.ollamaServerURL : state.lmstudioServerURL
                    if url.isEmpty { return String(localized: "Not connected") }
                } else {
                    let keyId = def.id == "ai_anthropic" ? "anthropic-api-key"
                               : def.id == "ai_google"    ? "google-api-key" : "openai-api-key"
                    if KeychainStore.shared.get(keyId) == nil { return String(localized: "Key not configured") }
                }
            }
            return nil
        }()
        HStack(spacing: 8) {
            // The dot is the row's colour control: it looks as it always did,
            // and a click opens the palette.
            Button {
                colorPalettePill = def.id
            } label: {
                Circle()
                    .fill(Color(hex: def.color))
                    .frame(width: 10, height: 10)
            }
            .buttonStyle(.plain)
            .help(String(localized: "Color"))
            .accessibilityLabel(Text(def.name + " · " + String(localized: "Color")))
            .popover(isPresented: Binding(
                get: { colorPalettePill == def.id },
                set: { open in if !open && colorPalettePill == def.id { colorPalettePill = nil } }
            ), arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    PillColorPalette(
                        current: def.color,
                        isCustom: state.pillColors[def.id] != nil,
                        pick: { hex in
                            state.setPillColor(def.id, hex)
                            colorPalettePill = nil
                        }
                    )
                    Divider()
                    // its outfit, worn in the pill and on Mochi when the pill is open
                    HStack(spacing: 8) {
                        Text(String(localized: "hub.mochis.look-outfit"))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                        Picker("", selection: Binding(
                            get: { state.pillOutfits[def.id] ?? .none },
                            set: { state.setPillOutfit(def.id, $0) }
                        )) {
                            ForEach(PillOutfits.choices, id: \.rawValue) { o in
                                Text(o.displayName).tag(o)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
            }
            Text(def.name)
                .font(.system(size: 12))
                .foregroundColor(atMax ? .secondary : .primary)
            Spacer()
            if isMain {
                Text("Main")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            } else {
                if let h = hint {
                    Text(h)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Toggle("", isOn: Binding(
                    get: { isOn },
                    set: { _ in state.toggleIntegration(def.id) }
                ))
                .labelsHidden()
                .disabled(atMax)
            }
        }
    }

}
