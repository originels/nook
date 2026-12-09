import Foundation

// MARK: - Providers & Display Modes

enum AIProviderID: String, CaseIterable, Identifiable, Codable, Sendable {
    case antigravity
    case claude
    case codex
    case cursor
    case copilot
    case geminiCLI
    case ollama

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .claude:      return "Claude"
        case .codex:       return "Codex"
        case .cursor:      return "Cursor"
        case .copilot:     return "GitHub Copilot"
        case .geminiCLI:   return "Gemini CLI"
        case .ollama:      return "IA Locale"
        }
    }

    var shortName: String {
        switch self {
        case .antigravity: return "Agy"
        case .claude:      return "Claude"
        case .codex:       return "Codex"
        case .cursor:      return "Cursor"
        case .copilot:     return "Copilot"
        case .geminiCLI:   return "Gemini"
        case .ollama:      return "Local"
        }
    }

    var brandColorHex: String {
        switch self {
        case .antigravity: return "#E879F9"
        case .claude:      return "#F97316"
        case .codex:       return "#22C55E"
        case .cursor:      return "#38BDF8"
        case .copilot:     return "#818CF8"
        case .geminiCLI:   return "#60A5FA"
        case .ollama:      return "#FACC15"
        }
    }

    var systemSymbol: String {
        switch self {
        case .antigravity: return "sparkles"
        case .claude:      return "asterisk"
        case .codex:       return "terminal.fill"
        case .cursor:      return "cursorarrow.rays"
        case .copilot:     return "chevron.left.forwardslash.chevron.right"
        case .geminiCLI:   return "diamond.fill"
        case .ollama:      return "desktopcomputer"
        }
    }

    var appBundleIDs: [String] {
        switch self {
        case .antigravity: return ["com.google.antigravity"]
        case .claude:      return ["com.anthropic.claudefordesktop"]
        case .codex:       return ["com.openai.codex", "com.openai.chat"]
        case .cursor:      return ["com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf"]
        case .copilot:     return ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"]
        case .geminiCLI:   return []
        case .ollama:      return ["com.electron.ollama", "ai.elementlabs.lmstudio"]
        }
    }

    var applicationPaths: [String] {
        switch self {
        case .antigravity: return ["/Applications/Antigravity.app"]
        case .claude:      return ["/Applications/Claude.app"]
        case .codex:       return ["/Applications/Codex.app", "/Applications/ChatGPT.app"]
        case .cursor:      return ["/Applications/Cursor.app", "/Applications/Windsurf.app"]
        case .copilot:     return ["/Applications/Visual Studio Code.app", "/Applications/Visual Studio Code - Insiders.app"]
        case .geminiCLI:   return []
        case .ollama:      return ["/Applications/Ollama.app", "/Applications/LM Studio.app"]
        }
    }
}

enum AISessionState: String, Codable, Sendable {
    case idle
    case working
    case waiting
    case completedRecently

    var label: String {
        switch self {
        case .idle:              return "Inactif"
        case .working:           return "En cours"
        case .waiting:           return "En attente"
        case .completedRecently: return "Terminé"
        }
    }

    var colorHex: String {
        switch self {
        case .idle:              return "#6B7079"
        case .working:           return "#38BDF8"
        case .waiting:           return "#F59E0B"
        case .completedRecently: return "#22C55E"
        }
    }

    var isLive: Bool {
        self == .working || self == .waiting
    }
}

enum CompactNotchUsageMode: String, CaseIterable, Identifiable, Codable {
    case smartByActiveApp = "smart"
    case alwaysPrimary    = "always"
    case never            = "never"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .smartByActiveApp: return "Selon l’app IA active (Claude, Codex, Agy…)"
        case .alwaysPrimary:    return "Toujours afficher le compteur IA"
        case .never:            return "Toujours afficher « \(FeatureConfigManager.currentAvatarName) »"
        }
    }
}

enum AIUsageSource: String, Codable, Equatable, Sendable {
    case liveHook       = "live_hook"
    case liveCLI        = "live_cli"
    case desktopHistory = "desktop_history"
    case localLogs      = "local"
    case localRuntime   = "local_runtime"

    // Legacy compatibility aliases for Antigravity call sites
    static var localTranscripts: AIUsageSource { .localLogs }
    static var agyCLI: AIUsageSource { .liveCLI }

    var isOfficialLive: Bool {
        self == .liveHook || self == .liveCLI
    }

    var label: String {
        switch self {
        case .liveHook:       return "Hook live"
        case .liveCLI:        return "CLI live"
        case .desktopHistory: return "App / sessions"
        case .localLogs:      return "Estimation locale"
        case .localRuntime:   return "Runtime local"
        }
    }
}

