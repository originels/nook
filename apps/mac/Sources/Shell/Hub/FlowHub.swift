#if !APPSTORE
import AppKit
import Carbon
import SwiftUI

/// The pages of the Coucou window: what Coucou does (Flow, Mail, Mochis, Memory) in the sidebar,
/// and every setting in one place, behind the sidebar's Settings button.
enum HubPage: String, CaseIterable, Identifiable {
    case dictation, notes, insights, dictionary, snippets, styles
    /// Every screenshot taken with ⌘⇧S and ⌘⇧2.
    case captures
    /// The texts you copy, to keep (ClipKeeper.swift).
    case clips
    case mailOverview
    case memorySearch, memoryGraph, memoryRecurrences, memoryUsage
    case mochisTeam, mochisResults, mochisCloud, room
    /// Your Mochis in a Telegram chat (TelegramLink.swift).
    case mochisTelegram
    /// The people who built Mark: a hidden page (seven clicks on Mochi at the top of the sidebar)
    case crew
    // Centralized Mark Tools & Security pages (same Coucou Hub experience)
    case vaultKeePass, markSystem, markCloudDev, markDashboard, markDevTools
    case markAudioMixer, markAudioDevices, markAudioEQ, markReplayClip
    case markChatAI, markTranslate, markAIUsage, markClipboard, markNotes
    case phoneAndMail
    // Settings
    case app, setupPermissions, general, modules, pills, shortcuts, voice, privacy, devices
    /// Flow's dictation settings (the key, the AI, the permission, the recognition).
    case settings, notetakerSettings
    case agentClaude, agentCodex, agentGemini, agentAntigravity, agentCopilot, agentMuse, agentOpenCode, agentAmp, agentHermes
    /// Every agent on one page (kept for links from the notch; the Settings menu lists them one by one).
    case agents
    case chat, integrations
    case mailRules, mailBanned, mailVIP
    case memorySettings

    var id: String { rawValue }

    static let workspacePages: [HubPage] = [.dictation, .markChatAI, .markClipboard, .captures]
    static let mediaPages: [HubPage]     = [.markAudioMixer, .mochisTeam, .memorySearch]
    static let systemPages: [HubPage]    = [.vaultKeePass, .markCloudDev, .phoneAndMail]

    static let agentPages: [HubPage] = [.agentClaude, .agentCodex, .agentGemini, .agentAntigravity, .agentCopilot,
                                        .agentMuse, .agentOpenCode, .agentAmp, .agentHermes]

    /// A page of the Settings menu: the sidebar shows the Settings menu while it is open.
    var isSettings: Bool { HubSettingsGroup.all.contains { $0.pages.contains(self) } || self == .agents }

    /// The section of Settings this page shows ("agents.codex": the Codex box of the agents).
    var settingsSection: String? {
        switch self {
        case .general:          return "general.notch"
        case .app:              return "general.app"
        case .devices:          return "general.devices"
        case .pills:            return "activepills"
        case .agents:           return "agents"
        case .agentClaude:      return "agents.claude"
        case .agentCodex:       return "agents.codex"
        case .agentGemini:      return "agents.gemini"
        case .agentAntigravity: return "agents.antigravity"
        case .agentCopilot:     return "agents.copilot"
        case .agentMuse:        return "agents.muse"
        case .agentOpenCode:    return "agents.opencode"
        case .agentAmp:         return "agents.amp"
        case .agentHermes:      return "agents.hermes"
        case .chat:             return "chat"
        case .integrations:     return "integrations"
        case .voice:            return "voice"
        case .shortcuts:        return "shortcuts"
        default:                return nil
        }
    }

    /// The page showing a section of Settings ("chat", "voice"…), for the notch's links.
    static func forSettings(_ section: String) -> HubPage {
        switch section {
        case "general":      return .general
        case "activepills":  return .pills
        case "agents":       return .agentClaude
        case "chat":         return .chat
        case "integrations": return .integrations
        case "voice":        return .voice
        case "shortcuts":    return .shortcuts
        default:             return allCases.first { $0.settingsSection == section } ?? .general
        }
    }

    /// The colour of an agent's dot in the Settings menu (its pill's colour).
    var agentColor: String? {
        switch self {
        case .agentClaude:      return "#D97757"
        case .agentCodex:       return "#2DD4BF"
        case .agentGemini:      return "#8AB4F8"
        case .agentAntigravity: return "#E879F9"
        case .agentCopilot:     return "#818CF8"
        case .agentMuse:        return "#38BDF8"
        case .agentOpenCode:    return "#4ADE80"
        case .agentAmp:         return "#F59E0B"
        case .agentHermes:      return "#C084FC"
        default:                return nil
        }
    }

