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
                    Text("Nook IA Locale").font(.system(size: 12, weight: .semibold))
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
                    Text("Moteur Local").font(.system(size: 12, weight: .semibold))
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

                // Resend
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: "#22C55E")).frame(width: 8, height: 8)
                        Text("Resend").font(.system(size: 12, weight: .semibold))
                    }
                    SecureField("API key  (re_…)", text: $resendKey)
                        .textFieldStyle(.roundedBorder)
                    TextField("From address  (you@yourdomain.com)", text: $resendFrom)
                        .textFieldStyle(.roundedBorder)
                }

                // n8n
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: "#F29B38")).frame(width: 8, height: 8)
                        Text("n8n").font(.system(size: 12, weight: .semibold))
                    }
                    TextField("Instance URL  (https://…)", text: $n8nUrl)
                        .textFieldStyle(.roundedBorder)
                    SecureField("API key", text: $n8nKey)
                        .textFieldStyle(.roundedBorder)
                    IntegrationFilterRow(
                        label: String(localized: "integrations.workflows"),
                        items: n8nWorkflows,
                        filter: $state.n8nWorkflowFilter,
                        loading: loadingN8n,
                        onLoad: loadN8nWorkflows
                    )
                }

                // Vercel
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: "#7C5CFF")).frame(width: 8, height: 8)
                        Text("Vercel").font(.system(size: 12, weight: .semibold))
                        Spacer()
                        if cli.vercelCliConnected {
                            Text("CLI : \(cli.vercelUsername ?? "Connecté")")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(Color(hex: "#7C5CFF"))
                        }
                    }
                    HStack(spacing: 8) {
                        Button(action: { cli.connectVercelCLI() }) {
                            Text(cli.vercelCliConnected ? "Sync Vercel CLI" : "Connecter via Vercel CLI")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(cli.isLoggingInVercel)
                        SecureField("Ou Token manuel", text: $vercelToken)
                            .textFieldStyle(.roundedBorder)
                    }
                    IntegrationFilterRow(
                        label: String(localized: "integrations.projects"),
                        items: vercelProjects,
                        filter: $state.vercelProjectFilter,
                        loading: loadingVercel,
                        onLoad: loadVercelProjects
                    )
                }

                // Cloudflare (Wrangler CLI + API)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: "#F38020")).frame(width: 8, height: 8)
                        Text("Cloudflare").font(.system(size: 12, weight: .semibold))
                        Spacer()
                        if cli.wranglerConnected {
                            Text("Wrangler : \(cli.wranglerAccountName ?? cli.wranglerEmail ?? "OAuth actif")")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(Color(hex: "#F38020"))
                        }
                    }
                    HStack(spacing: 8) {
                        Button(action: { cli.connectWrangler() }) {
                            Text(cli.wranglerConnected ? "Reconnecter Wrangler" : "Connecter via Wrangler")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: "#F38020"))
                        .controlSize(.small)
                        .disabled(cli.isLoggingInWrangler)
                        if cli.wranglerConnected {
                            Button("Déconnecter") { cli.disconnectWrangler() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                    SecureField("Ou clé API manuelle (optionnel, virgules)", text: $cloudflareKey)
                        .textFieldStyle(.roundedBorder)
                }

                // GitHub
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: "#F4505E")).frame(width: 8, height: 8)
                        Text("GitHub").font(.system(size: 12, weight: .semibold))
                    }
                    SecureField("Personal Access Token", text: $githubToken)
                        .textFieldStyle(.roundedBorder)
                    Text(String(localized: "integrations.github.token-hint"))
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: "#8E939C"))
                }

                // Stripe
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: "#0570DE")).frame(width: 8, height: 8)
                        Text("Stripe").font(.system(size: 12, weight: .semibold))
                    }
                    SecureField("Secret key  (sk_live_… or sk_test_…)", text: $stripeKey)
                        .textFieldStyle(.roundedBorder)
                }

                // Cal.com
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: "#C9956A")).frame(width: 8, height: 8)
                        Text("Cal.com").font(.system(size: 12, weight: .semibold))
                    }
                    SecureField("API key  (cal_live_…)", text: $calcomKey)
                        .textFieldStyle(.roundedBorder)
                }

                // Notion
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: "#E8E8E8")).frame(width: 8, height: 8)
                        Text("Notion").font(.system(size: 12, weight: .semibold))
                    }
                    SecureField("Integration token  (secret_…)", text: $notionKey)
                        .textFieldStyle(.roundedBorder)
                }

                // Crypto: public prices, no key. Changes apply at once.
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: "#F7931A")).frame(width: 8, height: 8)
                        Text(verbatim: "Crypto").font(.system(size: 12, weight: .semibold))
                    }
                    Picker(String(localized: "crypto.exchange"), selection: $cryptoExchange) {
                        ForEach(CryptoExchange.allCases, id: \.rawValue) { ex in
                            Text(verbatim: ex.name).tag(ex.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    Picker(String(localized: "crypto.currency"), selection: $cryptoCurrency) {
                        Text(verbatim: "EUR €").tag("EUR")
                        Text(verbatim: "USD $").tag("USD")
                    }
                    .pickerStyle(.segmented)
                    TextField(String(localized: "crypto.coins-placeholder"), text: $cryptoCoins)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { CryptoController.shared.settingsChanged() }
                    HStack(spacing: 8) {
                        Toggle(String(format: String(localized: "crypto.alert %lld"), Int64(cryptoAlertPercent)),
                               isOn: $cryptoAlert)
                        if cryptoAlert {
                            Stepper("", value: $cryptoAlertPercent, in: 1...50, step: 1)
                                .labelsHidden()
                        }
                    }
                    Text(String(localized: "crypto.hint"))
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: "#8E939C"))
                }
                .onChange(of: cryptoExchange) { _, _ in CryptoController.shared.settingsChanged() }
                .onChange(of: cryptoCurrency) { _, _ in CryptoController.shared.settingsChanged() }

                // Coucoudoro: a local countdown. Lengths are minutes and apply to the next phase.
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Circle().fill(Color(hex: "#0EA5E9")).frame(width: 8, height: 8)
                        Text(verbatim: "Coucoudoro").font(.system(size: 12, weight: .semibold))
                    }
                    coucoudoroMinutes(String(localized: "coucoudoro.work", defaultValue: "Work"),
                                 value: $coucoudoroWork, bounds: CoucoudoroSettings.workBounds)
                    coucoudoroMinutes(String(localized: "coucoudoro.rest", defaultValue: "Rest"),
                                 value: $coucoudoroRest, bounds: CoucoudoroSettings.restBounds)
                    Text(String(localized: "coucoudoro.hint", defaultValue: "Work, then rest, on repeat, until you stop. Turn the Coucoudoro pill on to use it."))
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: "#8E939C"))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .onAppear { applyCoucoudoroSettings() }
                .onChange(of: coucoudoroWork) { _, _ in applyCoucoudoroSettings() }
                .onChange(of: coucoudoroRest) { _, _ in applyCoucoudoroSettings() }

                #if !APPSTORE
                // Portfolio: exchange accounts + wallets (GitHub build, like its pill).
                PortfolioSettingsSection()
                    .padding(.top, 4)
                #endif

                #if !APPSTORE
                // WhatsApp through a local gateway: its own fields, saved by its own button.
                WhatsAppSettingsSection()
                    .padding(.top, 4)
                #endif

                Divider()

                // KeePassXC DB Path
                VStack(alignment: .leading, spacing: 5) {
                    Text("Coffre d’identifiants (.kdbx)")
                        .font(.system(size: 12, weight: .semibold))
                    HStack {
                        TextField("Chemin vers votre base .kdbx...", text: $keepassPath)
                            .textFieldStyle(.roundedBorder)
                        Button("Parcourir") {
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

                // Live SSH Log Stream
                VStack(alignment: .leading, spacing: 5) {
                    Text("Live SSH Events (Stream)")
                        .font(.system(size: 12, weight: .semibold))
                    Toggle("Activer le streaming SSH", isOn: $sshStreamEnabled)
                        .onChange(of: sshStreamEnabled) { _, val in
                            UserDefaults.standard.set(val, forKey: "ssh-stream-enabled")
                            NotificationCenter.default.post(name: Notification.Name("RestartSshStream"), object: nil)
                        }
                    TextField("Host (ex: root@192.168.1.10)", text: $sshStreamHost)
                        .textFieldStyle(.roundedBorder)
                        .disabled(!sshStreamEnabled)
                    TextField("Commande (ex: tail -f /var/log/auth.log)", text: $sshStreamCommand)
                        .textFieldStyle(.roundedBorder)
                        .disabled(!sshStreamEnabled)
                }

                Button(String(localized: "integrations.save")) {
                    saveIntegrations()
                    CryptoController.shared.settingsChanged()
                }
                    .buttonStyle(.borderedProminent)
            }
            .padding(6)
        }
            .settingsAnchor("integrations.all")
    }


    // MARK: - Vercel project list

    func loadVercelProjects() {
        guard let token = KeychainStore.shared.get("vercel-token") else {
            statusMessage = "❌ Save Vercel token first."
            return
        }
        loadingVercel = true
        guard let url = URL(string: "https://api.vercel.com/v9/projects?limit=100") else { return }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        URLSession.shared.dataTask(with: req) { data, response, _ in
            let names: [String]
            if let data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let projects = json["projects"] as? [[String: Any]] {
                names = projects.compactMap { $0["name"] as? String }.sorted()
            } else {
                names = []
            }
            DispatchQueue.main.async {
                self.vercelProjects = names
                self.loadingVercel = false
                if names.isEmpty { self.statusMessage = "❌ No Vercel projects found." }
            }
        }.resume()
    }

    // MARK: - n8n workflow list

    func loadN8nWorkflows() {
        guard let apiKey  = KeychainStore.shared.get("n8n-api-key"),
              let rawBase = KeychainStore.shared.get("n8n-url") else {
            statusMessage = "❌ Save n8n URL and API key first."
            return
        }
        loadingN8n = true
        let base = rawBase.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let urls = ["\(base)/api/v1/workflows?limit=100", "\(base)/rest/workflows?limit=100"]
        fetchN8nWorkflows(urls: urls, apiKey: apiKey, idx: 0)
    }

    func fetchN8nWorkflows(urls: [String], apiKey: String, idx: Int) {
        guard idx < urls.count, let url = URL(string: urls[idx]) else {
            DispatchQueue.main.async { self.loadingN8n = false; self.statusMessage = "❌ No n8n workflows found." }
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue(apiKey, forHTTPHeaderField: "X-N8N-API-KEY")
        URLSession.shared.dataTask(with: req) { data, response, _ in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard let data, code == 200 else {
                self.fetchN8nWorkflows(urls: urls, apiKey: apiKey, idx: idx + 1)
                return
            }
            let items: [[String: Any]]
            if let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let arr = obj["data"] as? [[String: Any]] { items = arr }
            else if let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] { items = arr }
            else { items = [] }
            let names = items.compactMap { $0["name"] as? String }.sorted()
            DispatchQueue.main.async {
                self.n8nWorkflows = names
                self.loadingN8n = false
                if names.isEmpty { self.statusMessage = "❌ No n8n workflows found." }
            }
        }.resume()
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