typealias AntigravityUsageSource = AIUsageSource

struct AntigravityAccountInterval: Codable, Equatable, Sendable {
    var start: Date
    var end: Date?

    func contains(_ date: Date) -> Bool {
        date >= start && (end == nil || date < end!)
    }
}

struct AntigravityAccountSlot: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var intervals: [AntigravityAccountInterval]
    var quotaProfile: AntigravityQuotaProfile
    var fiveHourBiasPct: Int
    var sevenDayBiasPct: Int

    var latestIntervalStart: Date? {
        intervals.map(\.start).max()
    }
}

/// Conservative headroom profile calibrated on rolling 5h & 7d local transcript turns + weighted tokens.
enum AntigravityQuotaProfile: String, CaseIterable, Identifiable, Codable, Sendable {
    case strict   = "strict"
    case balanced = "balanced"
    case generous = "generous"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .strict:   return "Strict (-20 % marge)"
        case .balanced: return "Calibré réel (défaut)"
        case .generous: return "Élevé (+25 % marge)"
        }
    }

    var limit5hTurns: Int {
        switch self {
        case .strict:   return 345
        case .balanced: return 430
        case .generous: return 540
        }
    }

    var limit5hWeightedTokens: Int {
        switch self {
        case .strict:   return 490_000
        case .balanced: return 615_000
        case .generous: return 770_000
        }
    }

    var limit7dTurns: Int {
        switch self {
        case .strict:   return 9_280
        case .balanced: return 11_600
        case .generous: return 14_500
        }
    }

    var limit7dWeightedTokens: Int {
        switch self {
        case .strict:   return 11_900_000
        case .balanced: return 14_900_000
        case .generous: return 18_600_000
        }
    }
}

// MARK: - Usage & Cost Snapshots

struct AIModelUsageStat: Identifiable, Equatable, Sendable {
    var id: String { "\(provider.rawValue)-\(model)" }
    let provider: AIProviderID
    let model: String
    let requests: Int
    let inputTokens: Int
    let outputTokens: Int
    let cacheTokens: Int
    let estimatedCostUSD: Double

    var totalTokens: Int { inputTokens + outputTokens + cacheTokens }
}

struct AIProviderSnapshot: Identifiable, Equatable, Sendable {
    let id: AIProviderID
    let installed: Bool
    let hasActivity: Bool
    let sessionState: AISessionState
    let activeSessionTitle: String?
    let source: AIUsageSource
    let accountLabel: String
    let planName: String?
    let didAutoDetectRecovery: Bool
    let quotaErrorDetected: Bool
    /// Conservative dominant fill (`max(fiveHourFraction, sevenDayFraction)`).
    let primaryFraction: Double
    let fiveHourFraction: Double
    let sevenDayFraction: Double
    let dominantWindowLabel: String
    var percentageLabel: String { "\(Int((min(1.0, max(0.0, primaryFraction)) * 100).rounded()))%" }
    var fiveHourPercentageLabel: String { "\(Int((min(1.0, max(0.0, fiveHourFraction)) * 100).rounded()))%" }
    var sevenDayPercentageLabel: String { "\(Int((min(1.0, max(0.0, sevenDayFraction)) * 100).rounded()))%" }
    let resetDate: Date?
    let reset5hDate: Date?
    let reset7dDate: Date?
    let resetLabel: String?
    let paceLabel: String?
    let detailSubtitle: String
    let promptsToday: Int
    let prompts5h: Int
    let turns5h: Int
    let turns7d: Int
    let weightedTokens5h: Int
    let weightedTokens7d: Int
    let tokens24h: Int
    let tokens7d: Int
    let tokens30d: Int
    let cost24hUSD: Double
    let cost7dUSD: Double
    let cost30dUSD: Double
    let localLoadedModels: [String]
    let updatedAt: Date

    var isMetered: Bool {
        hasActivity || primaryFraction > 0 || !localLoadedModels.isEmpty
    }