    var title: String {
        switch self {
        case .app:          return String(localized: "hub.settings.app")
        case .setupPermissions: return "Autorisations"
        case .general:      return String(localized: "hub.section.notch")
        case .modules:      return "Modules & Nook"
        case .privacy:      return String(localized: "hub.settings.privacy")
        case .devices:      return String(localized: "hub.settings.devices")
        case .phoneAndMail:     return "Téléphone & Mail"
        case .vaultKeePass:     return "Mots de passe"
        case .markSystem:       return "Système & Cleaner"
        case .markCloudDev:     return "Système & Cloud Dev"
        case .markDashboard:    return "SSH & VPN"
        case .markDevTools:     return "GitHub, Docker & Crypto"
        case .markAudioMixer:   return "Audio Studio"
        case .markAudioDevices: return "Sorties & Micro"
        case .markAudioEQ:      return "Égaliseur 10B"
        case .markReplayClip:   return "Replay Clip"
        case .markChatAI:       return "Nook IA & Traduction"
        case .markTranslate:    return "Traduction"
        case .markAIUsage:      return "Usage & Quotas IA"
        case .markClipboard:    return "Presse-papier & Notes"
        case .markNotes:        return "Bloc-notes"
        case .notetakerSettings: return String(localized: "hub.page.notes")
        case .agentClaude:      return "Claude Code"
        case .agentCodex:       return "Codex"
        case .agentGemini:      return "Gemini CLI"
        case .agentAntigravity: return "Antigravity"
        case .agentCopilot:     return "Copilot CLI"
        case .agentMuse:        return "Muse Code"
        case .agentOpenCode:    return "OpenCode"
        case .agentAmp:         return "Amp"
        case .agentHermes:      return "Hermes"
        case .pills:        return String(localized: "Active pills")
        case .agents:       return String(localized: "Agents")
        case .chat:         return String(localized: "Chat")
        case .integrations: return String(localized: "Integrations")
        case .voice:        return String(localized: "Voice")
        case .shortcuts:    return String(localized: "Shortcuts")
        case .dictation:  return "Accueil"
        case .notes:      return String(localized: "hub.page.notes")
        case .insights:   return "Flow & Styles"
        case .dictionary: return String(localized: "hub.page.dictionary")
        case .snippets:   return String(localized: "hub.page.snippets")
        case .styles:     return String(localized: "hub.page.styles")
        case .captures:   return "Captures & Clips"
        case .clips:      return String(localized: "hub.page.clips")
        case .settings:   return String(localized: "hub.page.dictation")
        case .mailOverview: return String(localized: "hub.mail.overview")
        case .mailRules:    return String(localized: "hub.mail.rules")
        case .mailBanned:   return String(localized: "hub.mail.banned")
        case .mailVIP:      return String(localized: "hub.mail.vip")
        case .memorySearch:      return "Mémoire & Galaxie"
        case .memoryGraph:       return String(localized: "hub.page.memory-graph")
        case .memoryRecurrences: return String(localized: "hub.page.memory-recurrences")
        case .mochisTeam:        return "Agents \(FeatureConfigManager.currentAvatarName)"
        case .mochisResults:     return String(localized: "hub.page.mochis-results")
        case .mochisCloud:       return String(localized: "hub.page.mochis-cloud")
        case .room:              return String(localized: "room.title")
        case .mochisTelegram:    return String(localized: "hub.page.mochis-telegram")
        case .crew:              return String(localized: "hub.crew.title")
        case .memoryUsage:       return String(localized: "hub.page.memory-usage")
        case .memorySettings:    return String(localized: "hub.page.memory-settings")
        }
    }

