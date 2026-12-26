import Foundation

// MARK: - Island Mode

enum IslandMode: String, CaseIterable {
    case hidden, compact, expanded
}

enum MarkPillar: String, CaseIterable, Identifiable {
    case hub
    case tools
    case media

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hub:    return tr("Accueil")
        case .tools:  return tr("Outils")
        case .media:  return "Audio & Clip"
        }
    }

    var icon: String {
        switch self {
        case .hub:    return "house.fill"
        case .tools:  return "wrench.and.screwdriver.fill"
        case .media:  return "speaker.wave.2.fill"
        }
    }

    var defaultView: IslandView {
        switch self {
        case .hub:    return .overview
        case .tools:  return .keepass
        case .media:  return .audioMixer
        }
    }

    var subViews: [IslandView] {
        switch self {
        case .hub:    return []
        case .tools:  return [.keepass, .clipboard, .liveCode]
        case .media:  return [.audioMixer]
        }
    }

    static func pillar(for view: IslandView) -> MarkPillar {
        switch view {
        case .clipboard, .liveCode, .notes, .keepass, .quickTranslate, .prompt, .upload, .uploading, .choose, .mail, .searching, .result, .note:
            return .tools
        case .audioMixer, .audioDevices, .audioEQ, .replayClip:
            return .media
        default:
            return .hub
        }
    }
}

// MARK: - Island View

enum IslandView: String, CaseIterable {
    case menuGrid
    case overview, empty, approval, question, error, finished
    case clipboard, liveCode, keepass, passkeyPrompt, quickTranslate, activity, notes
    /// The prices of the shares the user follows (StockWatch).
    case stocks
    /// Files waiting to be dragged somewhere else (ShelfStore), and the weather (WeatherStore).
    case shelf, weather
    case audioMixer, audioDevices, audioEQ, replayClip, systemOverview
    case integrationEvent
    case confused, upload, uploading, choose, mail, prompt
    case searching, result, note, settings, greeting
    case wardrobe, recap
    case listening    // voice wake detected — "À l'écoute…" with live transcript
    case voiceResult  // voice command executed — "✓ Musique lancée" for ~2 s
    case capture      // a screen capture just taken (⌘⇧2 / ⌃⌥X)
    case update       // a new version card
    case whatsNew     // What's new card
    case launch       // Session Launcher (⌃⌥N)
    case announce     // an AI finished, its usage started again…: the notch opens on it for a few seconds

    /// Single flat Notch navigation bar (Home, Mixer, Passwords, Clipboard — no AI, no Shelf/AirDrop)
    static let notchMainTabs: [IslandView] = [
        .overview,
        .audioMixer,
        .keepass,
        .clipboard,
        .liveCode
    ]

    /// Ordered navigation flow for 3-finger trackpad horizontal swipe (Express Notch only)
    @MainActor static var swipeOrder: [IslandView] { NotchLayout.shared.visibleTabs }

    var displayTitle: String {
        switch self {
        case .menuGrid:          return "Menu"
        case .overview, .empty:  return tr("Accueil")
        case .prompt:            return tr("Nook IA")
        case .clipboard:         return tr("Presse-papier")
        case .liveCode:          return tr("Code en direct")
        case .keepass:           return tr("Mots de passe")
        case .passkeyPrompt:     return tr("Passkey & Accès")
        case .quickTranslate:    return tr("Traduction")
        case .activity:          return tr("Activité")
        case .notes:             return tr("Bloc-notes")
        case .stocks:            return tr("Bourse")
        case .shelf:             return tr("Étagère")
        case .weather:           return tr("Météo")
        case .audioMixer:        return tr("Mixeur Apps")
        case .audioDevices:      return tr("Sorties & Micro")
        case .audioEQ:           return tr("Égaliseur")
        case .replayClip:        return "Replay Clip"
        case .systemOverview:    return tr("Moniteur")
        case .upload, .uploading, .choose: return tr("Fichiers")
        case .settings:          return tr("Réglages")
        case .approval:          return tr("Approbation")
        case .question:          return tr("Question")
        case .error:             return tr("Erreur")
        case .finished:          return tr("Terminé")
        case .integrationEvent:  return tr("Événement")
        case .mail:              return "Mail"
        case .searching:         return tr("Recherche")
        case .result:            return tr("Résultat")
        case .note:              return "Note"
        case .confused:          return FeatureConfigManager.currentAvatarName
        case .greeting:          return tr("Bonjour")
        case .wardrobe:          return tr("Garde-robe")
        case .recap:             return tr("Récap hebdo")
        case .listening:         return tr("À l'écoute")
        case .voiceResult:       return tr("Réponse vocale")
        case .announce:          return tr("Annonce")
        case .capture:           return tr("Capture rapide")
        case .update:            return tr("Mise à jour")
        case .whatsNew:          return tr("Nouveautés")
        case .launch:            return tr("Lancer Session")
        }
    }