    static func placeholder(_ provider: AIProviderID = .antigravity) -> AIProviderSnapshot {
        AIProviderSnapshot(
            id: provider,
            installed: false,
            hasActivity: false,
            sessionState: .idle,
            activeSessionTitle: nil,
            source: .localLogs,
            accountLabel: "Compte principal",
            planName: nil,
            didAutoDetectRecovery: false,
            quotaErrorDetected: false,
            primaryFraction: 0,
            fiveHourFraction: 0,
            sevenDayFraction: 0,
            dominantWindowLabel: "5 h",
            resetDate: nil,
            reset5hDate: nil,
            reset7dDate: nil,
            resetLabel: nil,
            paceLabel: nil,
            detailSubtitle: "Aucune activité récente",
            promptsToday: 0,
            prompts5h: 0,
            turns5h: 0,
            turns7d: 0,
            weightedTokens5h: 0,
            weightedTokens7d: 0,
            tokens24h: 0,
            tokens7d: 0,
            tokens30d: 0,
            cost24hUSD: 0,
            cost7dUSD: 0,
            cost30dUSD: 0,
            localLoadedModels: [],
            updatedAt: .distantPast
        )
    }
}

// MARK: - Pricing & Formatting Helpers

enum AICostPricing {
    /// Approximate equivalent API USD per 1M tokens (`input`, `output`, `cacheRead`, `cacheWrite`).
    static func estimateCostUSD(
        model: String,
        input: Int,
        output: Int,
        cacheRead: Int,
        cacheWrite: Int
    ) -> Double {
        let lower = model.lowercased()
        let rates: (input: Double, output: Double, cacheRead: Double, cacheWrite: Double)

        if lower.contains("opus") {
            rates = (15.0, 75.0, 1.50, 18.75)
        } else if lower.contains("haiku") {
            rates = (0.80, 4.00, 0.08, 1.00)
        } else if lower.contains("claude") || lower.contains("sonnet") {
            rates = (3.00, 15.0, 0.30, 3.75)
        } else if lower.contains("flash") || lower.contains("mini") || lower.contains("nano") {
            rates = (0.30, 1.20, 0.03, 0.0)
        } else if lower.contains("gpt") || lower.contains("codex") || lower.contains("o3") || lower.contains("o4") {
            rates = (2.50, 10.0, 0.25, 0.0)
        } else if lower.contains("gemini") || lower.contains("hydrogen") || lower.contains("pro") {
            rates = (1.25, 10.0, 0.125, 0.0)
        } else if lower.contains("ollama") || lower.contains("llama") || lower.contains("qwen") || lower.contains("mistral") {
            rates = (0.0, 0.0, 0.0, 0.0)
        } else {
            rates = (2.00, 8.00, 0.20, 0.0)
        }

        let m = 1_000_000.0
        return (Double(input) / m) * rates.input
            + (Double(output) / m) * rates.output
            + (Double(cacheRead) / m) * rates.cacheRead
            + (Double(cacheWrite) / m) * rates.cacheWrite
    }

    static func severityHex(for fraction: Double, active: Bool = true) -> String {
        guard active else { return "#6B7079" }
        let pct = fraction * 100
        if pct < 50 { return "#22C55E" }
        if pct < 80 { return "#F59E0B" }
        return "#EF4444"
    }

    static func formatTokens(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        }
        if count >= 1_000 {
            return String(format: "%.1fk", Double(count) / 1_000.0)
        }
        return "\(count)"
    }

    static func formatUSD(_ amount: Double) -> String {
        if amount < 0.01 && amount > 0 {
            return "<$0.01"
        }
        return String(format: "$%.2f", amount)
    }

    static func formatCountdown(until date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        let secs = date.timeIntervalSince(now)
        if secs <= 0 { return "Reset imminent" }
        let totalMins = Int(secs / 60)
        let hours = totalMins / 60
        let mins = totalMins % 60
        if hours >= 24 {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "fr_FR")
            fmt.dateFormat = "EEE H:mm"
            return fmt.string(from: date)
        }
        if hours > 0 { return "\(hours)h\(String(format: "%02d", mins))" }
        return "\(max(1, mins)) min"
    }

    /// Computes pace / burn rate compared against elapsed time in the active rolling window.
    static func formatPace(
        fraction: Double,
        resetsAt: Date?,
        windowDuration: TimeInterval,
        now: Date = Date()
    ) -> String? {
        if fraction >= 0.995 { return "Saturé" }
        guard let resetsAt, resetsAt > now, windowDuration > 0 else { return nil }
        let remaining = resetsAt.timeIntervalSince(now)
        let elapsed = max(0, windowDuration - remaining)
        let elapsedFraction = elapsed / windowDuration
        guard elapsedFraction >= 0.08, fraction > 0.02 else { return nil }
        let ratio = fraction / elapsedFraction
        if ratio >= 1.35 {
            return String(format: "Rapide ×%.1f", min(9.9, ratio))
        }
        if ratio <= 0.72 {
            return "Économe"
        }
        return "Stable"
    }
}