    var symbol: String {
        switch self {
        case .dictation:  return "house.fill"
        case .notes:      return "record.circle"
        case .insights:   return "waveform"
        case .dictionary: return "book.closed"
        case .snippets:   return "bolt"
        case .styles:     return "textformat"
        case .captures:   return "film.stack.fill"
        case .clips:      return "doc.on.clipboard"
        case .settings:   return "mic"
        case .notetakerSettings: return "record.circle"
        case .app:          return "macwindow"
        case .setupPermissions: return "checkmark.shield.fill"
        case .modules:      return "square.grid.2x2.fill"
        case .privacy:      return "hand.raised"
        case .devices:      return "iphone"
        case .phoneAndMail:     return "iphone"
        case .vaultKeePass:     return "lock.fill"
        case .markSystem:       return "cpu"
        case .markCloudDev:     return "server.rack"
        case .markDashboard:    return "network"
        case .markDevTools:     return "shippingbox.fill"
        case .markAudioMixer:   return "slider.horizontal.3"
        case .markAudioDevices: return "speaker.wave.2.fill"
        case .markAudioEQ:      return "dial.medium.fill"
        case .markReplayClip:   return "film.fill"
        case .markChatAI:       return "sparkles"
        case .markTranslate:    return "character.book.closed.fill"
        case .markAIUsage:      return "gauge.with.dots.needle.67percent"
        case .markClipboard:    return "doc.on.clipboard"
        case .markNotes:        return "note.text"
        case .agentClaude, .agentCodex, .agentGemini, .agentAntigravity, .agentCopilot,
             .agentMuse, .agentOpenCode, .agentAmp, .agentHermes: return "terminal"
        case .general:      return "rectangle.topthird.inset.filled"
        case .pills:        return "square.grid.2x2"
        case .agents:       return "terminal"
        case .chat:         return "bubble.left.and.bubble.right"
        case .integrations: return "puzzlepiece.extension"
        case .voice:        return "waveform"
        case .shortcuts:    return "keyboard"
        case .mailOverview: return "tray"
        case .mailRules:    return "line.3.horizontal.decrease"
        case .mailBanned:   return "nosign"
        case .mailVIP:      return "star"
        case .memorySearch:      return "point.3.connected.trianglepath.dotted"
        case .memoryGraph:       return "point.3.connected.trianglepath.dotted"
        case .memoryRecurrences: return "arrow.trianglehead.2.counterclockwise.rotate.90"
        case .mochisTeam:        return "person.2"   // only where an SF Symbol is required; lists draw MochiCrewIcon
        case .mochisResults:     return "tray.full"
        case .mochisCloud:       return "cloud"
        case .room:              return "bed.double.fill"
        case .mochisTelegram:    return "paperplane"
        case .crew:              return "heart"
        case .memoryUsage:       return "chart.bar.xaxis"
        case .memorySettings:    return "archivebox"
        }
    }
}

/// Monochrome OLED theme aligned with physical notch pure black (#000000).
enum HubTheme {
    /// OLED black: the window and the sidebar.
    static let window = Color.black
    static let sidebar = Color.black
    /// The big card on the right, where the pages are.
    static let panel = Color.black
    static let card = Color.black
    static let field = Color.black
    static let line = Color.white.opacity(0.08)
    static let text = Color(hex: "#F5F6F8")
    static let body = Color(hex: "#E1E3E6")
    static let secondary = Color(hex: "#8E939C")
    static let muted = Color(hex: "#6B7079")
    static let accent = Color(hex: "#F5F6F8")
    static let onAccent = Color(hex: "#0A0B0E")
    static let green = Color(hex: "#E5E7EB")
    static let red = Color(hex: "#FF453A")
    /// Monochrome participant tones.
    static let speakers: [Color] = ["#F5F6F8", "#D1D5DB", "#9CA3AF", "#6B7079"].map { Color(hex: $0) }

    static func speaker(_ index: Int) -> Color { speakers[max(0, index) % speakers.count] }
}

private struct HubPageKey: EnvironmentKey {
    static let defaultValue: HubPage = .dictation
}

extension EnvironmentValues {
    /// The page shown, for the colour and the Mochis of its top band.
    var hubPage: HubPage {
        get { self[HubPageKey.self] }
        set { self[HubPageKey.self] = newValue }
    }
}

extension HubPage {
    /// The line under the title of the notch's pages.
    static func notchSubtitle(_ page: HubPage) -> String? {
        switch page {
        case .general:      return String(localized: "hub.notch.general")
        case .pills:        return String(localized: "hub.notch.pills")
        case .agents:       return String(localized: "hub.notch.agents")
        case .chat:         return String(localized: "hub.notch.chat")
        case .integrations: return String(localized: "hub.notch.integrations")
        case .voice:        return String(localized: "hub.notch.voice")
        case .shortcuts:    return String(localized: "hub.notch.shortcuts")
        default:            return nil
        }
    }
}

@MainActor
final class HubRouter: ObservableObject {
    @Published var page: HubPage = .dictation {
        didSet {
            // The crew's page covers the whole window: it remembers the page under it, and the rest forget it.
            if page == .crew { if oldValue != .crew { beforeCrew = oldValue }; return }
            if page.isSettings { lastSettings = page } else { lastContent = page }
        }
    }
    /// The page the crew's page was opened from, where it closes to.
    private(set) var beforeCrew: HubPage = .dictation
    /// Where the Settings menu's back arrow returns, and where its button opens.
    private(set) var lastContent: HubPage = .dictation
    private(set) var lastSettings: HubPage = .app
}

/// Opens the Coucou Flow window: the history of the dictations, the Notetaker, the numbers, the
/// dictionary, the snippets, the styles and the settings of the dictation.
@MainActor
final class FlowHubController {
    static let shared = FlowHubController()
    let router = HubRouter()
    let windowState = HubWindowState()
    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?
    private var hiddenForCapture = false