    var shortTabTitle: String {
        switch self {
        case .menuGrid, .overview, .empty: return tr("Accueil")
        case .clipboard:      return tr("Presse-papier")
        case .notes:          return "Notes"
        case .keepass:        return tr("Mots de passe")
        case .quickTranslate: return tr("Traduire")
        case .prompt:         return "IA"
        case .upload:         return tr("Fichiers")
        case .audioMixer:     return tr("Mixeur")
        case .audioDevices:   return tr("Sorties & Micro")
        case .audioEQ:        return tr("Égaliseur 10B")
        case .replayClip:     return "Replay Clip"
        case .systemOverview: return tr("Moniteur")
        case .activity:       return tr("Activité")
        default:              return displayTitle
        }
    }

    var systemIcon: String {
        switch self {
        case .menuGrid:          return "square.grid.2x2.fill"
        case .overview, .empty:  return "house.fill"
        case .prompt:            return "sparkles"
        case .clipboard:         return "doc.on.clipboard"
        case .liveCode:          return "chevron.left.forwardslash.chevron.right"
        case .keepass:           return "lock.fill"
        case .passkeyPrompt:     return "person.badge.key.fill"
        case .quickTranslate:    return "character.book.closed.fill"
        case .activity:          return "bell.fill"
        case .notes:             return "note.text"
        case .stocks:            return "chart.line.uptrend.xyaxis"
        case .shelf:             return "tray.full"
        case .weather:           return "cloud.sun.fill"
        case .audioMixer:        return "slider.horizontal.3"
        case .audioDevices:      return "speaker.wave.2.fill"
        case .audioEQ:           return "dial.medium.fill"
        case .replayClip:        return "film.fill"
        case .systemOverview:    return "cpu"
        case .upload, .uploading, .choose: return "plus"
        case .settings:          return "gearshape.fill"
        case .wardrobe:          return "tshirt.fill"
        case .recap:             return "chart.bar.fill"
        case .listening, .voiceResult: return "waveform.and.mic"
        case .capture:           return "camera.viewfinder"
        case .launch:            return "terminal.fill"
        default:                 return "sparkles"
        }
    }
}

// MARK: - Bot State

enum BotState: String, CaseIterable, Codable {
    case idle, working, thinking, searching
    case approval, question, error, finished
    case ratelimit, sleeping, dizzy
}

// MARK: - Bot Emote

enum BotEmote: String, CaseIterable {
    case love, surprised, proud, wink, yawn, happy, annoyed
    case listening   // attentive: head tilt + wide-open eyes
}

// MARK: - Voice sub-state

enum BotVoiceSubState: Equatable {
    case none       // voice not active
    case listening  // mic open, waiting for words
    case thinking   // command received, waiting for AI / TTS queue to drain
    case speaking   // TTS audio playing
}

// MARK: - Approval info (pending PermissionRequest from Claude Code / Antigravity)

struct ApprovalInfo: Sendable {
    var sessionId: String
    var tool: String
    var command: String
    var inputKey: String = ""
    var pillId: String = "integration_claude"
    var id: UUID = UUID()
    var queueCount: Int = 1
    var projectName: String = ""
    /// What an edit tool would change; empty for the other tools.
    var changes: [FileDiff] = []

    var isPretend: Bool { sessionId == "demo_session" || sessionId == "onboarding_session" }
}

