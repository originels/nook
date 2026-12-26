#if !APPSTORE
import AppKit
import Carbon
import SwiftUI

/// The pages of the Coucou window: what Coucou does (Flow, Mail, Mochis, Memory) in the sidebar,
/// and every setting in one place, behind the sidebar's Settings button.
enum HubPage: String, CaseIterable, Identifiable {
    /// The home: every plugin, a search, and Nook's own pages (no sidebar).
    case explorer
    /// The page of one plugin (`HubRouter.pluginID`).
    case plugin
    case dictation, notes, insights, dictionary, snippets, styles
    /// Every screenshot taken with ⌘⇧S and ⌘⇧2.
    case captures
    /// The texts you copy, to keep (ClipKeeper.swift).
    case clips
    case room
    /// The people who built Mark: a hidden page (seven clicks on Mochi at the top of the sidebar)
    case crew
    // Centralized Mark Tools & Security pages (same Coucou Hub experience)
    case vaultKeePass, markSystem
    case markAudioMixer, markAudioDevices, markAudioEQ, markReplayClip
    case markChatAI, markTranslate, markAIUsage, markClipboard, markNotes
    /// Tokens, cost, sessions and limits of Claude Code and Codex.
    case aiStats
    /// What the notch shows when it opens, and in which order.
    case notchHome
    /// Which icons the Mac's menu bar shows.
    case menuBar
    /// What Nook puts on the Touch Bar: only on a Mac that has one.
    case touchBar
    /// The shares followed by the notch's Bourse page and its card on Home.
    case stocks
    /// The Étagère's files and the Météo's cities.
    case shelf, weather
    /// The Profils plugin: Nook with the modes Concentration.
    case profiles
    // Settings
    case app, setupPermissions, general, modules, pills, shortcuts, voice, privacy
    /// Flow's dictation settings (the key, the AI, the permission, the recognition).
    case settings, notetakerSettings
    case agentClaude, agentCodex, agentGemini, agentAntigravity, agentCopilot, agentMuse, agentOpenCode, agentAmp, agentHermes
    /// Every agent on one page (kept for links from the notch; the Settings menu lists them one by one).
    case agents
    case chat, integrations

    var id: String { rawValue }

    static let dailyPages: [HubPage] = [.markClipboard, .captures, .vaultKeePass, .stocks]
    static let macPages: [HubPage]   = [.notchHome, .menuBar] + (NookTouchBar.isAvailable ? [.touchBar] : []) + [.markAudioMixer, .markSystem]
    static let aiPages: [HubPage]    = [.aiStats, .markChatAI, .agents]
    static let markPages: [HubPage]  = [.room]

    static let agentPages: [HubPage] = [.agentClaude, .agentCodex, .agentGemini, .agentAntigravity, .agentCopilot,
                                        .agentMuse, .agentOpenCode, .agentAmp, .agentHermes]

    /// A page of the Settings menu: the sidebar shows the Settings menu while it is open.
    var isSettings: Bool { HubSettingsGroup.all.contains { $0.pages.contains(self) } }

    /// The section of Settings this page shows ("agents.codex": the Codex box of the agents).
    var settingsSection: String? {
        switch self {
        case .general:          return "general.notch"
        case .app:              return "general.app"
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
        case "agents":       return .agents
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
        case .explorer:     return "Nook"
        case .plugin:       return tr("Plugin")
        case .app:          return String(localized: "hub.settings.app")
        case .setupPermissions: return tr("Autorisations")
        case .general:      return String(localized: "hub.section.notch")
        case .modules:      return tr("Modules & Nook")
        case .privacy:      return String(localized: "hub.settings.privacy")
        case .notchHome:        return tr("Organiser l’encoche")
        case .menuBar:          return tr("Barre des menus")
        case .touchBar:         return "Touch Bar"
        case .stocks:           return tr("Bourse")
        case .shelf:            return tr("Étagère")
        case .weather:          return tr("Météo")
        case .profiles:         return tr("Profils")
        case .vaultKeePass:     return tr("Mots de passe")
        case .markSystem:       return tr("Système & Cleaner")
        case .markAudioMixer:   return "Audio Studio"
        case .markAudioDevices: return tr("Sorties & Micro")
        case .markAudioEQ:      return tr("Égaliseur 10B")
        case .markReplayClip:   return "Replay Clip"
        case .markChatAI:       return tr("Usage IA & Traduction")
        case .markTranslate:    return tr("Traduction")
        case .markAIUsage:      return tr("Usage & Quotas IA")
        case .aiStats:          return tr("Stats IA")
        case .markClipboard:    return tr("Presse-papier & Notes")
        case .markNotes:        return tr("Bloc-notes")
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
        case .agents:       return tr("Agents de code")
        case .chat:         return String(localized: "Chat")
        case .integrations: return String(localized: "Integrations")
        case .voice:        return String(localized: "Voice")
        case .shortcuts:    return String(localized: "Shortcuts")
        case .dictation:  return tr("Accueil")
        case .notes:      return String(localized: "hub.page.notes")
        case .insights:   return "Flow & Styles"
        case .dictionary: return String(localized: "hub.page.dictionary")
        case .snippets:   return String(localized: "hub.page.snippets")
        case .styles:     return String(localized: "hub.page.styles")
        case .captures:   return "Captures & Clips"
        case .clips:      return String(localized: "hub.page.clips")
        case .settings:   return String(localized: "hub.page.dictation")
        case .room:              return tr("Apparence")
        case .crew:              return String(localized: "hub.crew.title")
        }
    }