    var isWindowVisible: Bool { window?.isVisible == true }

    static let showInDockKey = "coucouShowInDock"
    static let openAtLaunchKey = "coucouOpenAtLaunch"

    /// Whether Mark stays in the Dock permanently. False by default so closing the Hub leaves only the Notch running cleanly.
    static var showInDock: Bool {
        get { UserDefaults.standard.object(forKey: showInDockKey) as? Bool ?? false }
        set {
            UserDefaults.standard.set(newValue, forKey: showInDockKey)
            let hubVisible = FlowHubController.shared.window?.isVisible == true
            NSApp.setActivationPolicy((newValue || hubVisible) ? .regular : .accessory)
            if newValue || hubVisible { NSApp.activate(ignoringOtherApps: true) }
        }
    }

    /// Silent launch into Notch + Menu Bar by default (user opens Hub whenever needed, and closing it keeps the Notch alive).
    static var openAtLaunch: Bool {
        get { UserDefaults.standard.object(forKey: openAtLaunchKey) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: openAtLaunchKey) }
    }

    /// Whether macOS opened Coucou at login, rather than you from the Finder, the Dock or Spotlight.
    static func launchedAtLogin() -> Bool {
        if let event = NSAppleEventManager.shared().currentAppleEvent,
           event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem) {
            return true
        }
        // A login item started by launchd may come without that flag: the first minutes after
        // the Mac starts count as a login.
        return ProcessInfo.processInfo.systemUptime < 180
    }

    func show(_ page: HubPage? = nil) {
        if let page { router.page = page }
        NSApp.setActivationPolicy(.regular)
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
                           styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                           backing: .buffered, defer: false)
        win.title = "Nook"
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.appearance = NSAppearance(named: .darkAqua)
        win.backgroundColor = .black
        win.contentView = NSHostingView(rootView: FlowHubView(router: router, windowState: windowState))
        windowState.watch(win)
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: win,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                if !FlowHubController.showInDock {
                    // Revert to accessory mode after closing so Dock/Cmd+Tab clear out while Notch keeps running 24/7.
                    DispatchQueue.main.async {
                        NSApp.setActivationPolicy(.accessory)
                    }
                }
            }
        }
        win.contentMinSize = NSSize(width: 940, height: 600)
        win.isReleasedWhenClosed = false
        win.setFrameAutosaveName("CoucouFlowWindow")
        if !win.setFrameUsingName("CoucouFlowWindow") { win.center() }
        window = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func hide() {
        window?.performClose(nil)
    }

    func hideForCapture() {
        guard let window, window.isVisible else { return }
        hiddenForCapture = true
        window.orderOut(nil)
    }

    func restoreAfterCaptureIfNeeded() {
        guard hiddenForCapture else { return }
        hiddenForCapture = false
        show()
    }

    func clearHiddenCaptureState() {
        hiddenForCapture = false
    }
}

struct FlowHubView: View {
    @ObservedObject var router: HubRouter
    @ObservedObject var windowState: HubWindowState

    private var crew: Bool { router.page == .crew }