// MARK: - Pill badge (shown on pill edge when non-focused task has an alert)

enum PillBadge { case approval, finished, error }

// MARK: - Agent Task

struct AgentTask: Identifiable, Equatable {
    var id: String
    var name: String
    var color: String          // hex
    var state: BotState
    var stepIndex: Int = 0
    var steps: [String]
    var source: AgentSource
    var isIntegration: Bool = false  // true for persistent integration pills
    var emote: BotEmote? = nil
    var miniEye: EyeShape? = nil
    var pillBadge: PillBadge? = nil  // alert badge shown on pill when not focused
    var sessionCwd: String?  = nil  // last known working directory (Claude Code sessions)
    var sessionBundleId: String? = nil  // app the session runs in (hook bundle_id), for "Open terminal"
    var sessionId: String?   = nil  // the session that owns the pill
    var finalLine: String?   = nil  // last assistant message shown as static text after Stop
    var hostApp: String?     = nil  // bundle id of the terminal running a Claude Code session
    var sessionLines: [SessionLine] = []

    var pill: String { PillCatalog.basePillId(id) }
}

struct SessionLine: Identifiable, Equatable {
    var id: String
    var title: String
    var state: BotState
    var lastStep: String
    var isShown: Bool
}

enum AgentSource: Equatable {
    case claudeCode
    case antigravity
    case agent   // third-party agent via nook_agent field
    case n8n
}

// MARK: - Chat provider

enum ChatProvider: String, CaseIterable, Codable {
    case anthropic = "anthropic"
    case google    = "google"
    case openai    = "openai"
    case ollama    = "ollama"
    case lmstudio  = "lmstudio"
    case deepseek  = "deepseek"
    case qwen      = "qwen"
    case moonshot  = "moonshot"
    case cursor    = "cursor"
    case copilot   = "copilot"

    var displayName: String {
        switch self {
        case .anthropic: return "Anthropic"
        case .google:    return "Google"
        case .openai:    return "OpenAI"
        case .ollama:    return tr("Nook IA (Local)")
        case .lmstudio:  return tr("Moteur Local")
        case .deepseek:  return "DeepSeek"
        case .qwen:      return "Qwen"
        case .moonshot:  return "Moonshot"
        case .cursor:    return "Cursor"
        case .copilot:   return "GitHub Copilot"
        }
    }

    var accentHex: String {
        switch self {
        case .anthropic: return "#E07950"
        case .google:    return "#4285F4"
        case .openai:    return "#10A37F"
        case .ollama:    return "#FACC15"
        case .lmstudio:  return "#A3E635"
        case .deepseek:  return "#5B8FF9"
        case .qwen:      return "#FF6A00"
        case .moonshot:  return "#7C5CFC"
        case .cursor:    return "#A1A1AA"
        case .copilot:   return "#8B5CF6"
        }
    }

    var defaultModel: String {
        switch self {
        case .anthropic: return "claude-sonnet-4-6"
        case .google:    return "gemini-2.0-flash"
        case .openai:    return "gpt-4o"
        case .ollama:    return "llama3.2"
        case .lmstudio:  return "local-model"
        case .deepseek:  return "deepseek-chat"
        case .qwen:      return "qwen-max"
        case .moonshot:  return "moonshot-v1-32k"
        case .cursor:    return ""
        case .copilot:   return ""
        }
    }

    var keychainKey: String {
        switch self {
        case .anthropic: return "anthropic-api-key"
        case .google:    return "google-api-key"
        case .openai:    return "openai-api-key"
        case .ollama:    return ""
        case .lmstudio:  return ""
        case .deepseek:  return "deepseek-api-key"
        case .qwen:      return "qwen-api-key"
        case .moonshot:  return "moonshot-api-key"
        case .cursor:    return ""
        case .copilot:   return ""
        }
    }

    var isLocal: Bool {
        self == .ollama || self == .lmstudio
    }

    var pillID: String {
        switch self {
        case .anthropic: return "ai_anthropic"
        case .google:    return "ai_google"
        case .openai:    return "ai_openai"
        case .ollama:    return "ai_ollama"
        case .lmstudio:  return "ai_lmstudio"
        case .deepseek:  return "ai_deepseek"
        case .qwen:      return "ai_qwen"
        case .moonshot:  return "ai_moonshot"
        case .cursor:    return "ai_cursor"
        case .copilot:   return "ai_copilot"
        }
    }

