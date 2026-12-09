import SwiftUI
import ServiceManagement
import AppKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var state = AppState.shared
    @ObservedObject var demoEngine = DemoEngine.shared
    @ObservedObject var hotkeys = HotkeyManager.shared
    @ObservedObject var cli = CloudCLIManager.shared
    @State var apiKey: String = KeychainStore.shared.get("anthropic-api-key") ?? ""

    // Claude model — dynamic list fetched from the API, static fallback if unavailable
    static let fallbackModels: [(id: String, label: String)] = [
        ("claude-sonnet-4-6",         "Claude Sonnet 4.6"),
        ("claude-sonnet-5-5",         "Claude Sonnet 5.5"),
        ("claude-opus-5-5",           "Claude Opus 5.5"),
        ("claude-haiku-4-5-20251001", "Claude Haiku 4.5"),
    ]
    static let customModelTag = "__custom__"
    @State var fetchedModels: [(id: String, label: String)] = []
    @State var modelChoice: String = {
        let m = AppState.shared.claudeModel
        return SettingsView.fallbackModels.contains { $0.id == m } ? m : SettingsView.customModelTag
    }()
    @State var customModel: String = {
        let m = AppState.shared.claudeModel
        return SettingsView.fallbackModels.contains { $0.id == m } ? "" : m
    }()
    var displayModels: [(id: String, label: String)] {
        fetchedModels.isEmpty ? Self.fallbackModels : fetchedModels
    }
    @State var launchAtStartup: Bool = (SMAppService.mainApp.status == .enabled)
    @State var statusMessage: String = ""
    @State var showDiff: Bool = false
    @State var pendingHookJSON: String = ""
    @State var hookNeedsUpdate: Bool = HookServer.hooksNeedUpdate()

    #if !APPSTORE
    /// Bumped when a subscription tool is found or a switch moves: redraws Settings → Chat.
    @State var cliScan = 0
    @State var showStatusLineDiff: Bool = false
    @State var pendingStatusLineJSON: String = ""
    @State var statusLinePendingInstall: Bool = true
    @State var planTogglePending: Bool = false

    @State var geminiHooksInstalled: Bool = HookServer.geminiHooksInstalled()
    @State var showGeminiDiff: Bool = false
    @State var pendingGeminiJSON: String = ""
    @State var geminiPendingInstall: Bool = true

    @State var agyHooksInstalled: Bool = HookServer.agyHooksInstalled()
    @State var showAgyDiff: Bool = false
    @State var pendingAgyJSON: String = ""
    @State var agyPendingInstall: Bool = true
    @AppStorage(HookServer.agyApprovalsKey) var agyApprovalsEnabled = false
    @State var agyHookTimeout: Int? = HookServer.agyPreToolTimeout()

    @State var codexHooksInstalled: Bool = HookServer.codexHooksInstalled()
    @State var showCodexDiff: Bool = false
    @State var pendingCodexJSON: String = ""
    @State var codexPendingInstall: Bool = true

    @State var copilotHooksInstalled: Bool = HookServer.copilotHooksInstalled()
    @State var showCopilotDiff: Bool = false
    @State var pendingCopilotJSON: String = ""
    @State var copilotPendingInstall: Bool = true

    @State var museHooksInstalled: Bool = HookServer.museHooksInstalled()
    @State var showMuseDiff: Bool = false
    @State var pendingMuseJSON: String = ""
    @State var musePendingInstall: Bool = true

    @State var openCodePluginInstalled: Bool = HookServer.openCodePluginInstalled()
    @State var showOpenCodeDiff: Bool = false
    @State var pendingOpenCodeContent: String = ""
    @State var openCodePendingInstall: Bool = true

    @State var ampPluginInstalled: Bool = HookServer.ampPluginInstalled()
    @State var showAmpDiff: Bool = false
    @State var pendingAmpContent: String = ""
    @State var ampPendingInstall: Bool = true

    @State var hermesPluginInstalled: Bool = HookServer.hermesPluginInstalled()
    @State var showHermesPluginDiff: Bool = false
    @State var pendingHermesPluginContent: String = ""
    @State var hermesPluginPendingInstall: Bool = true

    @State var showHermesConfigDiff: Bool = false
    @State var pendingHermesConfigContent: String = ""
    @AppStorage("hermesApprovalsEnabled") var hermesApprovalsEnabled: Bool = false
    @State var hermesSupportsApprovals: Bool = false
    #endif

    // Multi-provider chat keys
    @State var googleKey: String   = KeychainStore.shared.get("google-api-key") ?? ""
    @State var openAIKey: String   = KeychainStore.shared.get("openai-api-key") ?? ""
    @State var deepseekKey: String = KeychainStore.shared.get("deepseek-api-key") ?? ""
    @State var qwenKey: String     = KeychainStore.shared.get("qwen-api-key") ?? ""
    @State var moonshotKey: String = KeychainStore.shared.get("moonshot-api-key") ?? ""
    @State var ollamaURL:    String = AppState.shared.ollamaServerURL
    @State var lmstudioURL:  String = AppState.shared.lmstudioServerURL
    @State var connectingOllama:    Bool = false
    @State var connectingLMStudio:  Bool = false

    // Integration keys
    @State var resendKey: String    = KeychainStore.shared.get("resend-api-key")  ?? ""
    @State var resendFrom: String   = KeychainStore.shared.get("resend-from")     ?? ""
    @State var n8nUrl: String       = KeychainStore.shared.get("n8n-url")         ?? ""
    @State var n8nKey: String       = KeychainStore.shared.get("n8n-api-key")     ?? ""
    @State var vercelToken: String  = KeychainStore.shared.get("vercel-token")    ?? ""
    @State var githubToken: String  = KeychainStore.shared.get("github-token")    ?? ""
    @State var stripeKey: String    = KeychainStore.shared.get("stripe-api-key")  ?? ""
    @State var calcomKey: String    = KeychainStore.shared.get("calcom-api-key")  ?? ""
    @State var notionKey: String    = KeychainStore.shared.get("notion-api-key")  ?? ""
    @State var cloudflareKey: String = KeychainStore.shared.get("cloudflare-api-key") ?? ""
    @State var keepassPath: String  = UserDefaults.standard.string(forKey: "keepass-path") ?? ""
    @State var sshStreamHost: String = UserDefaults.standard.string(forKey: "ssh-stream-host") ?? ""
    @State var sshStreamCommand: String = UserDefaults.standard.string(forKey: "ssh-stream-command") ?? "tail -f /var/log/auth.log"
    @State var sshStreamEnabled: Bool = UserDefaults.standard.bool(forKey: "ssh-stream-enabled")
    @State var autoAllowAntigravity: Bool = UserDefaults.standard.bool(forKey: "auto-allow-antigravity")
    @AppStorage(CryptoSettings.exchangeKey)     var cryptoExchange = CryptoExchange.coinbase.rawValue
    @AppStorage(CryptoSettings.currencyKey)     var cryptoCurrency = "EUR"
    @AppStorage(CryptoSettings.coinsKey)        var cryptoCoins = CryptoSettings.defaultCoins
    @AppStorage(CryptoSettings.alertKey)        var cryptoAlert = false
    @AppStorage(CryptoSettings.alertPercentKey) var cryptoAlertPercent = 5.0
    @AppStorage(CoucoudoroSettings.workKey)     var coucoudoroWork = CoucoudoroSettings.defaultWork
    @AppStorage(CoucoudoroSettings.restKey)     var coucoudoroRest = CoucoudoroSettings.defaultRest

    #if !APPSTORE
    @AppStorage("voiceLanguage")       var voiceLanguage: String = "en"
    @AppStorage("voiceListenLanguage") var listenLanguage: String = "auto"
    @AppStorage("voiceTTSEngine")      var ttsEngine: String = "system"
    @AppStorage("voiceElevenGender")   var elevenGender: String = "female"
    @AppStorage("voicePitchFemale")    var pitchFemale: Double = VoiceSettings.defaultPitchFemale
    @AppStorage("voicePitchMale")      var pitchMale: Double = VoiceSettings.defaultPitchMale
    @AppStorage(VoiceSettings.rateKey) var speechRate: Double = VoiceSettings.defaultRate
    #endif

    // Hotkey
    @State var hotkeyFlags: UInt    = AppState.shared.hotkeyFlags
    @State var hotkeyCode: UInt16   = AppState.shared.hotkeyCode

    // Vercel project filter
    @State var vercelProjects: [String] = []
    @State var loadingVercel: Bool = false

    // n8n workflow filter
    @State var n8nWorkflows: [String] = []
    @State var loadingN8n: Bool = false

    // Bindings in minutes for the absence field
    var absenceMinutes: Binding<Double> {
        Binding(
            get: { state.absenceInterval / 60 },
            set: { state.absenceInterval = max(1, $0) * 60 }
        )
    }

    // Connected screens for the Display picker, refreshed when screens change
    @State var connectedScreens: [(uuid: String, name: String)] = []

    // Sidebar selection persisted across sessions
    @AppStorage("settingsSection") var selectedSection: String = "general"
    /// Shown inside the Coucou Flow window (GitHub build): one section, without this window's
    /// sidebar, as the window has its own.
    var embeddedSection: String? = nil
    var section: String { embeddedSection ?? selectedSection }
    /// "agents" for "agents.codex": the section a part belongs to.
    var sectionBase: String { String(section.split(separator: ".").first ?? Substring(section)) }
    /// Shown above the section, inside its scroll (the Coucou window's App card).
    var top: AnyView? = nil

    /// Whether a part of a section shows: all of them when the whole section is asked for
    /// ("agents"), only that one for a page of the Coucou window ("agents.codex").
    func shows(_ part: String) -> Bool {
        section == part || !section.contains(".")
    }
    // Active pills: the pill whose colour palette is open, if any
    @State var colorPalettePill: String? = nil
    #if PHONE_LINK
    @AppStorage("iPhoneSyncEnabled") var iPhoneSyncEnabled = false
    @AppStorage("iPhoneLiveActivityEnabled") var iPhoneLiveActivityEnabled = false
    @AppStorage(LiveActivityRelay.unlockedKey) var iPhoneLiveActivityWhileUnlocked = false
    @AppStorage("iPhoneInstructionsEnabled") var iPhoneInstructionsEnabled = false
    #endif
    @AppStorage(ClaudeHost.terminalCardsKey) var terminalCardsEnabled = false
    @State var customSoundCount = SoundEngine.shared.customized.count

    var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    // MARK: - Body

    var body: some View {
        HStack(spacing: 0) {
            if embeddedSection == nil {
            // Sidebar — 200 pt, sidebar visual effect background
            ZStack(alignment: .topLeading) {
                SidebarBackground()
                VStack(alignment: .leading, spacing: 0) {
                    // Header
                    HStack(alignment: .center, spacing: 10) {
                        Image(nsImage: NSApplication.shared.applicationIconImage)
                            .resizable()
                            .frame(width: 32, height: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Nook")
                                .font(.system(size: 13, weight: .semibold))
                            Text(appVersion)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 10)
                    Divider()
                    List(selection: Binding(
                        get: { Optional(selectedSection) },
                        set: { if let v = $0 { selectedSection = v; statusMessage = "" } }
                    )) {
                        SettingsSidebarRow(title: "General",      icon: "gearshape.fill",                    color: "#8E939C").tag("general")
                        SettingsSidebarRow(title: "Active pills", icon: "square.grid.2x2.fill",              color: "#F5A524").tag("activepills")
                        SettingsSidebarRow(title: "Agents",       icon: "terminal.fill",                     color: "#3B9EFF").tag("agents")
                        SettingsSidebarRow(title: "Chat",         icon: "bubble.left.and.bubble.right.fill", color: "#E07950").tag("chat")
                        SettingsSidebarRow(title: "Integrations", icon: "puzzlepiece.extension.fill",        color: "#7C5CFF").tag("integrations")
                        #if !APPSTORE
                        SettingsSidebarRow(title: "Voice",        icon: "mic.fill",                          color: "#F97316").tag("voice")
                        #endif
                        SettingsSidebarRow(title: "Shortcuts",    icon: "keyboard.fill",                     color: "#6366F1").tag("shortcuts")
                    }
                    .listStyle(.sidebar)
                    .scrollContentBackground(.hidden)
                }
            }
            .frame(width: 200)

            Divider()
            }

            // Detail panel
            VStack(alignment: .leading, spacing: 0) {
                if embeddedSection == nil {
                    Text(sectionTitle)
                        .font(.title2)
                        .fontWeight(.semibold)
                        .padding(.horizontal, 20)
                        .padding(.top, 20)
                        .padding(.bottom, 12)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            if let top { top }
                            sectionContent
                        }
                        .padding(.horizontal, embeddedSection == nil ? 20 : 28)
                        .padding(.top, embeddedSection == nil ? 0 : 20)
                        .padding(.bottom, 16)
                        .frame(maxWidth: embeddedSection == nil ? .infinity : 1100, alignment: .leading)
                    }
                    .settingsSearchScroll(proxy)
                }
                if !statusMessage.isEmpty {
                    Divider()
                    Text(statusMessage)
                        .font(.system(size: 12))
                        .foregroundColor(statusMessage.hasPrefix("❌") ? .red : .secondary)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                }
            }
        }
        .onAppear {
            #if !APPSTORE
            state.refreshPlanRelayState()
            #endif
            guard fetchedModels.isEmpty,
                  let key = KeychainStore.shared.get("anthropic-api-key"), !key.isEmpty else { return }
            Task {
                let models = await ClaudeService.fetchModels(apiKey: key)
                guard !models.isEmpty else { return }
                await MainActor.run {
                    fetchedModels = models
                    let m = state.claudeModel
                    if models.contains(where: { $0.id == m }) {
                        modelChoice = m
                        customModel = ""
                    } else if modelChoice != Self.customModelTag {
                        modelChoice = Self.customModelTag
                        customModel = m
                    }
                }
            }
        }
    }

    // MARK: - Section routing

    var sectionTitle: String {
        switch sectionBase {
        case "general":      return String(localized: "General")
        case "activepills":  return String(localized: "Active pills")
        case "agents":       return String(localized: "Agents")
        case "chat":         return String(localized: "Chat")
        case "integrations": return String(localized: "Integrations")
        case "voice":        return String(localized: "Voice")
        case "shortcuts":    return String(localized: "Shortcuts")
        default:             return String(localized: "General")
        }
    }

    @ViewBuilder private var sectionContent: some View {
        switch sectionBase {
        case "activepills":  activePillsSection
        case "agents":       agentsSection
        case "chat":         chatSection
        case "integrations": integrationsSection
        #if !APPSTORE
        case "voice":        voiceSection
        #endif
        case "shortcuts":
            VStack(alignment: .leading, spacing: 18) {
                ShortcutsSettingsView()
                markHotkeysBox
            }
        default:             generalSection
        }
    }


    // MARK: - Actions

    func applyCustomModel(_ value: String) {
        let id = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !id.isEmpty { state.claudeModel = id }
    }

    func toggleStartup(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() }
            else  { try SMAppService.mainApp.unregister() }
        } catch {
            statusMessage = "❌ Startup: \(error.localizedDescription)"
            launchAtStartup = !on
        }
    }



    #if !APPSTORE
    @State var voicePermissionsGranted: Bool = false
    @ObservedObject var voiceEngine = VoiceEngine.shared
    @State var webKeySaved: Bool = !(KeychainStore.shared.get("anthropic-api-key") ?? "").isEmpty
    @State var elevenKeyDraft: String = ""
    @State var elevenKeySaved: Bool = KeychainStore.shared.get(ElevenLabsTTS.keyName) != nil
    #endif

}