    var body: some View {
        ZStack {
            app
                // the crew bursts in: the app is blown away behind it
                .scaleEffect(crew ? 0.86 : 1)
                .blur(radius: crew ? 24 : 0)
                .opacity(crew ? 0 : 1)
                .allowsHitTesting(!crew)
            #if !APPSTORE
            if crew {
                HubCrewPage { withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { router.page = router.beforeCrew } }
                    .transition(.asymmetric(insertion: .scale(scale: 1.25).combined(with: .opacity),
                                            removal: .scale(scale: 0.9).combined(with: .opacity)))
                    .zIndex(1)
            }
            #endif
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.72), value: crew)
        .background(HubTheme.window)
        .foregroundColor(HubTheme.text)
        .preferredColorScheme(.dark)
        .tint(HubTheme.accent)
        .groupBoxStyle(HubGroupBoxStyle())
        .environment(\.hubVisible, windowState.visible)
        .environment(\.hubPage, router.page)
    }

    private var app: some View {
        HStack(spacing: 0) {
            HubSidebar(router: router)
                .offset(x: crew ? -260 : 0)
            // The pages sit in one big card, like Wispr Flow's window.
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(HubTheme.panel)
                )
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.07)))
                .padding(.top, 10)
                .padding(.bottom, 10)
                .padding(.trailing, 10)
        }
    }

    @ViewBuilder private var page: some View {
        // under the crew's page, the page it was opened from
        switch crew ? router.beforeCrew : router.page {
        case .dictation, .insights, .dictionary, .snippets, .styles:
            HubHomePage(router: router)
        case .notes:
            HubClipboardAndNotesPage(tab: .notes)
        case .markClipboard, .clips:
            HubClipboardAndNotesPage(tab: .clipboard)
        case .markNotes:
            HubClipboardAndNotesPage(tab: .notes)
        case .captures:
            HubCapturesAndClipsPage(tab: .captures)
        case .markReplayClip:
            HubCapturesAndClipsPage(tab: .clips)
        case .settings:          HubSettingsPage(part: .dictation)
        case .notetakerSettings: HubSettingsPage(part: .notetaker)
        case .privacy:           HubSettingsPage(part: .privacy)
        case .phoneAndMail:      HubPhoneAndMailPage(router: router, tab: .mobile)
        case .mochisTelegram:    HubPhoneAndMailPage(router: router, tab: .messaging)
        case .mailOverview:      HubPhoneAndMailPage(router: router, tab: .mail)
        case .mailRules:    HubMailRulesPage()
        case .mailBanned:   HubMailBannedPage()
        case .mailVIP:      HubMailVIPPage()
        #if !APPSTORE
        case .memorySearch:      HubMemoryUnifiedPage(router: router, tab: .search)
        case .memoryGraph:       HubMemoryUnifiedPage(router: router, tab: .graph)
        case .memoryRecurrences: HubMemoryUnifiedPage(router: router, tab: .recurrences)
        case .memoryUsage:       HubMemoryUnifiedPage(router: router, tab: .usage)
        case .mochisTeam:        HubMochisUnifiedPage(router: router, tab: .team)
        case .mochisResults:     HubMochisUnifiedPage(router: router, tab: .results)
        case .mochisCloud:       HubMochisUnifiedPage(router: router, tab: .team)
        case .room:              HubMochisUnifiedPage(router: router, tab: .room)
        case .memorySettings:    HubMemorySettingsPage()
        #endif
        case .vaultKeePass:
            HubKeePassPage()
        case .markCloudDev:
            HubDevSystemPage(tab: .cloud)
        case .markDevTools:
            HubDevSystemPage(tab: .dev)
        case .markDashboard:
            HubDevSystemPage(tab: .network)
        case .markSystem:
            HubDevSystemPage(tab: .system)
        case .markAudioMixer:
            HubAudioStudioPage(tab: .mixer)
        case .markAudioDevices:
            HubAudioStudioPage(tab: .devices)
        case .markAudioEQ:
            HubAudioStudioPage(tab: .eq)
        case .markChatAI:
            HubAITranslatePage(tab: .chat)
        case .markTranslate:
            HubAITranslatePage(tab: .translate)
        case .markAIUsage:
            HubAITranslatePage(tab: .usage)
        case .setupPermissions:
            HubPermissionsSetupPage(router: router)
        case .modules:
            HubPageScaffold(
                title: "Modules & Nook",
                subtitle: "Active ou désactive tes modules, personnalise \(FeatureConfigManager.currentAvatarName) et installe les outils."
            ) {
                HubCard(padding: 20) {
                    SetupConfiguratorView(embeddedInHub: true, onDone: { router.page = .dictation })
                }
            }
        default:
            if let section = router.page.settingsSection {
                VStack(alignment: .leading, spacing: 0) {
                    HubHero(page: router.page, title: router.page.title, subtitle: HubPage.notchSubtitle(router.page))
                        .padding(.horizontal, 28)
                        .padding(.top, 24)
                    if router.page == .app {
                        // Coucou's window and its onboarding, above the app's startup, updates and language
                        SettingsView(embeddedSection: section, top: AnyView(HubAppCard()))
                            .id(section)
                    } else {
                        SettingsView(embeddedSection: section)
                            .id(section)
                    }
                }
            }
        }
    }
}

// MARK: - Sidebar

private struct HubSidebar: View {
    @ObservedObject var router: HubRouter
    @ObservedObject private var search = SettingsSearch.shared
    /// The open section ("workspace", "media", "security"; "" = all closed).
    @State private var openSection = UserDefaults.standard.string(forKey: "hub.sidebar.open-section") ?? "workspace"
    /// The same, for the groups of the Settings menu.
    @State private var openGroup = UserDefaults.standard.string(forKey: "hub.sidebar.open-settings-group") ?? "general"

    private var inSettings: Bool { router.page.isSettings }