    init?(pillID: String) {
        switch pillID {
        case "ai_anthropic": self = .anthropic
        case "ai_google":    self = .google
        case "ai_openai":    self = .openai
        case "ai_ollama":    self = .ollama
        case "ai_lmstudio":  self = .lmstudio
        case "ai_deepseek":  self = .deepseek
        case "ai_qwen":      self = .qwen
        case "ai_moonshot":  self = .moonshot
        case "ai_cursor":    self = .cursor
        case "ai_copilot":   self = .copilot
        default:             return nil
        }
    }
}

// MARK: - View dimensions (from VIEWS in prototype)

struct ViewLayout {
    let height: CGFloat
    let botX: CGFloat
    let botY: CGFloat?         // nil = auto-centered
    let botDiameter: CGFloat
    let agentMode: AgentLayoutMode
    let isFlexibleHeight: Bool
    let showBot: Bool

    init(
        height: CGFloat,
        botX: CGFloat,
        botY: CGFloat?,
        botDiameter: CGFloat,
        agentMode: AgentLayoutMode,
        isFlexibleHeight: Bool = false,
        showBot: Bool = true
    ) {
        self.height = height
        self.botX = botX
        self.botY = botY
        self.botDiameter = botDiameter
        self.agentMode = agentMode
        self.isFlexibleHeight = isFlexibleHeight
        self.showBot = showBot
    }
}

enum AgentLayoutMode {
    case none, grid, pills, column
}

// MARK: - Constants (from NW, NH, EW in prototype)

enum IslandConst {
    static let notchWidth: CGFloat  = 185
    static let notchHeight: CGFloat = 32
    static let expandedWidth: CGFloat = 640
    static let splitWidth: CGFloat = 780
    static let splitHeight: CGFloat = 310
    static let earRadius: CGFloat   = 6
    static let roundedCorner: CGFloat = 14    // closed notch bottom radius
    static let expandedCorner: CGFloat = 24   // opened notch bottom radius
    static let islandOpenCorner: CGFloat = 34 // opened Dynamic Island (no notch), all four corners
    static let openedTopCorner: CGFloat = 19  // opened notch top concave flare
    static let closedTopCorner: CGFloat = 6   // closed notch top concave flare