    var symbol: String {
        switch self {
        case .explorer:   return "square.grid.2x2"
        case .plugin:     return "puzzlepiece.extension"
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
        case .notchHome:        return "rectangle.topthird.inset.filled"
        case .menuBar:          return "menubar.rectangle"
        case .touchBar:         return "rectangle.and.hand.point.up.left.fill"
        case .stocks:           return "chart.line.uptrend.xyaxis"
        case .shelf:            return "tray.full"
        case .weather:          return "cloud.sun.fill"
        case .profiles:         return "moon.fill"
        case .vaultKeePass:     return "lock.fill"
        case .markSystem:       return "cpu"
        case .markAudioMixer:   return "slider.horizontal.3"
        case .markAudioDevices: return "speaker.wave.2.fill"
        case .markAudioEQ:      return "dial.medium.fill"
        case .markReplayClip:   return "film.fill"
        case .markChatAI:       return "sparkles"
        case .markTranslate:    return "character.book.closed.fill"
        case .markAIUsage:      return "gauge.with.dots.needle.67percent"
        case .aiStats:          return "chart.bar.xaxis"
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
        case .room:              return "tshirt.fill"
        case .crew:              return "heart"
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
    /// The plugin the plugin page shows.
    @Published var pluginID: String = ""
    @Published var page: HubPage = .explorer {
        didSet {
            // No more home page, nor a page for Mark: the Explorer and Settings take their place.
            if page == .dictation { page = .explorer; return }
            if page == .room { page = .app; return }
            // The crew's page covers the whole window: it remembers the page under it, and the rest forget it.
            if page == .crew { if oldValue != .crew { beforeCrew = oldValue }; return }
            if page.isSettings { lastSettings = page } else { lastContent = page }
        }
    }
    /// The page the crew's page was opened from, where it closes to.
    private(set) var beforeCrew: HubPage = .explorer
    /// Where the Settings menu's back arrow returns, and where its button opens.
    private(set) var lastContent: HubPage = .explorer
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

    static let hubSize = NSSize(width: 1100, height: 720)

    func show(_ page: HubPage? = nil) {
        if let page { router.page = page }
        NSApp.setActivationPolicy(.regular)
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let win = NSWindow(contentRect: NSRect(origin: .zero, size: Self.hubSize),
                           styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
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
                // Closing the Hub takes Nook out of the Dock and ⌘Tab; the notch keeps running.
                // The Hub comes back from the notch (its Hub button) or the menu bar.
                DispatchQueue.main.async {
                    NSApp.setActivationPolicy(.accessory)
                }
            }
        }
        win.isReleasedWhenClosed = false
        win.setFrameAutosaveName("CoucouFlowWindow")
        // One size only: the Hub can't be resized. Only where it was is remembered.
        if win.setFrameUsingName("CoucouFlowWindow") {
            win.setContentSize(Self.hubSize)
        } else {
            win.center()
        }
        window = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// ⌘Q and the Dock's Quitter: the Hub closes, Nook stays in the notch.
    func hide() {
        // On another Space close() may do nothing: hidden for sure, and out of the Dock.
        if let window, window.isVisible { window.close(); window.orderOut(nil) }
        NSApp.setActivationPolicy(.accessory)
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
        .liveLanguage()
    }

    /// Explorer mode: no sidebar. Only Settings keeps its menu, for its many sections.
    private var showsSidebar: Bool { (crew ? router.beforeCrew : router.page).isSettings }

    private var app: some View {
        HStack(spacing: 0) {
            if showsSidebar {
                HubSidebar(router: router)
                    .offset(x: crew ? -260 : 0)
            }
            // The pages sit in one big card, like Wispr Flow's window.
            VStack(spacing: 0) {
                if !showsSidebar && router.page != .explorer && router.page != .crew {
                    HubBackBar(router: router)
                }
                page
            }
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
        HubPageView(page: crew ? router.beforeCrew : router.page, router: router)
    }
}

/// One page of the Hub, by its name: in the window, or in the plugin window over the Explorer.
struct HubPageView: View {
    let page: HubPage
    @ObservedObject var router: HubRouter

    var body: some View {
        switch page {
        case .explorer:
            HubExplorerPage(router: router)
        case .plugin:
            HubPluginPage(router: router)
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
        case .notchHome:         HubNotchHomePage()
        case .menuBar:           HubMenuBarPage()
        case .touchBar:          HubTouchBarPage()
        case .stocks:            HubStocksPage()
        case .shelf:             HubShelfPage()
        case .weather:           HubWeatherPage()
        case .profiles:          HubProfilesPage()
        #if !APPSTORE
        case .room:              HubMarkLookPage()
        #endif
        case .vaultKeePass:
            HubKeePassPage()
        case .markSystem:
            HubSystemPage()
        case .markAudioMixer:
            HubAudioStudioPage(tab: .mixer)
        case .markAudioDevices:
            HubAudioStudioPage(tab: .devices)
        case .markAudioEQ:
            HubAudioStudioPage(tab: .eq)
        case .markChatAI:
            HubAITranslatePage(tab: .usage)
        case .markTranslate:
            HubAITranslatePage(tab: .translate)
        case .markAIUsage:
            HubAITranslatePage(tab: .usage)
        case .aiStats:
            HubAIStatsPage()
        case .setupPermissions:
            HubPermissionsSetupPage(router: router)
        case .modules:
            HubPageScaffold(
                title: tr("Modules & Nook"),
                subtitle: tr("Active ou désactive tes modules, personnalise %1$@ et installe les outils.", FeatureConfigManager.currentAvatarName)
            ) {
                HubCard(padding: 20) {
                    SetupConfiguratorView(embeddedInHub: true, onDone: { router.page = .explorer })
                }
            }
        default:
            if let section = page.settingsSection {
                VStack(alignment: .leading, spacing: 0) {
                    HubHero(page: page, title: page.title, subtitle: HubPage.notchSubtitle(page))
                        .padding(.horizontal, 28)
                        .padding(.top, 24)
                    if page == .app {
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

/// « ‹ Nook »: back to the Explorer, above every page that isn't Settings.
private struct HubBackBar: View {
    @ObservedObject var router: HubRouter
    @State private var hover = false

    var body: some View {
        HStack {
            Button { router.page = .explorer } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                    Text("Nook").font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundColor(hover ? HubTheme.text : HubTheme.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .keyboardShortcut("[", modifiers: .command)
            Spacer()
        }
        .padding(.horizontal, 22)
        .padding(.top, 12)
        .padding(.bottom, 2)
    }
}

// MARK: - Sidebar

private struct HubSidebar: View {
    @ObservedObject var router: HubRouter
    @ObservedObject private var search = SettingsSearch.shared
    /// The open group of the Settings menu ("" = all closed).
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
                    pages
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
        .onChange(of: openGroup) { UserDefaults.standard.set(openGroup, forKey: "hub.sidebar.open-settings-group") }
        .onChange(of: router.page, initial: true) {
            if let group = HubSettingsGroup.all.first(where: { $0.pages.contains(router.page) }), group.id != openGroup {
                withAnimation(HubSidebarMotion.open) { openGroup = group.id }
            }
        }
    }

    /// Every page, under its section: few enough to be all in sight.
    private var pages: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(HubSidebarSection.all.enumerated()), id: \.element.id) { index, section in
                HubLabel(section.title)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .padding(.top, index == 0 ? 0 : 12)
                ForEach(section.pages) { page in
                    HubSidebarItem(page: page, selected: router.page == page) { router.page = page }
                }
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
            HubSidebarSection(id: "daily", title: tr("Au quotidien"),   pages: HubPage.dailyPages),
            HubSidebarSection(id: "mac",   title: tr("Encoche & Mac"),  pages: HubPage.macPages),
            HubSidebarSection(id: "ai",    title: tr("IA"),             pages: HubPage.aiPages),
            HubSidebarSection(id: "mark",  title: FeatureConfigManager.currentAvatarName, pages: HubPage.markPages),
        ]
    }
}

/// The groups of the Settings menu, in order: every setting of Coucou, by what it belongs to.
struct HubSettingsGroup: Identifiable {
    let id: String
    let title: String
    let pages: [HubPage]

    /// Read each time: the titles follow the language when it changes.
    static var all: [HubSettingsGroup] { [
        HubSettingsGroup(id: "general", title: String(localized: "General"),
                         pages: [.app, .setupPermissions, .general, .modules, .pills, .shortcuts, .privacy]),
        HubSettingsGroup(id: "integrations", title: String(localized: "Integrations"), pages: [.integrations]),
    ] }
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
        Image(systemName: symbol).font(.system(size: size, weight: .medium))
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
/// At the bottom of Settings: asks for a star on the GitHub repository. Opens the page, nothing else.
struct HubStarCard: View {
    static let url = URL(string: "https://github.com/originels/nook")!

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "star")
                .font(.system(size: 17, weight: .medium))
                .foregroundColor(HubTheme.text)
                .frame(width: 34, height: 34)
                .background(Circle().strokeBorder(HubTheme.line))
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Nook te plaît ?"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(HubTheme.text)
                Text(tr("Une étoile sur GitHub aide d’autres personnes à le trouver."))
                    .font(.system(size: 11.5))
                    .foregroundColor(HubTheme.secondary)
            }
            Spacer(minLength: 10)
            Button {
                NSWorkspace.shared.open(Self.url)
            } label: {
                Label(tr("Mettre une étoile"), systemImage: "star.fill")
            }
            .buttonStyle(HubButtonStyle(primary: true))
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(HubTheme.line))
    }
}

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