    #if !APPSTORE
    /// Seven clicks in a row on Mochi and the name open the crew's page.
    @State private var knock = HubSecretKnock()
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    HubLiveMochi(size: 24)
                        .offset(y: -3)
                    Text(verbatim: "Nook")
                        .font(.system(size: 16, weight: .bold))
                        .lineLimit(1)
                        .fixedSize()
                }
                #if !APPSTORE
                .background(GeometryReader { geo in
                    Color.clear
                        .onAppear { knock.frame = geo.frame(in: .global) }
                        .onChange(of: geo.frame(in: .global)) { knock.frame = geo.frame(in: .global) }
                })
                #endif
                Spacer(minLength: 6)
            }
            .padding(.horizontal, 6)
            .padding(.top, 18)
            .padding(.bottom, 10)

            HubSearchField()
                .padding(.bottom, 10)

            ScrollView {
                if !search.query.trimmingCharacters(in: .whitespaces).isEmpty {
                    HubSearchResults(router: router)
                } else if inSettings {
                    settingsMenu
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                } else {
                    sections(HubSidebarSection.all, open: $openSection)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
            }
            .scrollIndicators(.never)
            .clipped()

            if !inSettings {
                HubSidebarSettingsButton { withAnimation(HubSidebarMotion.slide) { router.page = router.lastSettings } }
                    .padding(.top, 6)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .frame(width: 204)
        .frame(maxHeight: .infinity)
        .background(HubTheme.sidebar)
        .animation(HubSidebarMotion.slide, value: inSettings)
        #if !APPSTORE
        .onAppear {
            knock.start {
                NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.proud)
                router.page = .crew
            }
        }
        .onDisappear { knock.stop() }
        #endif
        .onChange(of: openSection) { UserDefaults.standard.set(openSection, forKey: "hub.sidebar.open-section") }
        .onChange(of: openGroup) { UserDefaults.standard.set(openGroup, forKey: "hub.sidebar.open-settings-group") }
        .onChange(of: router.page, initial: true) {
            if let section = HubSidebarSection.all.first(where: { $0.pages.contains(router.page) }), section.id != openSection {
                withAnimation(HubSidebarMotion.open) { openSection = section.id }
            }
            if let group = HubSettingsGroup.all.first(where: { $0.pages.contains(router.page) }), group.id != openGroup {
                withAnimation(HubSidebarMotion.open) { openGroup = group.id }
            }
        }
    }

    /// The Settings menu: the way back, then the settings by what they belong to.
    private var settingsMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            HubSidebarBack(title: String(localized: "hub.page.settings")) {
                withAnimation(HubSidebarMotion.slide) { router.page = router.lastContent }
            }
            .padding(.bottom, 6)
            sections(HubSettingsGroup.all.map { HubSidebarSection(id: $0.id, title: $0.title, pages: $0.pages) }, open: $openGroup)
        }
    }

    private func sections(_ list: [HubSidebarSection], open: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, section in
                HubSidebarHeader(text: section.title, open: open.wrappedValue == section.id) {
                    withAnimation(HubSidebarMotion.open) {
                        open.wrappedValue = open.wrappedValue == section.id ? "" : section.id
                    }
                }
                .padding(.top, index == 0 ? 0 : 6)
                HubSidebarGroup(open: open.wrappedValue == section.id) {
                    ForEach(Array(section.pages.enumerated()), id: \.element) { i, page in
                        HubSidebarItem(page: page, selected: router.page == page) { router.page = page }
                            .modifier(HubSidebarReveal(open: open.wrappedValue == section.id, index: i, count: section.pages.count))
                    }
                }
            }
        }
    }
}

/// The sections of the sidebar, in order.
private struct HubSidebarSection: Identifiable {
    let id: String
    let title: String
    let pages: [HubPage]

    static var all: [HubSidebarSection] {
        [
            HubSidebarSection(id: "workspace", title: "Workspace & IA",         pages: HubPage.workspacePages),
            HubSidebarSection(id: "media",     title: "Médias & Agents",        pages: HubPage.mediaPages),
            HubSidebarSection(id: "security",  title: "Sécurité, Dev & Mobile", pages: HubPage.systemPages),
        ]
    }
}

/// The groups of the Settings menu, in order: every setting of Coucou, by what it belongs to.
struct HubSettingsGroup: Identifiable {
    let id: String
    let title: String
    let pages: [HubPage]

    static let all: [HubSettingsGroup] = [
        HubSettingsGroup(id: "general", title: String(localized: "General"),
                         pages: [.app, .setupPermissions, .general, .modules, .pills, .shortcuts, .privacy, .devices]),
        HubSettingsGroup(id: "agents", title: String(localized: "Agents"), pages: HubPage.agentPages + [.chat]),
        HubSettingsGroup(id: "integrations", title: String(localized: "Integrations"), pages: [.integrations]),
        HubSettingsGroup(id: "mail", title: "Mail", pages: [.mailRules, .mailBanned, .mailVIP]),
        HubSettingsGroup(id: "memory", title: String(localized: "hub.section.memory"), pages: [.memorySettings]),
    ]
}