    static let viewLayouts: [IslandView: ViewLayout] = [
        // Every page of the notch has the same height: it does not move from one to the other.
        .menuGrid:       ViewLayout(height: 232, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .overview:       ViewLayout(height: 232, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .empty:          ViewLayout(height: 190, botX: 70, botY: 112, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .approval:       ViewLayout(height: 232, botX: 62, botY: nil, botDiameter: 0, agentMode: .column, isFlexibleHeight: true, showBot: false),
        .question:       ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 62, botY: nil, botDiameter: 0, agentMode: .column, showBot: false),
        .error:          ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 62, botY: nil, botDiameter: 0, agentMode: .column, showBot: false),
        .finished:       ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 62, botY: nil, botDiameter: 0, agentMode: .column, showBot: false),
        .confused:       ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 76, botY: nil, botDiameter: 0, agentMode: .column, showBot: false),
        .upload:         ViewLayout(height: 190, botX: 140, botY: 102, botDiameter: 0, agentMode: .column, isFlexibleHeight: true, showBot: false),
        .uploading:      ViewLayout(height: 190, botX: 46, botY: 114, botDiameter: 0, agentMode: .none, showBot: false),
        .choose:         ViewLayout(height: 190, botX: 60, botY: 100, botDiameter: 0, agentMode: .column, showBot: false),
        .mail:           ViewLayout(height: MarkTheme.NotchTemplate.standardHeight, botX: 56, botY: nil, botDiameter: 0, agentMode: .column, isFlexibleHeight: true, showBot: false),
        .prompt:         ViewLayout(height: MarkTheme.NotchTemplate.standardHeight, botX: 52, botY: 150, botDiameter: 0, agentMode: .column, isFlexibleHeight: true, showBot: false),
        .searching:      ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 52, botY: nil, botDiameter: 0, agentMode: .column, showBot: false),
        .result:         ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 52, botY: nil, botDiameter: 0, agentMode: .column, showBot: false),
        .note:           ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 60, botY: nil, botDiameter: 0, agentMode: .column, showBot: false),
        .settings:       ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, showBot: false),
        .clipboard:      ViewLayout(height: 232, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .liveCode:       ViewLayout(height: 232, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .keepass:        ViewLayout(height: 232, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .passkeyPrompt:  ViewLayout(height: 190, botX: 62, botY: nil, botDiameter: 0, agentMode: .column, isFlexibleHeight: true, showBot: false),
        .quickTranslate: ViewLayout(height: MarkTheme.NotchTemplate.standardHeight, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .activity:       ViewLayout(height: MarkTheme.NotchTemplate.atelierHeight, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .shelf:          ViewLayout(height: 200, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .weather:        ViewLayout(height: 232, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .stocks:         ViewLayout(height: 232, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .notes:          ViewLayout(height: MarkTheme.NotchTemplate.atelierHeight, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .audioMixer:     ViewLayout(height: 232, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .audioDevices:   ViewLayout(height: 232, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .audioEQ:        ViewLayout(height: 232, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .replayClip:     ViewLayout(height: 232, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .systemOverview: ViewLayout(height: MarkTheme.NotchTemplate.atelierHeight, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
        .integrationEvent: ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 54, botY: nil, botDiameter: 0, agentMode: .none, showBot: false),
        // Greeting: "Hello" drawn by HelloCanvasView; no bot
        .greeting:       ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 320, botY: 90, botDiameter: 0, agentMode: .none, showBot: false),
        .wardrobe:       ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 68, botY: nil, botDiameter: 0, agentMode: .none, showBot: false),
        .recap:          ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 62, botY: nil, botDiameter: 0, agentMode: .column, showBot: false),
        .listening:      ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 68, botY: nil, botDiameter: 0, agentMode: .none, showBot: false),
        .announce:       ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 58, botY: nil, botDiameter: 0, agentMode: .none, showBot: false),
        .voiceResult:    ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 68, botY: nil, botDiameter: 0, agentMode: .none, showBot: false),
        .capture:        ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 58, botY: nil, botDiameter: 0, agentMode: .none, showBot: false),
        .launch:         ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 58, botY: nil, botDiameter: 0, agentMode: .none, showBot: false),
        .update:         ViewLayout(height: MarkTheme.NotchTemplate.compactHeight, botX: 62, botY: nil, botDiameter: 0, agentMode: .none, showBot: false),
        .whatsNew:       ViewLayout(height: MarkTheme.NotchTemplate.standardHeight, botX: 62, botY: nil, botDiameter: 0, agentMode: .none, isFlexibleHeight: true, showBot: false),
    ]

    // Project colors — keyed by lowercase display name or slug
    static let projectColors: [String: String] = [
        "nook":              "#38BDF8",
    ]

    static let fallbackColors = ["#22C55E", "#EAB308", "#60A5FA", "#E879F9"]


    /// Returns the fixed project color for a display name, or a stable fallback.
    static func colorForProject(_ name: String) -> String {
        let key = name.lowercased().trimmingCharacters(in: .whitespaces)
        if let c = projectColors[key] { return c }
        // partial match (e.g. "korus-api" → "korus")
        for (k, c) in projectColors where key.hasPrefix(k) || key.contains(k) { return c }
        return fallbackColors[abs(name.hashValue) % fallbackColors.count]
    }

    // State card wash colors (radial gradient from bottom)
    static let washColors: [IslandView: String] = [
        .approval:  "rgba(245,165,36,0.42)",
        .question:  "rgba(34,211,238,0.38)",
        .error:     "rgba(244,80,94,0.55)",
        .finished:  "rgba(52,211,153,0.5)",
        .confused:  "rgba(244,114,182,0.55)",
        .searching: "rgba(99,102,241,0.5)",
        .result:    "rgba(52,211,153,0.22)",
        .prompt:    "rgba(99,102,241,0.22)",
    ]
}