/// "Settings", at the foot of the sidebar, set apart from the sections.
private struct HubSidebarSettingsButton: View {
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "gearshape")
                    .font(.system(size: 12.5, weight: .medium))
                    .frame(width: 18)
                Text(String(localized: "hub.page.settings"))
                    .font(.system(size: 12.5, weight: .medium))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .opacity(hover ? 1 : 0.5)
            }
            .foregroundColor(hover ? HubTheme.text : Color(hex: "#B7BBC2"))
            .padding(.horizontal, 8)
            .frame(height: 29)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(hover ? 0.05 : 0)))
            .overlay(alignment: .top) { Rectangle().fill(HubTheme.line).frame(height: 1).offset(y: -4) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// The top of the Settings menu: the way back to the pages.
private struct HubSidebarBack: View {
    let title: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 0)
            }
            .foregroundColor(hover ? HubTheme.text : Color(hex: "#D5D8DD"))
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(hover ? 0.05 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// A section's pages, unfolding: the group's height grows from 0 to its full height (measured,
/// so the pages below slide down with it), and the pages appear one after the other.
private enum HubSidebarMotion {
    static var open: Animation { .spring(response: 0.38, dampingFraction: 0.86) }
    /// Into the Settings menu and back.
    static var slide: Animation { .spring(response: 0.42, dampingFraction: 0.9) }
}

private struct HubSidebarGroup<Content: View>: View {
    let open: Bool
    @ViewBuilder var content: () -> Content
    @State private var height: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 2) { content() }
            .padding(.top, 2)
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { g in
                Color.clear.preference(key: HubSidebarHeightKey.self, value: g.size.height)
            })
            .onPreferenceChange(HubSidebarHeightKey.self) { height = $0 }
            .frame(height: open ? height : 0, alignment: .top)
            .clipped()
            .animation(HubSidebarMotion.open, value: open)
            .allowsHitTesting(open)
            .accessibilityHidden(!open)
    }
}

private struct HubSidebarHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Each page of an opening section fades in and drops into place a beat after the one above it;
/// closing, they leave together, bottom first.
private struct HubSidebarReveal: ViewModifier {
    let open: Bool
    let index: Int
    let count: Int

    func body(content: Content) -> some View {
        content
            .opacity(open ? 1 : 0)
            .offset(y: open ? 0 : -8)
            .scaleEffect(open ? 1 : 0.97, anchor: .topLeading)
            .animation(open
                       ? .spring(response: 0.36, dampingFraction: 0.82).delay(0.04 + Double(index) * 0.028)
                       : .easeIn(duration: 0.2).delay(Double(count - 1 - index) * 0.02),
                       value: open)
    }
}

/// "FLOW", "NOTCH": the small capitals above a group of pages. A click opens or closes the group;
/// the chevron says which.
private struct HubSidebarHeader: View {
    let text: String
    var open = false
    var action: () -> Void = {}
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(text.uppercased(with: .current))
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(1.2)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .opacity(hover || open ? 1 : 0.6)
            }
            .foregroundColor(open || hover ? Color(hex: "#B7BBC2") : HubTheme.muted)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(hover ? 0.03 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(open ? String(localized: "hub.section.open") : String(localized: "hub.section.closed"))
    }
}

private struct HubSidebarItem: View {
    let page: HubPage
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if page.agentColor != nil {
                    Circle().fill(selected ? Color(hex: "#F5F6F8") : Color.white.opacity(0.42)).frame(width: 6, height: 6).frame(width: 18)
                } else {
                    page.icon(size: 12.5)
                        .frame(width: 18)
                }
                Text(page.title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                Spacer(minLength: 0)
            }
            .foregroundColor(selected ? HubTheme.text : Color(hex: "#9CA3AF"))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(selected ? Color.white.opacity(0.095) : (hover ? Color.white.opacity(0.045) : Color.clear)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(selected ? Color.white.opacity(0.14) : Color.clear, lineWidth: 0.75))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: - Shared pieces

extension HubPage {
    /// The page's icon in lists: an SF Symbol, or for Mochis a little crew of Mochis drawn in the
    /// same line weight.
    @ViewBuilder
    func icon(size: CGFloat) -> some View {
        if self == .mochisTeam {
            MochiCrewIcon().frame(width: size * 1.45, height: size * 1.05)
        } else {
            Image(systemName: symbol).font(.system(size: size, weight: .medium))
        }
    }
}

/// Two Mochis: a big one in outline and a little solid one beside it, both with their eyes — the
/// icon of the Mochis page. Drawn in the current foreground colour, like an SF Symbol.
struct MochiCrewIcon: View {
    var body: some View {
        Canvas { ctx, size in
            let k = size.width / 20, line = max(1.2, 1.45 * k)
            func eyes(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ eyeW: CGFloat, _ eyeH: CGFloat) -> Path {
                var p = Path()
                let cy = (y + h * 0.5) * k, gap = w * 0.18 * k
                for dx in [-gap, gap] {
                    p.addRoundedRect(in: CGRect(x: (x + w / 2) * k + dx - eyeW * k / 2, y: cy - eyeH * k / 2, width: eyeW * k, height: eyeH * k),
                                     cornerSize: CGSize(width: eyeW * k / 2, height: eyeW * k / 2))
                }
                return p
            }
            func body(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
                Path(roundedRect: CGRect(x: x * k, y: y * k, width: w * k, height: h * k), cornerRadius: h * 0.4 * k, style: .continuous)
            }
            // the big one: outline + eyes
            ctx.stroke(body(0.9, 2.5, 11.6, 9.4), with: .foreground, lineWidth: line)
            ctx.fill(eyes(0.9, 2.5, 11.6, 9.4, 1.5, 2.7), with: .foreground)
            // the little one: solid, its eyes cut out
            ctx.drawLayer { l in
                l.fill(body(13.6, 5.8, 6.2, 5.4), with: .foreground)
                l.blendMode = .destinationOut
                l.fill(eyes(13.6, 5.8, 6.2, 5.4, 1.1, 1.8), with: .color(.black))
            }
        }
    }
}

/// Mochi as a small logo: the white body and its two eyes.
struct HubMochi: View {
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.33, style: .continuous)
                .fill(LinearGradient(colors: [.white, Color(hex: "#C9CBD1")], startPoint: .top, endPoint: .bottom))
            HStack(spacing: size * 0.2) {
                Capsule().fill(Color(hex: "#1A1412")).frame(width: size * 0.11, height: size * 0.22)
                Capsule().fill(Color(hex: "#1A1412")).frame(width: size * 0.11, height: size * 0.22)
            }
        }
        .frame(width: size, height: size * 0.72)
    }
}

/// A page: its title, an optional line under it, and the content, scrolling.
struct HubPageScaffold<Trailing: View, Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    @Environment(\.hubPage) private var page
    @Environment(\.hubTopBar) private var hubTopBar

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HubHero(page: page, title: title, subtitle: subtitle, trailing: trailing)
                    if let hubTopBar {
                        hubTopBar
                    }
                    content()
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 18)
                .frame(maxWidth: 1100, alignment: .leading)
            }
            .scrollIndicators(.automatic)
            .settingsSearchScroll(proxy)
        }
    }
}

extension HubPageScaffold where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = { EmptyView() }
        self.content = content
    }
}

/// Compact OLED monochrome card matching Clipboard & Passwords surfaces.
struct HubCard<Content: View>: View {
    var padding: CGFloat = 12
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content() }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
    }
}

/// Small caps section label.
struct HubLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased(with: .current))
            .font(.system(size: 10.5, weight: .bold))
            .tracking(1.1)
            .foregroundColor(HubTheme.muted)
    }
}

/// Dense settings/tool row: label left, control right.
struct HubRow<Control: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .medium))
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundColor(HubTheme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.vertical, 1)
    }
}

struct HubDivider: View {
    var body: some View { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
}

/// Crisp white (primary) or subtle OLED dark (secondary) button matching Clipboard & Passwords pills.
struct HubButtonStyle: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: primary ? .semibold : .medium))
            .foregroundColor(primary ? Color(hex: "#0A0B0E") : HubTheme.text)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(primary ? Color(hex: "#F5F6F8") : Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(primary ? Color.clear : Color.white.opacity(0.10), lineWidth: 0.75))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Rectangle())
    }
}

/// Compact square icon button (copy, delete, pin) matching Notch 22–27pt controls.
struct HubIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(hover ? HubTheme.text : Color(hex: "#A4A9B1"))
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(hover ? 0.10 : 0.055)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .onHover { hover = $0 }
    }
}

/// Dense dark monochrome text field matching Notch search bars.
struct HubField: View {
    let placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void = {}

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: 11.5))
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.055)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
            .onSubmit(onSubmit)
    }
}

/// Lays its children out in rows, wrapping to the next row when one is full (the dictionary's words).
struct HubWrap: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        // asked for its ideal size (no width, or an infinite one): its widest row, never infinity
        let given = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        return CGSize(width: given ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

extension NSPasteboard {
    /// Copies plain text, as the copy buttons of the window do.
    @MainActor static func copyText(_ text: String) {
        general.clearContents()
        general.setString(text, forType: .string)
    }
}

#endif
