import AppKit
import Combine
import Foundation
import SQLite3
import SwiftUI

// MARK: - Unified Background Multi-AI Scanner

private struct ParsedUsageEvent: Sendable {
    let timestamp: Date
    let model: String
    let inputTokens: Int
    let outputTokens: Int
    let cacheReadTokens: Int
    let cacheWriteTokens: Int
    let isPrompt: Bool
    let isModelTurn: Bool
    let isQuotaError: Bool
}

private struct TranscriptCacheEntry: Sendable {
    let mtime: TimeInterval
    let size: UInt64
    let events: [ParsedUsageEvent]
}

private struct AgyCLIUsageResult: Sendable {
    let accountName: String?
    let fiveHourFraction: Double?
    let sevenDayFraction: Double?
    let reset5hDate: Date?
    let reset7dDate: Date?
}

/// What has been read of one Claude transcript. These files only grow, so each scan
/// continues from `consumed` instead of reading the whole conversation again.
private struct ClaudeTranscriptState: Sendable {
    var mtime: TimeInterval = 0
    var size: UInt64 = 0
    var consumed: UInt64 = 0
    var byMessageId: [String: ParsedUsageEvent] = [:]
    var anonymousEvents: [ParsedUsageEvent] = []
    var orderedIds: [String] = []

    var events: [ParsedUsageEvent] {
        anonymousEvents + orderedIds.compactMap { byMessageId[$0] }
    }
}

private struct CodexFileScanSummary: Sendable {
    let mtime: TimeInterval
    let size: UInt64
    let latestEventDate: Date?
    let model: String
    let inputTokens: Int
    let cachedTokens: Int
    let outputTokens: Int
    let primaryUsedPct: Double?
    let primaryResetsAt: Date?
    let secondaryUsedPct: Double?
    let secondaryResetsAt: Date?
    let planType: String?
}

private struct MultiProviderScanOutput: Sendable {
    // Official quota figures
    let claudeQuota: QuotaReading?
    let codexQuota: QuotaReading?
    let antigravityQuota: QuotaReading?
    let cursorQuota: QuotaReading?

    // Antigravity
    let antigravityEvents: [ParsedUsageEvent]
    let antigravityState: AISessionState
    let antigravityLatestTitle: String?
    let antigravityLatestModified: Date?
    let antigravityInstalled: Bool
    let agyCLIUsage: AgyCLIUsageResult?

    // Claude Code + Claude Desktop
    let claudeEvents: [ParsedUsageEvent]
    let claudeLatestModified: Date?
    let claudeInstalled: Bool
    let claudeDesktop5hPct: Double?
    let claudeDesktop7dPct: Double?
    let claudeDesktopAt: Date?

    // Codex
    let codexEvents: [ParsedUsageEvent]
    let codexLatestModified: Date?
    let codexLatestRatePrimaryPct: Double?
    let codexLatestRatePrimaryReset: Date?
    let codexLatestRateSecondaryPct: Double?
    let codexLatestRateSecondaryReset: Date?
    let codexPlanType: String?
    let codexInstalled: Bool
    let codexSignedIn: Bool

    // Gemini CLI
    let geminiEvents: [ParsedUsageEvent]
    let geminiLatestModified: Date?
    let geminiInstalled: Bool

    // Cursor
    let cursorInstalled: Bool
    let cursorPlan: String?
    let cursor5hCount: Int
    let cursorTodayCount: Int
    let cursor7dCount: Int
    let cursorLatestModified: Date?

    // GitHub Copilot
    let copilotInstalled: Bool
    let copilotAccount: String?
    let copilot5hCount: Int
    let copilotTodayCount: Int
    let copilotLatestModified: Date?

    // Ollama / LM Studio
    let ollamaInstalled: Bool
    let ollamaLoadedModels: [String]
    let ollamaAllModelsCount: Int
    let ollamaLoadPct: Double?
}

private actor AIUsageScannerActor {
    private var jsonlCache: [String: TranscriptCacheEntry] = [:]
    private var claudeCache: [String: ClaudeTranscriptState] = [:]
    private var codexCache: [String: CodexFileScanSummary] = [:]
    private let quotas = QuotaSources()
    private var lastAgyCLICheckAt: Date = .distantPast
    private var cachedAgyCLIUsage: AgyCLIUsageResult?

    private static let isoWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// "2026-12-14T02:45:23.123Z", what nearly every log writes. The system's formatter is about
    /// a hundred times slower, and the logs hold tens of thousands of dates. Nil for other forms.
    static func utcDate(_ raw: String) -> Date? {
        let c = Array(raw.utf8)
        guard c.count >= 20, c.count <= 30, c.last == UInt8(ascii: "Z"), c[4] == 45, c[7] == 45,
              c[10] == UInt8(ascii: "T"), c[13] == 58, c[16] == 58 else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            var value = 0
            for i in range {
                guard c[i] >= 48, c[i] <= 57 else { return nil }
                value = value * 10 + Int(c[i] - 48)
            }
            return value
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10),
              let hour = number(11..<13), let minute = number(14..<16), let second = number(17..<19),
              (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 60 else { return nil }
        var fraction = 0.0
        if c.count > 20 {
            guard c[19] == UInt8(ascii: "."), c.count > 21, let digits = number(20..<(c.count - 1)) else { return nil }
            fraction = Double(digits) / pow(10, Double(c.count - 21))
        }
        // Days since 1970 in the Gregorian calendar, counting years from March.
        let y = month > 2 ? year : year - 1, m = (month + 9) % 12
        let days = 365 * y + y / 4 - y / 100 + y / 400 + (m * 306 + 5) / 10 + day - 1 - 719_468
        return Date(timeIntervalSince1970: Double(days * 86_400 + hour * 3600 + minute * 60 + second) + fraction)
    }

    private static func parseISO(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        if let date = utcDate(raw) { return date }
        return isoWithFractional.date(from: raw) ?? isoPlain.date(from: raw)
    }

    func scanAll(lmStudioURL: String) async -> MultiProviderScanOutput {
        let now = Date()
        let cutoff30d = now.addingTimeInterval(-31 * 86_400)
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        // 1. Antigravity (`~/.gemini/antigravity*/brain/*/.system_generated/logs/transcript.jsonl` + `agy` CLI)
        let agy = scanAntigravity(home: home, cutoff30d: cutoff30d, now: now, fm: fm)

        // 2. Claude Code + Claude Desktop (`~/.claude`, `CLAUDE_CONFIG_DIR`, `~/Library/Application Support/Claude`)
        let claude = scanClaude(home: home, cutoff: cutoff30d, fm: fm)
        let claudeDesktop = Self.readClaudeDesktopHistory(home: home, now: now, fm: fm)

        // 3. Codex (`~/.codex/sessions/**/*.jsonl` & `archived_sessions/**/*.jsonl` + WAL mtime)
        let codex = scanCodex(home: home, cutoff: cutoff30d, fm: fm)
        let codexSignedIn = fm.fileExists(atPath: home.appendingPathComponent(".codex/auth.json").path)

        // 4. Gemini CLI (`~/.gemini/tmp/*/chats/*.json`)
        let gemini = scanGeminiCLI(home: home, cutoff: cutoff30d, fm: fm)

        // 5. Cursor (`state.vscdb`)
        let cursor = Self.scanCursor(home: home, now: now, fm: fm)

        // 6. GitHub Copilot (`~/.copilot/logs` & VS Code extensions & `gh` account)
        let copilotUser = Self.readGHUser(from: home.appendingPathComponent(".config/gh/hosts.yml"))
        let copilotLogs = Self.scanCopilotLogs(home: home, now: now, fm: fm)
        let copilotInstalled = fm.fileExists(atPath: home.appendingPathComponent(".copilot").path)
            || Self.hasCopilotVSCodeExtension(home: home, fm: fm)
            || copilotLogs.latestModified != nil

        // 7. Local AI (Ollama / LM Studio)
        let ollama = await probeLocalRuntimes(home: home, lmStudioURL: lmStudioURL, fm: fm)

        let combinedClaudeMod = [claude.latestModified, claudeDesktop.latestSessionAt, claudeDesktop.capturedAt]
            .compactMap { $0 }
            .max()

        async let claudeQuota = quotas.claude(home: home, cli: Self.findClaudeCLI(home: home, fm: fm))
        async let codexQuota = quotas.codex(home: home)
        async let antigravityQuota = quotas.antigravity()
        async let cursorQuota = quotas.cursor(home: home)

        return await MultiProviderScanOutput(
            claudeQuota: claudeQuota,
            codexQuota: codexQuota,
            antigravityQuota: antigravityQuota,
            cursorQuota: cursorQuota,
            antigravityEvents: agy.events,
            antigravityState: agy.sessionState,
            antigravityLatestTitle: agy.latestTitle,
            antigravityLatestModified: agy.latestModified,
            antigravityInstalled: agy.installed,
            agyCLIUsage: agy.cliUsage,
            claudeEvents: claude.events,
            claudeLatestModified: combinedClaudeMod,
            claudeInstalled: claude.installed || claudeDesktop.capturedAt != nil || claudeDesktop.latestSessionAt != nil,
            claudeDesktop5hPct: claudeDesktop.fiveHourPct,
            claudeDesktop7dPct: claudeDesktop.sevenDayPct,
            claudeDesktopAt: claudeDesktop.capturedAt,
            codexEvents: codex.events,
            codexLatestModified: codex.latestModified,
            codexLatestRatePrimaryPct: codex.primaryPct,
            codexLatestRatePrimaryReset: codex.primaryReset,
            codexLatestRateSecondaryPct: codex.secondaryPct,
            codexLatestRateSecondaryReset: codex.secondaryReset,
            codexPlanType: codex.planType,
            codexInstalled: codex.installed,
            codexSignedIn: codexSignedIn,
            geminiEvents: gemini.events,
            geminiLatestModified: gemini.latestModified,
            geminiInstalled: gemini.installed,
            cursorInstalled: cursor.installed,
            cursorPlan: cursor.plan,
            cursor5hCount: cursor.count5h,
            cursorTodayCount: cursor.todayCount,
            cursor7dCount: cursor.count7d,
            cursorLatestModified: cursor.latestModified,
            copilotInstalled: copilotInstalled,
            copilotAccount: copilotUser,
            copilot5hCount: copilotLogs.count5h,
            copilotTodayCount: copilotLogs.todayCount,
            copilotLatestModified: copilotLogs.latestModified,
            ollamaInstalled: ollama.installed,
            ollamaLoadedModels: ollama.loadedModels,
            ollamaAllModelsCount: ollama.modelCount,
            ollamaLoadPct: ollama.loadPct
        )
    }

    // MARK: - 1. Antigravity Scanner

    private func scanAntigravity(
        home: URL,
        cutoff30d: Date,
        now: Date,
        fm: FileManager
    ) -> (events: [ParsedUsageEvent], sessionState: AISessionState, latestTitle: String?, latestModified: Date?, installed: Bool, cliUsage: AgyCLIUsageResult?) {
        let geminiRoot = home.appendingPathComponent(".gemini")
        let flavours = ["antigravity", "antigravity-ide", "antigravity-cli", "antigravity-acp"]
        var brainDirs: [URL] = []
        for f in flavours {
            let brain = geminiRoot.appendingPathComponent("\(f)/brain")
            if fm.fileExists(atPath: brain.path) {
                brainDirs.append(brain)
            }
        }

        let appExists = fm.fileExists(atPath: "/Applications/Antigravity.app")
        let agyBinary = Self.findAgyExecutable(fm: fm, home: home)
        let cliUsage = pollAgyCLIIfAvailable(binaryURL: agyBinary, now: now)
        let installed = appExists || agyBinary != nil || !brainDirs.isEmpty
        guard !brainDirs.isEmpty else {
            return ([], .idle, nil, nil, installed, cliUsage)
        }

        var allEvents: [ParsedUsageEvent] = []
        var newestTranscript: (url: URL, dirName: String, mtime: Date)? = nil

        for brain in brainDirs {
            guard let sessions = try? fm.contentsOfDirectory(
                at: brain,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for dir in sessions {
                let transcriptURL = dir.appendingPathComponent(".system_generated/logs/transcript.jsonl")
                guard let statInfo = Self.fileStat(transcriptURL.path) else { continue }
                let modDate = Date(timeIntervalSince1970: statInfo.mtime)
                if newestTranscript == nil || modDate > newestTranscript!.mtime {
                    newestTranscript = (transcriptURL, String(dir.lastPathComponent.prefix(8)), modDate)
                }
                guard modDate >= cutoff30d else { continue }

                if let cached = jsonlCache[transcriptURL.path] {
                    if cached.mtime == statInfo.mtime && cached.size == statInfo.size {
                        allEvents.append(contentsOf: cached.events)
                        continue
                    }
                    if statInfo.size > cached.size,
                       let delta = Self.parseAgyTranscriptDelta(at: transcriptURL, offset: cached.size) {
                        let combined = cached.events + delta.events
                        jsonlCache[transcriptURL.path] = TranscriptCacheEntry(
                            mtime: statInfo.mtime,
                            size: delta.consumedSize,
                            events: combined
                        )
                        allEvents.append(contentsOf: combined)
                        continue
                    }
                }

                let events = Self.parseAgyTranscript(at: transcriptURL)
                jsonlCache[transcriptURL.path] = TranscriptCacheEntry(
                    mtime: statInfo.mtime,
                    size: statInfo.size,
                    events: events
                )
                allEvents.append(contentsOf: events)
            }
        }

        var liveState: AISessionState = .idle
        if let newest = newestTranscript {
            let age = now.timeIntervalSince(newest.mtime)
            if age < 240 {
                liveState = Self.inferAntigravityState(at: newest.url, ageSeconds: age)
            }
        }

        return (
            allEvents,
            liveState,
            newestTranscript.map { "Session \($0.dirName)" },
            newestTranscript?.mtime,
            installed,
            cliUsage
        )
    }

    private func pollAgyCLIIfAvailable(binaryURL: URL?, now: Date) -> AgyCLIUsageResult? {
        guard let binaryURL else {
            cachedAgyCLIUsage = nil
            return nil
        }
        if now.timeIntervalSince(lastAgyCLICheckAt) < 20, let cachedAgyCLIUsage {
            return cachedAgyCLIUsage
        }
        lastAgyCLICheckAt = now
        let parsed = Self.runAgyUsageJSON(at: binaryURL)
        cachedAgyCLIUsage = parsed
        return parsed
    }

    private static func findAgyExecutable(fm: FileManager, home: URL) -> URL? {
        let candidates = [
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            home.appendingPathComponent(".local/bin/agy").path,
            home.appendingPathComponent(".gemini/antigravity/bin/agy").path,
            home.appendingPathComponent(".npm-global/bin/agy").path
        ]
        return candidates.first { fm.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    private static func runAgyUsageJSON(at executableURL: URL) -> AgyCLIUsageResult? {
        guard let text = runQuickCommand(executableURL, arguments: ["usage", "--json"], timeout: 3.5),
              let data = text.data(using: .utf8),
              !data.isEmpty else { return nil }
        return parseAgyUsageJSON(data)
    }

    private static func parseAgyUsageJSON(_ data: Data) -> AgyCLIUsageResult? {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var dictList: [[String: Any]] = []
        var accountName: String? = nil

        if let obj = root as? [String: Any] {
            accountName = (obj["account"] as? String)
                ?? (obj["email"] as? String)
                ?? (obj["user"] as? String)
            for key in ["limits", "quotas", "windows", "buckets", "entries", "models"] {
                if let arr = obj[key] as? [[String: Any]] {
                    dictList.append(contentsOf: arr)
                }
            }
            if dictList.isEmpty { dictList.append(obj) }
        } else if let arr = root as? [[String: Any]] {
            dictList = arr
        }

        var frac5h: Double? = nil
        var frac7d: Double? = nil
        var reset5h: Date? = nil
        var reset7d: Date? = nil

        for item in dictList {
            let label = ((item["window"] as? String)
                ?? (item["name"] as? String)
                ?? (item["id"] as? String)
                ?? (item["label"] as? String)
                ?? "").lowercased()
            let used = extractUsedFraction(from: item)
            let reset = parseISO((item["resets_at"] as? String)
                ?? (item["resetsAt"] as? String)
                ?? (item["reset_at"] as? String)
                ?? (item["resetAt"] as? String))

            if label.contains("5h") || label.contains("5 h") || label.contains("five") || label.contains("hour") {
                if let u = used { frac5h = max(frac5h ?? 0, u) }
                if let r = reset { reset5h = r }
            } else if label.contains("7d") || label.contains("7 d") || label.contains("7 j") || label.contains("week") {
                if let u = used { frac7d = max(frac7d ?? 0, u) }
                if let r = reset { reset7d = r }
            } else if let u = used, frac5h == nil {
                frac5h = u
                if let r = reset { reset5h = r }
            }
        }

        if frac5h == nil && frac7d == nil { return nil }
        return AgyCLIUsageResult(
            accountName: accountName,
            fiveHourFraction: frac5h,
            sevenDayFraction: frac7d,
            reset5hDate: reset5h,
            reset7dDate: reset7d
        )
    }

    private static func extractUsedFraction(from dict: [String: Any]) -> Double? {
        for key in ["used_percent", "usedPercent", "used_pct", "percent_used", "utilization", "percentage"] {
            if let v = dict[key] as? Double { return min(1.0, max(0.0, v > 1.0 ? v / 100.0 : v)) }
            if let v = dict[key] as? Int { return min(1.0, max(0.0, Double(v) / 100.0)) }
        }
        for key in ["remaining_percent", "remainingPercent", "remaining_pct", "remaining_fraction", "remaining"] {
            if let v = dict[key] as? Double {
                let rem = v > 1.0 ? v / 100.0 : v
                return min(1.0, max(0.0, 1.0 - rem))
            }
            if let v = dict[key] as? Int { return min(1.0, max(0.0, 1.0 - Double(v) / 100.0)) }
        }
        if let f = (dict["usedFraction"] as? Double) ?? (dict["used_fraction"] as? Double) {
            return min(1.0, max(0.0, f))
        }
        return nil
    }

    private static func parseAgyTranscriptDelta(at url: URL, offset: UInt64) -> (events: [ParsedUsageEvent], consumedSize: UInt64)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil,
              let data = try? handle.readToEnd(),
              !data.isEmpty,
              let lastNewlineIdx = data.lastIndex(of: 0x0A) else { return nil }
        let slice = data[..<data.index(after: lastNewlineIdx)]
        return (parseAgyLines(in: slice), offset + UInt64(slice.count))
    }

    private static func parseAgyTranscript(at url: URL) -> [ParsedUsageEvent] {
        guard let content = try? Data(contentsOf: url) else { return [] }
        return parseAgyLines(in: content)
    }

    private static let agyLineMarkers = ["\"USER_EXPLICIT\"", "\"PLANNER_RESPONSE\"", "\"error\""].map { Data($0.utf8) }

    private static func parseAgyLines(in content: Data) -> [ParsedUsageEvent] {
        var out: [ParsedUsageEvent] = []
        for line in content.split(separator: 0x0A) { autoreleasepool {
            guard agyLineMarkers.contains(where: { line.range(of: $0) != nil }),
                  let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let ts = parseISO(obj["created_at"] as? String) else { return }

            let source = (obj["source"] as? String) ?? ""
            let type = (obj["type"] as? String) ?? ""

            if let errText = obj["error"] as? String, isQuotaExhaustionMessage(errText) {
                out.append(ParsedUsageEvent(
                    timestamp: ts, model: "", inputTokens: 0, outputTokens: 0,
                    cacheReadTokens: 0, cacheWriteTokens: 0,
                    isPrompt: false, isModelTurn: false, isQuotaError: true
                ))
            }

            if source == "USER_EXPLICIT" {
                out.append(ParsedUsageEvent(
                    timestamp: ts, model: "", inputTokens: 0, outputTokens: 0,
                    cacheReadTokens: 0, cacheWriteTokens: 0,
                    isPrompt: true, isModelTurn: false, isQuotaError: false
                ))
            } else if source == "MODEL" && type == "PLANNER_RESPONSE" {
                let input = max(0, (obj["input_tokens"] as? Int) ?? 0)
                let output = max(0, (obj["output_tokens"] as? Int) ?? 0)
                let cacheRead = max(0, (obj["cache_read_tokens"] as? Int) ?? 0)
                let model = (obj["model"] as? String) ?? "gemini"
                out.append(ParsedUsageEvent(
                    timestamp: ts, model: model, inputTokens: input, outputTokens: output,
                    cacheReadTokens: cacheRead, cacheWriteTokens: 0,
                    isPrompt: false, isModelTurn: true, isQuotaError: false
                ))
            }
        } }
        return out
    }

    private static func isQuotaExhaustionMessage(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        if lower.contains("503") || lower.contains("no capacity") || lower.contains("temporarily unavailable") {
            return false
        }
        let markers = [
            "resource_exhausted", "individual quota", "quota reached", "quota exceeded",
            "usage limit", "rate limit", "rate_limit", "too many requests", "http 429"
        ]
        return markers.contains { lower.contains($0) }
    }

    private static func inferAntigravityState(at url: URL, ageSeconds: TimeInterval) -> AISessionState {
        guard let tailData = readTail(of: url, maxBytes: 48 * 1024) else {
            return ageSeconds < 45 ? .completedRecently : .idle
        }
        let lines = tailData.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
        for line in lines.reversed() {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
            let source = obj["source"] as? String ?? ""
            let type = obj["type"] as? String ?? ""
            let status = obj["status"] as? String ?? ""

            if source == "USER_EXPLICIT" && ageSeconds < 120 { return .working }
            if source == "MODEL" {
                if status != "DONE" && ageSeconds < 150 { return .working }
                if type == "PLANNER_RESPONSE",
                   let calls = obj["tool_calls"] as? [[String: Any]], !calls.isEmpty, ageSeconds < 90 {
                    return .working
                }
                if ageSeconds < 90 { return .completedRecently }
            }
            break
        }
        return ageSeconds < 120 ? .completedRecently : .idle
    }

    // MARK: - 2. Claude Code & Claude Desktop Scanner (Multi-Dir Support)

    private func scanClaude(
        home: URL,
        cutoff: Date,
        fm: FileManager
    ) -> (events: [ParsedUsageEvent], latestModified: Date?, installed: Bool) {
        var configDirs: [URL] = [home.appendingPathComponent(".claude")]
        if let envDir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !envDir.isEmpty {
            let expanded = (envDir as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded)
            if !configDirs.contains(url) { configDirs.append(url) }
        }
        if let homeEntries = try? fm.contentsOfDirectory(at: home, includingPropertiesForKeys: [.isDirectoryKey], options: []) {
            for item in homeEntries where item.lastPathComponent.hasPrefix(".claude-") {
                if !configDirs.contains(item) { configDirs.append(item) }
            }
        }

        let desktopClaudeCodeDir = home.appendingPathComponent("Library/Application Support/Claude/claude-code")
        let installed = fm.fileExists(atPath: "/Applications/Claude.app")
            || fm.fileExists(atPath: desktopClaudeCodeDir.path)
            || Self.findClaudeCLI(home: home, fm: fm) != nil
            || configDirs.contains { fm.fileExists(atPath: $0.path) }

        var allEvents: [ParsedUsageEvent] = []
        var latestMod: Date? = nil

        for cfg in configDirs {
            let projectsDir = cfg.appendingPathComponent("projects")
            guard fm.fileExists(atPath: projectsDir.path),
                  let enumerator = fm.enumerator(
                    at: projectsDir,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                  ) else { continue }

            while let url = enumerator.nextObject() as? URL {
                guard url.pathExtension == "jsonl",
                      let statInfo = Self.fileStat(url.path) else { continue }
                let modDate = Date(timeIntervalSince1970: statInfo.mtime)
                if latestMod == nil || modDate > latestMod! { latestMod = modDate }
                guard modDate >= cutoff else { continue }

                // Taken out of the cache while it is updated, so its arrays are not copied.
                var state = claudeCache.removeValue(forKey: url.path) ?? ClaudeTranscriptState()
                if state.mtime != statInfo.mtime || state.size != statInfo.size {
                    if statInfo.size < state.consumed { state = ClaudeTranscriptState() }   // rewritten
                    Self.readNewClaudeLines(at: url, into: &state)
                    state.mtime = statInfo.mtime
                    state.size = statInfo.size
                }
                allEvents.append(contentsOf: state.events)
                claudeCache[url.path] = state
            }
        }

        return (allEvents, latestMod, installed)
    }

    private static let claudeLineMarkers = ["\"usage\"", "\"rate_limit", "\"type\":\"user\""].map { Data($0.utf8) }

    /// Reads the complete lines added since `state.consumed`. A line still being written waits for the next scan.
    private static func readNewClaudeLines(at url: URL, into state: inout ClaudeTranscriptState) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: state.consumed)) != nil,
              let added = try? handle.readToEnd(),
              let lastNewline = added.lastIndex(of: 0x0A) else { return }
        state.consumed += UInt64(added.distance(from: added.startIndex, to: lastNewline) + 1)
        for line in added[...lastNewline].split(separator: 0x0A) {
            autoreleasepool { readClaudeLine(line, into: &state) }
        }
    }

    private static func readClaudeLine(_ line: Data, into state: inout ClaudeTranscriptState) {
        guard claudeLineMarkers.contains(where: { line.range(of: $0) != nil }),
              let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let ts = parseISO(obj["timestamp"] as? String) else { return }

        if (obj["type"] as? String) == "user" {
            // Tool results are written as "user" lines too: they are not prompts.
            if let parts = (obj["message"] as? [String: Any])?["content"] as? [[String: Any]],
               parts.contains(where: { ($0["type"] as? String) == "tool_result" }) { return }
            state.anonymousEvents.append(ParsedUsageEvent(
                timestamp: ts, model: "", inputTokens: 0, outputTokens: 0,
                cacheReadTokens: 0, cacheWriteTokens: 0,
                isPrompt: true, isModelTurn: false, isQuotaError: false
            ))
            return
        }

        if let err = obj["error"] as? String, isQuotaExhaustionMessage(err) {
            state.anonymousEvents.append(ParsedUsageEvent(
                timestamp: ts, model: "", inputTokens: 0, outputTokens: 0,
                cacheReadTokens: 0, cacheWriteTokens: 0,
                isPrompt: false, isModelTurn: false, isQuotaError: true
            ))
        }

        guard let msg = obj["message"] as? [String: Any],
              let usage = msg["usage"] as? [String: Any] else { return }

        let input = max(0, (usage["input_tokens"] as? Int) ?? 0)
        let output = max(0, (usage["output_tokens"] as? Int) ?? 0)
        let cacheRead = max(0, (usage["cache_read_input_tokens"] as? Int) ?? 0)
        let cacheWrite = max(0, (usage["cache_creation_input_tokens"] as? Int) ?? 0)
        let model = (msg["model"] as? String) ?? "claude"
        let ev = ParsedUsageEvent(
            timestamp: ts,
            model: model,
            inputTokens: input,
            outputTokens: output,
            cacheReadTokens: cacheRead,
            cacheWriteTokens: cacheWrite,
            isPrompt: false,
            isModelTurn: true,
            isQuotaError: false
        )

        // Keep the final/highest token chunk per `message.id` so streaming lines aren't double-counted.
        if let msgId = msg["id"] as? String, !msgId.isEmpty {
            if state.byMessageId[msgId] == nil {
                state.orderedIds.append(msgId)
                state.byMessageId[msgId] = ev
            } else if let prev = state.byMessageId[msgId] {
                let prevTotal = prev.inputTokens + prev.outputTokens + prev.cacheReadTokens + prev.cacheWriteTokens
                let newTotal = input + output + cacheRead + cacheWrite
                if newTotal >= prevTotal {
                    state.byMessageId[msgId] = ev
                }
            }
        } else {
            state.anonymousEvents.append(ev)
        }
    }

    private static func readClaudeDesktopHistory(
        home: URL,
        now: Date,
        fm: FileManager
    ) -> (fiveHourPct: Double?, sevenDayPct: Double?, capturedAt: Date?, latestSessionAt: Date?) {
        let appSup = home.appendingPathComponent("Library/Application Support/Claude")
        let histURL = appSup.appendingPathComponent("plan-usage-history.json")
        var fhPct: Double? = nil
        var sdPct: Double? = nil
        var capturedAt: Date? = nil

        if let data = try? Data(contentsOf: histURL),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let samples = root["samples"] as? [[String: Any]] {
            for sample in samples.reversed() {
                guard let u = sample["u"] as? [String: Any], !u.isEmpty else { continue }
                let fh = (u["fh"] as? Double) ?? (u["fh"] as? Int).map(Double.init)
                let sd = (u["sd"] as? Double) ?? (u["sd"] as? Int).map(Double.init)
                guard fh != nil || sd != nil else { continue }
                let tsMs = (sample["t"] as? Double) ?? (sample["t"] as? Int).map(Double.init)
                let dt = tsMs.map { Date(timeIntervalSince1970: $0 / 1000.0) }
                guard let dt else { continue }
                let age = now.timeIntervalSince(dt)
                // Only apply non-expired windows: 5h samples expire after 5h, 7d samples after 7d.
                let validFh = age <= 5 * 3600 ? fh : nil
                let validSd = age <= 7 * 86_400 ? sd : nil
                if validFh != nil || validSd != nil {
                    fhPct = validFh
                    sdPct = validSd
                    capturedAt = dt
                    break
                }
                // Stop scanning further back once older than 7 days
                if age > 7 * 86_400 { break }
            }
        }

        var latestSess: Date? = nil
        let ccSessions = appSup.appendingPathComponent("claude-code-sessions")
        if let enumerator = fm.enumerator(at: ccSessions, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            while let url = enumerator.nextObject() as? URL {
                guard url.pathExtension == "json",
                      let st = Self.fileStat(url.path) else { continue }
                let d = Date(timeIntervalSince1970: st.mtime)
                if latestSess == nil || d > latestSess! { latestSess = d }
            }
        }
        return (fhPct, sdPct, capturedAt, latestSess)
    }

    private static func findClaudeCLI(home: URL, fm: FileManager) -> URL? {
        let hp = home.path
        var candidates = [
            "\(hp)/.local/bin/claude",
            "/opt/homebrew/bin/claude",
            "/usr/local/bin/claude",
            "\(hp)/.npm-global/bin/claude",
            "\(hp)/.bun/bin/claude"
        ]
        // Also discover Claude Desktop's bundled `claude-code/*/claude.app/Contents/MacOS/claude`
        let ccRoot = "\(hp)/Library/Application Support/Claude/claude-code"
        if let versions = try? fm.contentsOfDirectory(atPath: ccRoot) {
            let sorted = versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            for version in sorted {
                let dir = "\(ccRoot)/\(version)"
                // Newer Claude Desktop builds add a hash folder between the version and the app.
                let builds = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
                candidates += ([""] + builds.map { "/\($0)" }).map { "\(dir)\($0)/claude.app/Contents/MacOS/claude" }
            }
        }
        let nvmNode = "\(hp)/.nvm/versions/node"
        if let versions = try? fm.contentsOfDirectory(atPath: nvmNode) {
            let sorted = versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            candidates += sorted.map { "\(nvmNode)/\($0)/bin/claude" }
        }
        return candidates.first { fm.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    // MARK: - 3. Codex Sessions Scanner (`~/.codex/sessions` + `archived_sessions`)

    private func scanCodex(
        home: URL,
        cutoff: Date,
        fm: FileManager
    ) -> (events: [ParsedUsageEvent], latestModified: Date?, primaryPct: Double?, primaryReset: Date?, secondaryPct: Double?, secondaryReset: Date?, planType: String?, installed: Bool) {
        let codexDir = home.appendingPathComponent(".codex")
        let installed = fm.fileExists(atPath: "/Applications/Codex.app")
            || fm.fileExists(atPath: codexDir.path)
            || CodexPlanGauge.codexExecutable() != nil

        let sessionDirs = [
            codexDir.appendingPathComponent("sessions"),
            codexDir.appendingPathComponent("archived_sessions")
        ]

        var latestMod: Date? = nil
        // Track Codex Desktop / CLI SQLite WAL activity timestamp for responsive live detection
        for dbName in ["state_5.sqlite-wal", "state_5.sqlite", "logs_2.sqlite-wal"] {
            if let st = Self.fileStat(codexDir.appendingPathComponent(dbName).path) {
                let d = Date(timeIntervalSince1970: st.mtime)
                if latestMod == nil || d > latestMod! { latestMod = d }
            }
        }

        var allEvents: [ParsedUsageEvent] = []
        var newestRateSummary: CodexFileScanSummary? = nil

        for dir in sessionDirs where fm.fileExists(atPath: dir.path) {
            guard let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            while let url = enumerator.nextObject() as? URL {
                guard url.pathExtension == "jsonl",
                      let statInfo = Self.fileStat(url.path) else { continue }
                let modDate = Date(timeIntervalSince1970: statInfo.mtime)
                if latestMod == nil || modDate > latestMod! { latestMod = modDate }
                guard modDate >= cutoff else { continue }

                let summary: CodexFileScanSummary
                if let cached = codexCache[url.path],
                   cached.mtime == statInfo.mtime,
                   cached.size == statInfo.size {
                    summary = cached
                } else {
                    summary = Self.parseCodexSession(at: url, mtime: statInfo.mtime, size: statInfo.size)
                    codexCache[url.path] = summary
                }

                if let ts = summary.latestEventDate,
                   (summary.inputTokens + summary.outputTokens + summary.cachedTokens) > 0 {
                    allEvents.append(ParsedUsageEvent(
                        timestamp: ts,
                        model: summary.model,
                        inputTokens: summary.inputTokens,
                        outputTokens: summary.outputTokens,
                        cacheReadTokens: summary.cachedTokens,
                        cacheWriteTokens: 0,
                        isPrompt: true,
                        isModelTurn: true,
                        isQuotaError: false
                    ))
                }
                if summary.primaryUsedPct != nil || summary.secondaryUsedPct != nil || summary.planType != nil {
                    if newestRateSummary == nil || summary.mtime > newestRateSummary!.mtime {
                        newestRateSummary = summary
                    }
                }
            }
        }

        return (
            allEvents,
            latestMod,
            newestRateSummary?.primaryUsedPct,
            newestRateSummary?.primaryResetsAt,
            newestRateSummary?.secondaryUsedPct,
            newestRateSummary?.secondaryResetsAt,
            newestRateSummary?.planType,
            installed
        )
    }

    private static func parseCodexSession(at url: URL, mtime: TimeInterval, size: UInt64) -> CodexFileScanSummary {
        var latestDate: Date? = nil
        var model = "codex"
        var maxInput = 0
        var maxCached = 0
        var maxOutput = 0
        var primaryPct: Double? = nil
        var primaryReset: Date? = nil
        var secondaryPct: Double? = nil
        var secondaryReset: Date? = nil
        var planType: String? = nil

        if let content = try? String(contentsOf: url, encoding: .utf8) {
            content.enumerateLines { line, _ in
                guard let data = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }

                if let ts = parseISO(obj["timestamp"] as? String) {
                    latestDate = ts
                }

                guard let payload = obj["payload"] as? [String: Any] else { return }
                if let m = payload["model"] as? String, !m.isEmpty { model = m }

                if (payload["type"] as? String) == "token_count" {
                    if let info = payload["info"] as? [String: Any],
                       let total = info["total_token_usage"] as? [String: Any] {
                        maxInput = max(maxInput, (total["input_tokens"] as? Int) ?? 0)
                        maxCached = max(maxCached, (total["cached_input_tokens"] as? Int) ?? 0)
                        maxOutput = max(maxOutput, (total["output_tokens"] as? Int) ?? 0)
                    }
                    if let limits = payload["rate_limits"] as? [String: Any] {
                        if let pt = limits["plan_type"] as? String, !pt.isEmpty {
                            planType = pt
                        }
                        primaryPct = nil; primaryReset = nil; secondaryPct = nil; secondaryReset = nil
                        for (key, weeklyByDefault) in [("primary", false), ("secondary", true)] {
                            guard let window = limits[key] as? [String: Any],
                                  let pct = (window["used_percent"] as? NSNumber)?.doubleValue else { continue }
                            let reset = (window["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                            if isWeekly(window, default: weeklyByDefault) {
                                secondaryPct = pct; secondaryReset = reset
                            } else {
                                primaryPct = pct; primaryReset = reset
                            }
                        }
                    }
                }
            }
        }

        return CodexFileScanSummary(
            mtime: mtime,
            size: size,
            latestEventDate: latestDate ?? Date(timeIntervalSince1970: mtime),
            model: model,
            inputTokens: maxInput,
            cachedTokens: maxCached,
            outputTokens: maxOutput,
            primaryUsedPct: primaryPct,
            primaryResetsAt: primaryReset,
            secondaryUsedPct: secondaryPct,
            secondaryResetsAt: secondaryReset,
            planType: planType
        )
    }

    /// primary/secondary are not tied to a window: some plans have only a weekly one.
    private static func isWeekly(_ window: [String: Any], default fallback: Bool) -> Bool {
        (window["window_minutes"] as? Int).map { $0 > 24 * 60 } ?? fallback
    }

    // MARK: - 4. Gemini CLI Scanner

    private func scanGeminiCLI(
        home: URL,
        cutoff: Date,
        fm: FileManager
    ) -> (events: [ParsedUsageEvent], latestModified: Date?, installed: Bool) {
        let tmpDir = home.appendingPathComponent(".gemini/tmp")
        let binInstalled = ShellTools.findExecutable(["gemini"]) != nil
        guard fm.fileExists(atPath: tmpDir.path) else {
            return ([], nil, binInstalled)
        }

        var events: [ParsedUsageEvent] = []
        var latestMod: Date? = nil

        if let enumerator = fm.enumerator(at: tmpDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            while let url = enumerator.nextObject() as? URL {
                guard url.pathExtension == "json",
                      url.path.contains("/chats/"),
                      let statInfo = Self.fileStat(url.path) else { continue }
                let modDate = Date(timeIntervalSince1970: statInfo.mtime)
                if latestMod == nil || modDate > latestMod! { latestMod = modDate }
                guard modDate >= cutoff else { continue }

                if let data = try? Data(contentsOf: url),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let msgs = obj["messages"] as? [[String: Any]] {
                    for msg in msgs where (msg["type"] as? String) == "gemini" {
                        let ts = Self.parseISO(msg["timestamp"] as? String) ?? modDate
                        let tokens = msg["tokens"] as? [String: Any]
                        let input = (tokens?["input"] as? Int) ?? 0
                        let output = (tokens?["output"] as? Int) ?? 0
                        let cached = (tokens?["cached"] as? Int) ?? 0
                        let model = (msg["model"] as? String) ?? "gemini-cli"
                        events.append(ParsedUsageEvent(
                            timestamp: ts, model: model,
                            inputTokens: input, outputTokens: output,
                            cacheReadTokens: cached, cacheWriteTokens: 0,
                            isPrompt: true, isModelTurn: true, isQuotaError: false
                        ))
                    }
                }
            }
        }
        return (events, latestMod, binInstalled || !events.isEmpty)
    }

    // MARK: - 5. Cursor & Windsurf Local Scanner

    private static func scanCursor(
        home: URL,
        now: Date,
        fm: FileManager
    ) -> (installed: Bool, plan: String?, count5h: Int, todayCount: Int, count7d: Int, latestModified: Date?) {
        let installed = fm.fileExists(atPath: "/Applications/Cursor.app")
            || fm.fileExists(atPath: "/Applications/Windsurf.app")
            || fm.fileExists(atPath: home.appendingPathComponent(".cursor").path)
        guard installed else { return (false, nil, 0, 0, 0, nil) }

        let dbURL = home.appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")
        guard fm.fileExists(atPath: dbURL.path) else { return (true, nil, 0, 0, 0, nil) }

        // Read-only temp copy avoids lock conflicts while Cursor is open
        let tmpPath = NSTemporaryDirectory() + "mark-cursor-\(UUID().uuidString).vscdb"
        defer { try? fm.removeItem(atPath: tmpPath) }
        guard (try? fm.copyItem(at: dbURL, to: URL(fileURLWithPath: tmpPath))) != nil else {
            return (true, nil, 0, 0, 0, nil)
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(tmpPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return (true, nil, 0, 0, 0, nil)
        }
        defer { sqlite3_close(db) }

        func readKey(_ key: String) -> String? {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT value FROM ItemTable WHERE key = ? LIMIT 1", -1, &stmt, nil) == SQLITE_OK,
                  let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            guard sqlite3_step(stmt) == SQLITE_ROW,
                  let ptr = sqlite3_column_text(stmt, 0) else { return nil }
            return String(cString: ptr)
        }

        let rawPlan = readKey("cursorAuth/stripeMembershipType")?.trimmingCharacters(in: CharacterSet(charactersIn: "\" \n"))
        var count5h = 0
        var todayCount = 0
        var count7d = 0
        var latestDate: Date? = nil
        let calendar = Calendar.current
        let cut5h = now.addingTimeInterval(-5 * 3600)
        let cut7d = now.addingTimeInterval(-7 * 86_400)

        if let composerRaw = readKey("composer.composerHeaders"),
           let data = composerRaw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let list = obj["allComposers"] as? [[String: Any]] {
            for item in list {
                let tsMs = (item["lastUpdatedAt"] as? Double)
                    ?? (item["createdAt"] as? Double)
                    ?? (item["lastUpdatedAt"] as? Int).map(Double.init)
                    ?? (item["createdAt"] as? Int).map(Double.init)
                if let tsMs {
                    let dt = Date(timeIntervalSince1970: tsMs / 1000.0)
                    if latestDate == nil || dt > latestDate! { latestDate = dt }
                    if dt >= cut5h { count5h += 1 }
                    if calendar.isDate(dt, inSameDayAs: now) { todayCount += 1 }
                    if dt >= cut7d { count7d += 1 }
                }
            }
        }

        return (true, rawPlan, count5h, todayCount, count7d, latestDate)
    }

    // MARK: - 6. GitHub Copilot Local Scanner

    private static func scanCopilotLogs(
        home: URL,
        now: Date,
        fm: FileManager
    ) -> (count5h: Int, todayCount: Int, latestModified: Date?) {
        let logsDir = home.appendingPathComponent(".copilot/logs")
        guard let urls = try? fm.contentsOfDirectory(at: logsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return (0, 0, nil)
        }
        let calendar = Calendar.current
        let cut5h = now.addingTimeInterval(-5 * 3600)
        var c5h = 0
        var count = 0
        var latest: Date? = nil
        for u in urls where u.pathExtension == "log" {
            guard let st = fileStat(u.path) else { continue }
            let mod = Date(timeIntervalSince1970: st.mtime)
            if latest == nil || mod > latest! { latest = mod }
            if mod >= cut5h { c5h += 1 }
            if calendar.isDate(mod, inSameDayAs: now) { count += 1 }
        }
        return (c5h, count, latest)
    }

    private static func readGHUser(from hostsURL: URL) -> String? {
        guard let content = try? String(contentsOf: hostsURL, encoding: .utf8) else { return nil }
        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("user:") {
                return trimmed.replacingOccurrences(of: "user:", with: "").trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func hasCopilotVSCodeExtension(home: URL, fm: FileManager) -> Bool {
        let extDir = home.appendingPathComponent(".vscode/extensions")
        guard let items = try? fm.contentsOfDirectory(atPath: extDir.path) else { return false }
        return items.contains { $0.lowercased().hasPrefix("github.copilot") }
    }

    // MARK: - 7. Local AI Runtimes (Ollama / LM Studio)

    private func probeLocalRuntimes(
        home: URL,
        lmStudioURL: String,
        fm: FileManager
    ) async -> (installed: Bool, loadedModels: [String], modelCount: Int, loadPct: Double?) {
        let ollamaExists = fm.fileExists(atPath: "/Applications/Ollama.app")
            || fm.fileExists(atPath: home.appendingPathComponent(".ollama").path)
            || ShellTools.findExecutable(["ollama"]) != nil
        let lmsExists = fm.fileExists(atPath: "/Applications/LM Studio.app")

        var loaded: [String] = []
        var totalModels = 0
        var totalLoadedBytes: Double = 0

        if ollamaExists {
            if let psData = await fetchQuickJSON("http://127.0.0.1:11434/api/ps"),
               let models = psData["models"] as? [[String: Any]] {
                for m in models {
                    if let name = m["name"] as? String { loaded.append(name) }
                    let size = ((m["size_vram"] as? NSNumber) ?? (m["size"] as? NSNumber))?.doubleValue ?? 0
                    totalLoadedBytes += size
                }
            }
            if let tagsData = await fetchQuickJSON("http://127.0.0.1:11434/api/tags"),
               let models = tagsData["models"] as? [[String: Any]] {
                totalModels = models.count
            }
        }

        if lmsExists {
            let trimmed = lmStudioURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let endpoint = trimmed.isEmpty ? "http://127.0.0.1:1234/v1/models" : "\(trimmed)/models"
            if let lmsData = await fetchQuickJSON(endpoint),
               let arr = lmsData["data"] as? [[String: Any]] {
                totalModels += arr.count
                for item in arr.prefix(3) {
                    if let id = item["id"] as? String, !loaded.contains(id) { loaded.append(id) }
                }
            }
        }

        let physMem = Double(ProcessInfo.processInfo.physicalMemory)
        // Share of this Mac's memory held by the loaded models. Unknown if no runtime reports a size.
        let loadPct: Double? = loaded.isEmpty ? 0
            : (totalLoadedBytes > 0 && physMem > 0 ? min(1.0, totalLoadedBytes / physMem) : nil)

        return (ollamaExists || lmsExists, loaded, totalModels, loadPct)
    }

    private func fetchQuickJSON(_ urlString: String) async -> [String: Any]? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 0.7)
        req.httpMethod = "GET"
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    // MARK: - Low-level File & Process Helpers

    private static func runQuickCommand(_ executableURL: URL, arguments: [String], timeout: TimeInterval) -> String? {
        let proc = Process()
        proc.executableURL = executableURL
        proc.arguments = arguments
        proc.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        let done = DispatchGroup()
        done.enter()
        proc.terminationHandler = { _ in done.leave() }
        do { try proc.run() } catch { return nil }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            proc.terminate()
            return nil
        }
        guard proc.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)
    }

    private static func fileStat(_ path: String) -> (mtime: TimeInterval, size: UInt64)? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        let mtime = TimeInterval(st.st_mtimespec.tv_sec) + TimeInterval(st.st_mtimespec.tv_nsec) / 1_000_000_000.0
        return (mtime, UInt64(max(0, st.st_size)))
    }

    private static func readTail(of url: URL, maxBytes: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return nil }
        let start = end > UInt64(maxBytes) ? end - UInt64(maxBytes) : 0
        guard (try? handle.seek(toOffset: start)) != nil else { return nil }
        return try? handle.readToEnd()
    }
}

// MARK: - Main-Actor Manager

@MainActor
final class AIUsageManager: ObservableObject {
    static let shared = AIUsageManager()

    @Published private(set) var snapshots: [AIProviderID: AIProviderSnapshot] = [:]
    @Published private(set) var antigravitySnapshot: AIProviderSnapshot = .placeholder(.antigravity)
    @Published private(set) var modelStats24h: [AIModelUsageStat] = []
    @Published private(set) var modelStats7d: [AIModelUsageStat] = []
    @Published private(set) var modelStats30d: [AIModelUsageStat] = []
    @Published private(set) var frontmostBundleID: String = ""
    @Published private(set) var frontmostAppName: String = ""
    @Published private(set) var activeAIProvider: AIProviderID? = nil
    @Published private(set) var isAIPageActive: Bool = false
    @Published private(set) var activeAIContextLabel: String = ""
    @Published private(set) var isRefreshing: Bool = false
    @Published var selectedDetailProvider: AIProviderID? = nil

    @Published var compactDisplayMode: CompactNotchUsageMode = {
        let raw = UserDefaults.standard.string(forKey: "mark.usage.compactMode") ?? ""
        return CompactNotchUsageMode(rawValue: raw) ?? .smartByActiveApp
    }() {
        didSet { UserDefaults.standard.set(compactDisplayMode.rawValue, forKey: "mark.usage.compactMode") }
    }

    @Published var selectedCompactProvider: AIProviderID? = {
        let raw = UserDefaults.standard.string(forKey: "mark.usage.pinnedProvider") ?? ""
        return AIProviderID(rawValue: raw)
    }() {
        didSet {
            UserDefaults.standard.set(selectedCompactProvider?.rawValue ?? "", forKey: "mark.usage.pinnedProvider")
            evaluateAIPageContext()
        }
    }

    @Published var compactShowValue: Bool = UserDefaults.standard.object(forKey: "mark.usage.compactShowValue") as? Bool ?? true {
        didSet { UserDefaults.standard.set(compactShowValue, forKey: "mark.usage.compactShowValue") }
    }

    @Published var hiddenProviders: Set<AIProviderID> = {
        let raw = UserDefaults.standard.stringArray(forKey: "mark.usage.hiddenProviders") ?? []
        return Set(raw.compactMap { AIProviderID(rawValue: $0) })
    }() {
        didSet {
            UserDefaults.standard.set(hiddenProviders.map(\.rawValue), forKey: "mark.usage.hiddenProviders")
            evaluateAIPageContext()
        }
    }

    @Published private(set) var completionPulseCounter: Int = 0
    @Published private(set) var lastCompletedProvider: AIProviderID? = nil
    private var previousLiveStates: [AIProviderID: AISessionState] = [:]

    func isProviderVisible(_ id: AIProviderID) -> Bool {
        !hiddenProviders.contains(id)
    }

    func toggleProviderVisibility(_ id: AIProviderID) {
        if hiddenProviders.contains(id) {
            hiddenProviders.remove(id)
        } else {
            hiddenProviders.insert(id)
        }
    }

    @Published var showInExpandedHeader: Bool = UserDefaults.standard.object(forKey: "mark.usage.showInHeader") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showInExpandedHeader, forKey: "mark.usage.showInHeader") }
    }

    @Published var alertsEnabled: Bool = UserDefaults.standard.object(forKey: "mark.usage.alertsEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(alertsEnabled, forKey: "mark.usage.alertsEnabled") }
    }

    @Published private(set) var accounts: [AntigravityAccountSlot] = []
    @Published private(set) var activeAccountID: UUID = UUID()

    var activeAccount: AntigravityAccountSlot {
        accounts.first(where: { $0.id == activeAccountID })
            ?? accounts.first
            ?? AntigravityAccountSlot(
                id: activeAccountID,
                name: tr("Compte principal"),
                intervals: [AntigravityAccountInterval(start: .distantPast, end: nil)]
            )
    }

    private let scanner = AIUsageScannerActor()
    private var lastScan: MultiProviderScanOutput?
    private var lastScanCompletedAt: Date = .distantPast
    private var pollTimer: Timer?
    private var contextTimer: Timer?
    private var quickRefreshTask: Task<Void, Never>?
    private var rebuildTask: Task<Void, Never>?
    /// Totals of the last scan, per provider: state changes between two scans reuse them.
    private var aggregateCache: [AIProviderID: ProviderTotals] = [:]
    private var frontmostPID: pid_t = 0
    private var workspaceObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()
    private var lastAlertLevel: [AIProviderID: Int] = [:]
    private var resets: UsageResets = UserDefaults.standard.data(forKey: "nook.usage.resets")
        .flatMap { try? JSONDecoder().decode(UsageResets.self, from: $0) } ?? UsageResets()
    /// Resets to announce, kept until somebody is in front of the Mac.
    private var pendingResets: [(provider: AIProviderID, limits: [String])] = []
    private var isAnnouncingResets = false

    private static let accountsStorageKey = "mark.usage.agyAccounts.v1"
    private static let activeAccountStorageKey = "mark.usage.agyActiveAccountID.v1"

    private static let terminalBundles: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
        "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty",
        "com.github.wez.wezterm"
    ]

    private static let browserBundleIDs: Set<String> = [
        "com.apple.Safari",
        "com.apple.SafariTechnologyPreview",
        "com.google.Chrome",
        "com.google.Chrome.beta",
        "com.google.Chrome.canary",
        "company.thebrowser.Browser",
        "company.thebrowser.dia",
        "com.brave.Browser",
        "com.microsoft.edgemac",
        "org.mozilla.firefox",
        "com.operasoftware.Opera",
        "com.vivaldi.Vivaldi",
        "app.zen-browser.zen",
        "org.chromium.Chromium",
        "ai.perplexity.comet"
    ]

    private init() {
        for provider in AIProviderID.allCases {
            snapshots[provider] = .placeholder(provider)
        }
        loadAccountSlots()
        syncFrontmostApp(NSWorkspace.shared.frontmostApplication)

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor in
                self?.syncFrontmostApp(app)
            }
        }

        contextTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard PluginRegistry.shared.isInstalled("ai") else { return }
                self?.evaluateAIPageContext()
            }
        }
        if let contextTimer {
            RunLoop.main.add(contextTimer, forMode: .common)
        }

        pollTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.pollTick()
            }
        }
        if let pollTimer {
            RunLoop.main.add(pollTimer, forMode: .common)
        }

        Task {
            await MainActor.run {
                AppState.shared.$claudePlanUsage
                    .dropFirst()
                    .sink { [weak self] _ in self?.scheduleRebuild() }
                    .store(in: &self.cancellables)
                AppState.shared.$codexPlanUsage
                    .dropFirst()
                    .sink { [weak self] _ in self?.scheduleRebuild() }
                    .store(in: &self.cancellables)
                AppState.shared.$pendingApproval
                    .dropFirst()
                    .sink { [weak self] _ in self?.scheduleRebuild() }
                    .store(in: &self.cancellables)
                AppState.shared.$pendingQuestion
                    .dropFirst()
                    .sink { [weak self] _ in self?.scheduleRebuild() }
                    .store(in: &self.cancellables)
                AppState.shared.$tasks
                    .dropFirst()
                    .sink { [weak self] _ in self?.scheduleRebuild() }
                    .store(in: &self.cancellables)
            }
            try? await Task.sleep(for: .milliseconds(350))
            await refreshNow()
        }
    }

    private func pollTick() async {
        // The Usage IA plugin: removed, no quota is read at all.
        guard PluginRegistry.shared.isInstalled("ai") else { return }
        let anyLive = snapshots.values.contains { $0.sessionState.isLive }
        let interval: TimeInterval = (isAIPageActive || anyLive) ? 10.0 : 30.0
        guard Date().timeIntervalSince(lastScanCompletedAt) >= interval else { return }
        await refreshNow()
    }

    func scheduleQuickRefresh() {
        quickRefreshTask?.cancel()
        quickRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled else { return }
            await self?.refreshNow()
        }
    }

    // MARK: - Multi-Account Antigravity Slots

    private func loadAccountSlots() {
        if let data = UserDefaults.standard.data(forKey: Self.accountsStorageKey),
           let decoded = try? JSONDecoder().decode([AntigravityAccountSlot].self, from: data),
           !decoded.isEmpty {
            accounts = decoded
            let savedID = UserDefaults.standard.string(forKey: Self.activeAccountStorageKey).flatMap(UUID.init(uuidString:))
            activeAccountID = decoded.first(where: { $0.id == savedID })?.id ?? decoded[0].id
        } else {
            let initial = AntigravityAccountSlot(
                id: UUID(),
                name: tr("Compte principal"),
                intervals: [AntigravityAccountInterval(start: .distantPast, end: nil)]
            )
            accounts = [initial]
            activeAccountID = initial.id
            saveAccountSlots()
        }
    }

    private func saveAccountSlots() {
        if let encoded = try? JSONEncoder().encode(accounts) {
            UserDefaults.standard.set(encoded, forKey: Self.accountsStorageKey)
        }
        UserDefaults.standard.set(activeAccountID.uuidString, forKey: Self.activeAccountStorageKey)
    }

    func switchAccount(to id: UUID) {
        guard id != activeAccountID,
              let targetIdx = accounts.firstIndex(where: { $0.id == id }) else { return }
        let now = Date()
        let cutoffPrune = now.addingTimeInterval(-31 * 86_400)

        if let oldIdx = accounts.firstIndex(where: { $0.id == activeAccountID }) {
            if let lastOpen = accounts[oldIdx].intervals.indices.last(where: { accounts[oldIdx].intervals[$0].end == nil }) {
                accounts[oldIdx].intervals[lastOpen].end = now
            }
            accounts[oldIdx].intervals.removeAll { ($0.end ?? .distantFuture) < cutoffPrune }
        }

        accounts[targetIdx].intervals.removeAll { ($0.end ?? .distantFuture) < cutoffPrune }
        if !accounts[targetIdx].intervals.contains(where: { $0.end == nil }) {
            accounts[targetIdx].intervals.append(AntigravityAccountInterval(start: now, end: nil))
        }

        activeAccountID = id
        lastAlertLevel[.antigravity] = 0
        saveAccountSlots()
        rebuildFromLastScan()
    }

    @discardableResult
    func addNewAccountAndActivate(named customName: String? = nil) -> AntigravityAccountSlot {
        let now = Date()
        if let oldIdx = accounts.firstIndex(where: { $0.id == activeAccountID }) {
            if let lastOpen = accounts[oldIdx].intervals.indices.last(where: { accounts[oldIdx].intervals[$0].end == nil }) {
                accounts[oldIdx].intervals[lastOpen].end = now
            }
        }

        let trimmed = customName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let nextIndex = accounts.count + 1
        let name = trimmed.isEmpty ? tr("Compte %1$@", nextIndex) : trimmed
        let newSlot = AntigravityAccountSlot(
            id: UUID(),
            name: name,
            intervals: [AntigravityAccountInterval(start: now, end: nil)]
        )
        accounts.append(newSlot)
        activeAccountID = newSlot.id
        lastAlertLevel[.antigravity] = 0
        saveAccountSlots()
        rebuildFromLastScan()
        return newSlot
    }

    func resetActiveAccountToZero() {
        guard let idx = accounts.firstIndex(where: { $0.id == activeAccountID }) else { return }
        let now = Date()
        accounts[idx].intervals = [AntigravityAccountInterval(start: now, end: nil)]
        lastAlertLevel[.antigravity] = 0
        saveAccountSlots()
        rebuildFromLastScan()
    }

    func restoreFullHistoryForActiveAccount() {
        guard let idx = accounts.firstIndex(where: { $0.id == activeAccountID }) else { return }
        accounts[idx].intervals = [AntigravityAccountInterval(start: .distantPast, end: nil)]
        lastAlertLevel[.antigravity] = 0
        saveAccountSlots()
        rebuildFromLastScan()
    }

    func renameAccount(_ id: UUID, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[idx].name = trimmed
        saveAccountSlots()
        rebuildFromLastScan()
    }

    func deleteAccount(_ id: UUID) {
        guard accounts.count > 1, let idx = accounts.firstIndex(where: { $0.id == id }) else { return }
        let wasActive = (id == activeAccountID)
        accounts.remove(at: idx)
        if wasActive {
            activeAccountID = accounts[0].id
            let now = Date()
            if !accounts[0].intervals.contains(where: { $0.end == nil }) {
                accounts[0].intervals.append(AntigravityAccountInterval(start: now, end: nil))
            }
        }
        saveAccountSlots()
        rebuildFromLastScan()
    }

    // MARK: - Automatic AI App / Tab / CLI Context Detection

    private func syncFrontmostApp(_ app: NSRunningApplication?) {
        guard let app else { return }
        // Keep Mark itself transparent so opening/hovering Notch reflects the user's workspace app.
        if app.bundleIdentifier == Bundle.main.bundleIdentifier { return }
        frontmostBundleID = app.bundleIdentifier ?? ""
        frontmostAppName = app.localizedName ?? ""
        frontmostPID = app.processIdentifier
        evaluateAIPageContext()
    }

    var isAntigravityFrontmost: Bool {
        frontmostProvider == .antigravity
    }

    var frontmostProvider: AIProviderID? {
        activeAIProvider
    }

    private func evaluateAIPageContext() {
        let bid = frontmostBundleID
        let pid = frontmostPID

        // 1. Direct native AI desktop apps & IDEs
        if let direct = resolveNativeBundleProvider(bundleID: bid) {
            if Self.isEditorWithTitleInspection(bid) && pid > 0 {
                inspectTitleForContext(pid: pid, fallbackProvider: direct, fallbackLabel: direct.displayName)
                return
            }
            applyAIContext(active: true, provider: direct, label: frontmostAppName.isEmpty ? direct.displayName : frontmostAppName)
            return
        }

        // 2. Terminal apps -> inspect window title for `claude`, `codex`, `gemini`, `agy`, or live CLI session
        if Self.terminalBundles.contains(bid) {
            let recentCLI = mostActiveTerminalCLIProvider()
            if pid > 0 {
                inspectTitleForContext(
                    pid: pid,
                    fallbackProvider: recentCLI,
                    fallbackLabel: recentCLI?.displayName ?? "Terminal"
                )
                return
            }
            if let recentCLI {
                applyAIContext(active: true, provider: recentCLI, label: recentCLI.displayName)
                return
            }
        }

        // 3. Web browsers -> map tab title (`Claude`, `ChatGPT`, `Gemini`, `AI Studio`, `Cursor`, `Copilot`, `Antigravity`...)
        if Self.browserBundleIDs.contains(bid), pid > 0 {
            let liveFallback = liveBackgroundProvider()
            inspectTitleForContext(
                pid: pid,
                fallbackProvider: liveFallback,
                fallbackLabel: liveFallback?.displayName ?? ""
            )
            return
        }

        // 4. Perplexity native Mac app or other known AI web wrappers -> treat as AI page
        if bid == "ai.perplexity.mac" {
            let fallback = preferredPrimaryProvider()
            applyAIContext(active: true, provider: fallback, label: "Perplexity")
            return
        }

        // 5. Non-AI app frontmost -> keep live background AI session visible while `.working` / `.waiting`
        if let live = liveBackgroundProvider() {
            applyAIContext(active: true, provider: live, label: "Session \(live.shortName)")
            return
        }

        applyAIContext(active: false, provider: nil, label: "")
    }

    private func inspectTitleForContext(
        pid: pid_t,
        fallbackProvider: AIProviderID?,
        fallbackLabel: String
    ) {
        Task { @MainActor [weak self] in
            let windowTitle = await Task.detached(priority: .utility) {
                Self.readFrontWindowTitle(for: pid) ?? ""
            }.value
            guard let self, self.frontmostPID == pid else { return }

            if let matched = self.matchAIProvider(fromWindowTitle: windowTitle) {
                self.applyAIContext(active: true, provider: matched, label: windowTitle.isEmpty ? matched.displayName : windowTitle)
                return
            }
            if let live = self.liveBackgroundProvider() {
                self.applyAIContext(active: true, provider: live, label: fallbackLabel.isEmpty ? live.displayName : fallbackLabel)
                return
            }
            if let fallbackProvider {
                self.applyAIContext(active: true, provider: fallbackProvider, label: fallbackLabel)
            } else {
                self.applyAIContext(active: false, provider: nil, label: "")
            }
        }
    }

    private func resolveNativeBundleProvider(bundleID: String) -> AIProviderID? {
        let lower = bundleID.lowercased()
        if lower.contains("antigravity") || AIProviderID.antigravity.appBundleIDs.contains(bundleID) {
            return .antigravity
        }
        if AIProviderID.claude.appBundleIDs.contains(bundleID) {
            return .claude
        }
        if AIProviderID.codex.appBundleIDs.contains(bundleID) {
            return .codex
        }
        if AIProviderID.cursor.appBundleIDs.contains(bundleID) {
            return .cursor
        }
        if AIProviderID.ollama.appBundleIDs.contains(bundleID) {
            return .ollama
        }
        if AIProviderID.copilot.appBundleIDs.contains(bundleID) {
            // In VS Code: prefer live/recent Claude Code or Codex hook if active, else Copilot if installed.
            if let live = liveBackgroundProvider(), live == .claude || live == .codex {
                return live
            }
            if snapshots[.copilot]?.installed == true || snapshots[.copilot]?.hasActivity == true {
                return .copilot
            }
            return .claude
        }
        return nil
    }

    private static func isEditorWithTitleInspection(_ bundleID: String) -> Bool {
        AIProviderID.copilot.appBundleIDs.contains(bundleID)
    }

    private func mostActiveTerminalCLIProvider() -> AIProviderID? {
        let cliOrder: [AIProviderID] = [.claude, .codex, .geminiCLI, .antigravity]
        if let live = cliOrder.first(where: { snapshots[$0]?.sessionState.isLive == true }) {
            return live
        }
        let cutoff = Date().addingTimeInterval(-900)
        return cliOrder
            .compactMap { snapshots[$0] }
            .filter { $0.updatedAt >= cutoff && ($0.hasActivity || $0.sessionState != .idle) }
            .sorted { $0.updatedAt > $1.updatedAt }
            .first?.id
    }

    private func liveBackgroundProvider() -> AIProviderID? {
        let priority: [AIProviderID] = [.claude, .codex, .antigravity, .cursor, .geminiCLI, .ollama, .copilot]
        // Prefer waiting (needs user approval) first, then actively working
        if let waiting = priority.first(where: { snapshots[$0]?.sessionState == .waiting }) {
            return waiting
        }
        return priority.first(where: { snapshots[$0]?.sessionState == .working })
    }

    private func preferredPrimaryProvider() -> AIProviderID {
        if let pinned = selectedCompactProvider,
           let s = snapshots[pinned], (s.installed || s.hasActivity) {
            return pinned
        }
        if let live = liveBackgroundProvider() { return live }
        let priority: [AIProviderID] = [.antigravity, .claude, .codex, .cursor, .geminiCLI, .copilot, .ollama]
        if let mostRecent = priority.compactMap({ snapshots[$0] })
            .filter({ $0.hasActivity })
            .sorted(by: { $0.updatedAt > $1.updatedAt })
            .first {
            return mostRecent.id
        }
        return priority.first(where: { snapshots[$0]?.installed == true }) ?? .antigravity
    }

    private func applyAIContext(active: Bool, provider: AIProviderID?, label: String) {
        if isAIPageActive != active { isAIPageActive = active }
        if activeAIProvider != provider { activeAIProvider = provider }
        if activeAIContextLabel != label { activeAIContextLabel = label }
    }

    private func notifyCompletionIfNeeded() {
        // Also the agents that are not linked to Nook: their files say that they work.
        if [.claude, .codex, .geminiCLI, .antigravity].contains(where: { snapshots[$0]?.sessionState.isLive == true }) {
            LiveCodeFeed.shared.noteActivity()
        }
        for (id, snap) in snapshots where isProviderVisible(id) {
            let prev = previousLiveStates[id]
            let now = snap.sessionState
            previousLiveStates[id] = now
            // The others only say that their app is in front or that a model is loaded, not that they work.
            guard let prev, [.claude, .codex, .geminiCLI, .antigravity].contains(id) else { continue }
            if prev.isLive && !now.isLive {
                AgentAlerts.shared.post(.finished, provider: id, detail: snap.activeSessionTitle ?? "")
            } else if prev == .working && now == .waiting {
                AgentAlerts.shared.post(.question, provider: id, detail: snap.activeSessionTitle ?? "")
            }
        }
    }

    func pulse(_ id: AIProviderID) {
        lastCompletedProvider = id
        completionPulseCounter += 1
    }

    private func matchAIProvider(fromWindowTitle title: String) -> AIProviderID? {
        let lower = title.lowercased()
        guard !lower.isEmpty else { return nil }
        if lower.contains("claude") { return .claude }
        if lower.contains("chatgpt") || lower.contains("codex") || lower.contains("openai") { return .codex }
        if lower.contains("antigravity") || lower.contains("agy") { return .antigravity }
        if lower.contains("cursor") || lower.contains("windsurf") { return .cursor }
        if lower.contains("copilot") { return .copilot }
        if lower.contains("gemini") || lower.contains("aistudio") || lower.contains("google ai studio") { return .geminiCLI }
        if lower.contains("ollama") || lower.contains("lm studio") { return .ollama }
        let genericAIPortals = ["perplexity", "deepseek", "grok", "le chat", "mistral", "poe.com"]
        if genericAIPortals.contains(where: { lower.contains($0) }) {
            return preferredPrimaryProvider()
        }
        return nil
    }

    nonisolated private static func readFrontWindowTitle(for pid: pid_t) -> String? {
        if AXIsProcessTrusted() {
            let axApp = AXUIElementCreateApplication(pid)
            var winRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
               let winRef {
                var titleRef: CFTypeRef?
                let axWin = winRef as! AXUIElement
                if AXUIElementCopyAttributeValue(axWin, kAXTitleAttribute as CFString, &titleRef) == .success,
                   let title = titleRef as? String, !title.isEmpty {
                    return title
                }
            }
        }
        // 2. Fallback only when Screen Capture permission is already granted (avoids unprompted TCC queries)
        guard CGPreflightScreenCaptureAccess(),
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for info in list {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let name = info[kCGWindowName as String] as? String,
                  !name.isEmpty else { continue }
            return name
        }
        return nil
    }

    var compactActiveSnapshot: AIProviderSnapshot? {
        switch compactDisplayMode {
        case .never:
            return nil
        case .smartByActiveApp:
            guard isAIPageActive else { return nil }
            let target = activeAIProvider ?? liveBackgroundProvider() ?? preferredPrimaryProvider()
            return snapshots[target]
        case .alwaysPrimary:
            let target = activeAIProvider ?? preferredPrimaryProvider()
            guard let snap = snapshots[target], snap.installed || snap.hasActivity || isAIPageActive else {
                return nil
            }
            return snap
        }
    }

    var expandedHeaderSnapshot: AIProviderSnapshot? {
        nil // Closed notch owns AI quota display per user preference.
    }

    var orderedHubSnapshots: [AIProviderSnapshot] {
        AIProviderID.allCases
            .compactMap { snapshots[$0] }
            .sorted { lhs, rhs in
                if lhs.sessionState.isLive != rhs.sessionState.isLive { return lhs.sessionState.isLive }
                if lhs.id == activeAIProvider && rhs.id != activeAIProvider { return true }
                if rhs.id == activeAIProvider && lhs.id != activeAIProvider { return false }
                if lhs.hasActivity != rhs.hasActivity { return lhs.hasActivity }
                if lhs.installed != rhs.installed { return lhs.installed }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    // MARK: - Refresh Orchestration

    /// Agents report several events a second: one rebuild covers those that arrive together.
    private func scheduleRebuild() {
        guard rebuildTask == nil else { return }
        rebuildTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self else { return }
            rebuildTask = nil
            if let lastScan { buildSnapshots(from: lastScan) }
        }
    }

    /// For a change of account: the totals themselves are different.
    private func rebuildFromLastScan() {
        guard let lastScan else { return }
        aggregateCache.removeAll()
        buildSnapshots(from: lastScan)
    }

    func refreshNow() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer {
            notifyCompletionIfNeeded()
            isRefreshing = false
        }

        let lmsURL = AppState.shared.lmstudioServerURL
        let scan = await scanner.scanAll(lmStudioURL: lmsURL)
        lastScan = scan
        lastScanCompletedAt = Date()
        aggregateCache.removeAll()
        buildSnapshots(from: scan)
        checkUsageResets()

        // Starts a `codex` process: at most once a minute, only when signed in and not answered directly.
        if scan.codexSignedIn, scan.codexQuota == nil { AppState.shared.refreshCodexPlanUsage() }
    }

    // MARK: - Unified Rolling Window Aggregation & Provider Snapshots

    private struct WindowAggregate {
        var promptsToday = 0
        var prompts5h = 0
        var turns5h = 0
        var turns7d = 0
        var weighted5h = 0
        var weighted7d = 0
        var oldest5h: Date? = nil
        var oldest7d: Date? = nil
        var tok24 = 0
        var tok7 = 0
        var tok30 = 0
        var cost24 = 0.0
        var cost7 = 0.0
        var cost30 = 0.0
    }

    private struct ModelAcc {
        var provider: AIProviderID
        var model: String
        var req = 0
        var inp = 0
        var out = 0
        var cache = 0
        var cost = 0.0
    }

    private struct ProviderTotals {
        var window = WindowAggregate()
        var acc24: [String: ModelAcc] = [:]
        var acc7: [String: ModelAcc] = [:]
        var acc30: [String: ModelAcc] = [:]
    }

    private func aggregateEvents(
        provider: AIProviderID,
        events: [ParsedUsageEvent],
        now: Date,
        dayStart: Date,
        cut5h: Date,
        cut24h: Date,
        cut7d: Date,
        cut30d: Date,
        acc24: inout [String: ModelAcc],
        acc7: inout [String: ModelAcc],
        acc30: inout [String: ModelAcc]
    ) -> WindowAggregate {
        // Model keys start with the provider, so merging never mixes two of them.
        if let totals = aggregateCache[provider] {
            acc24.merge(totals.acc24) { $1 }
            acc7.merge(totals.acc7) { $1 }
            acc30.merge(totals.acc30) { $1 }
            return totals.window
        }
        var totals = ProviderTotals()
        var agg = WindowAggregate()
        var ratesByModel: [String: AICostPricing.Rates] = [:]

        for ev in events {
            if ev.isPrompt {
                if ev.timestamp >= dayStart { agg.promptsToday += 1 }
                if ev.timestamp >= cut5h { agg.prompts5h += 1 }
            }
            guard ev.isModelTurn else { continue }

            // Output-heavy token weighting across rolling 5h & 7d buckets
            let weighted = ev.outputTokens
                + (ev.inputTokens / 80)
                + (ev.cacheReadTokens / 320)
                + (ev.cacheWriteTokens / 40)

            if ev.timestamp >= cut5h {
                agg.turns5h += 1
                agg.weighted5h += weighted
                if agg.oldest5h == nil || ev.timestamp < agg.oldest5h! { agg.oldest5h = ev.timestamp }
            }
            if ev.timestamp >= cut7d {
                agg.turns7d += 1
                agg.weighted7d += weighted
                if agg.oldest7d == nil || ev.timestamp < agg.oldest7d! { agg.oldest7d = ev.timestamp }
            }

            let tok = ev.inputTokens + ev.outputTokens + ev.cacheReadTokens + ev.cacheWriteTokens
            let rates = ratesByModel[ev.model] ?? AICostPricing.rates(for: ev.model)
            ratesByModel[ev.model] = rates
            let cost = rates.costUSD(
                input: ev.inputTokens,
                output: ev.outputTokens,
                cacheRead: ev.cacheReadTokens,
                cacheWrite: ev.cacheWriteTokens
            )
            let countModel = !ev.model.isEmpty && tok > 0
            let key = "\(provider.rawValue)|\(ev.model)"

            func bump(_ dict: inout [String: ModelAcc]) {
                var a = dict[key] ?? ModelAcc(provider: provider, model: ev.model)
                a.req += 1; a.inp += ev.inputTokens; a.out += ev.outputTokens
                a.cache += ev.cacheReadTokens + ev.cacheWriteTokens; a.cost += cost
                dict[key] = a
            }

            if ev.timestamp >= cut24h {
                agg.tok24 += tok; agg.cost24 += cost
                if countModel { bump(&totals.acc24) }
            }
            if ev.timestamp >= cut7d {
                agg.tok7 += tok; agg.cost7 += cost
                if countModel { bump(&totals.acc7) }
            }
            if ev.timestamp >= cut30d {
                agg.tok30 += tok; agg.cost30 += cost
                if countModel { bump(&totals.acc30) }
            }
        }
        totals.window = agg
        aggregateCache[provider] = totals
        acc24.merge(totals.acc24) { $1 }
        acc7.merge(totals.acc7) { $1 }
        acc30.merge(totals.acc30) { $1 }
        return agg
    }

    private func buildSnapshots(from scan: MultiProviderScanOutput) {
        let now = Date()
        let dayStart = Calendar.current.startOfDay(for: now)
        let cut5h = now.addingTimeInterval(-5 * 3600)
        let cut24h = now.addingTimeInterval(-86_400)
        let cut7d = now.addingTimeInterval(-7 * 86_400)
        let cut30d = now.addingTimeInterval(-30 * 86_400)

        var acc24: [String: ModelAcc] = [:]
        var acc7: [String: ModelAcc] = [:]
        var acc30: [String: ModelAcc] = [:]

        // 1. Antigravity (`agy usage` figures only; local logs give tokens, never a quota)
        let agySnap = buildAntigravitySnapshot(
            scan: scan, now: now, dayStart: dayStart, cut5h: cut5h, cut24h: cut24h, cut7d: cut7d, cut30d: cut30d,
            acc24: &acc24, acc7: &acc7, acc30: &acc30
        )
        snapshots[.antigravity] = agySnap
        antigravitySnapshot = agySnap
        checkThresholdAlert(snapshot: agySnap)

        // 2. Claude (status line live > Desktop plan-usage-history, only while still current)
        let claudeSnap = buildClaudeSnapshot(
            scan: scan, now: now, dayStart: dayStart, cut5h: cut5h, cut24h: cut24h, cut7d: cut7d, cut30d: cut30d,
            acc24: &acc24, acc7: &acc7, acc30: &acc30
        )
        snapshots[.claude] = claudeSnap
        if claudeSnap.source != .localLogs { checkThresholdAlert(snapshot: claudeSnap) }

        // 3. Codex (codex app-server live > .codex/sessions rate_limits of a window still open)
        let codexSnap = buildCodexSnapshot(
            scan: scan, now: now, dayStart: dayStart, cut5h: cut5h, cut24h: cut24h, cut7d: cut7d, cut30d: cut30d,
            acc24: &acc24, acc7: &acc7, acc30: &acc30
        )
        snapshots[.codex] = codexSnap
        checkThresholdAlert(snapshot: codexSnap)

        // 4. Cursor
        let cursorSnap = buildCursorSnapshot(scan: scan, now: now, dayStart: dayStart)
        snapshots[.cursor] = cursorSnap

        // 5. GitHub Copilot
        let copilotSnap = buildCopilotSnapshot(scan: scan, now: now, dayStart: dayStart)
        snapshots[.copilot] = copilotSnap

        // 6. Gemini CLI
        let gemSnap = buildGeminiSnapshot(
            scan: scan, now: now, dayStart: dayStart, cut5h: cut5h, cut24h: cut24h, cut7d: cut7d, cut30d: cut30d,
            acc24: &acc24, acc7: &acc7, acc30: &acc30
        )
        snapshots[.geminiCLI] = gemSnap

        // 7. Local AI (Ollama / LM Studio)
        snapshots[.ollama] = buildOllamaSnapshot(scan: scan, now: now)

        func toStats(_ dict: [String: ModelAcc]) -> [AIModelUsageStat] {
            dict.values.map {
                AIModelUsageStat(
                    provider: $0.provider,
                    model: $0.model,
                    requests: $0.req,
                    inputTokens: $0.inp,
                    outputTokens: $0.out,
                    cacheTokens: $0.cache,
                    estimatedCostUSD: $0.cost
                )
            }
            .sorted { $0.estimatedCostUSD > $1.estimatedCostUSD }
        }

        modelStats24h = toStats(acc24)
        modelStats7d = toStats(acc7)
        modelStats30d = toStats(acc30)

        evaluateAIPageContext()
    }

    private static var antigravityNote: String { tr("Ouvre Antigravity pour lire son quota") }
    private static var claudeNote: String { tr("Pas de quota de moins de 30 min. Ouvre « Utilisation » dans l’app Claude pour l’actualiser") }

    /// "5 h : 49% · 7 j : 8%", or the reason when nothing reliable is known.
    private static func quotaSubtitle(_ f5h: Double?, _ f7d: Double?, prefix: String?, note: String) -> String {
        guard f5h != nil || f7d != nil else { return note }
        func text(_ f: Double?) -> String { f.map { "\(Int(($0 * 100).rounded()))%" } ?? "!" }
        return (prefix.map { "\($0) · " } ?? "") + "5 h : \(text(f5h)) · 7 j : \(text(f7d))"
    }

    /// " · il y a 6 min" for a figure that is no longer fresh.
    private static func ageSuffix(_ date: Date, now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        return minutes < 2 ? "" : tr(" · il y a %1$@ min", minutes)
    }

    private func buildAntigravitySnapshot(
        scan: MultiProviderScanOutput,
        now: Date, dayStart: Date, cut5h: Date, cut24h: Date, cut7d: Date, cut30d: Date,
        acc24: inout [String: ModelAcc], acc7: inout [String: ModelAcc], acc30: inout [String: ModelAcc]
    ) -> AIProviderSnapshot {
        let slot = activeAccount
        let scopedEvents = scan.antigravityEvents.filter { ev in
            slot.intervals.contains { $0.contains(ev.timestamp) }
        }

        let latestQuotaError5h = scopedEvents
            .filter { $0.isQuotaError && $0.timestamp >= cut5h }
            .map(\.timestamp)
            .max()

        // A quota error stands until a later request succeeds.
        let recovered = latestQuotaError5h.map { errAt in
            scopedEvents.contains {
                $0.isModelTurn && ($0.outputTokens > 0 || $0.inputTokens > 0) && $0.timestamp > errAt.addingTimeInterval(2)
            }
        } ?? false
        let activeQuotaBlocked = latestQuotaError5h != nil && !recovered

        let agg = aggregateEvents(
            provider: .antigravity, events: scopedEvents,
            now: now, dayStart: dayStart, cut5h: cut5h, cut24h: cut24h, cut7d: cut7d, cut30d: cut30d,
            acc24: &acc24, acc7: &acc7, acc30: &acc30
        )

        var frac5h: Double? = nil
        var frac7d: Double? = nil
        var source: AIUsageSource = .localLogs
        var accountLabel = slot.name
        var reset5h: Date? = nil
        var reset7d: Date? = nil

        if let cli = scan.agyCLIUsage {
            source = .liveCLI
            if let cliName = cli.accountName, !cliName.isEmpty { accountLabel = cliName }
            frac5h = cli.fiveHourFraction
            frac7d = cli.sevenDayFraction
            reset5h = cli.reset5hDate
            reset7d = cli.reset7dDate
        }
        if let quota = scan.antigravityQuota?.current(at: now) {
            source = quota.source
            frac5h = quota.fiveHour.map { $0.usedPct / 100 }
            frac7d = quota.sevenDay.map { $0.usedPct / 100 }
            reset5h = quota.fiveHour?.resetsAt
            reset7d = quota.sevenDay?.resetsAt
        }

        let domIs5h = (frac5h ?? -1) >= (frac7d ?? -1)
        let primaryFrac = max(frac5h ?? 0, frac7d ?? 0)
        let primaryReset = domIs5h ? reset5h : reset7d
        let winDur: TimeInterval = domIs5h ? 5 * 3600 : 7 * 86_400

        let hookPending = activeTaskState(matching: .antigravity) == .waiting
            || (frontmostBundleID == "com.google.antigravity" && AppState.shared.pendingApproval != nil)
        let agyState = hookPending ? .waiting : (activeTaskState(matching: .antigravity) ?? scan.antigravityState)
        let hasActivity = source == .liveCLI || agg.turns5h > 0 || agg.turns7d > 0 || agg.tok30 > 0 || agyState.isLive || activeQuotaBlocked

        return AIProviderSnapshot(
            id: .antigravity,
            installed: scan.antigravityInstalled,
            hasActivity: hasActivity,
            sessionState: agyState,
            activeSessionTitle: scan.antigravityLatestTitle,
            source: source,
            accountLabel: accountLabel,
            planName: nil,
            didAutoDetectRecovery: recovered,
            quotaErrorDetected: activeQuotaBlocked,
            fiveHourFraction: frac5h,
            sevenDayFraction: frac7d,
            quotaNote: frac5h == nil && frac7d == nil ? Self.antigravityNote : nil,
            dominantWindowLabel: domIs5h ? "5 h" : tr("7 j"),
            resetDate: primaryReset,
            reset5hDate: reset5h,
            reset7dDate: reset7d,
            resetLabel: AICostPricing.formatCountdown(until: primaryReset, now: now),
            paceLabel: frac5h == nil && frac7d == nil ? nil : AICostPricing.formatPace(fraction: primaryFrac, resetsAt: primaryReset, windowDuration: winDur, now: now),
            detailSubtitle: Self.quotaSubtitle(frac5h, frac7d, prefix: accountLabel, note: Self.antigravityNote),
            promptsToday: agg.promptsToday,
            prompts5h: agg.prompts5h,
            turns5h: agg.turns5h,
            turns7d: agg.turns7d,
            weightedTokens5h: agg.weighted5h,
            weightedTokens7d: agg.weighted7d,
            tokens24h: agg.tok24,
            tokens7d: agg.tok7,
            tokens30d: agg.tok30,
            cost24hUSD: agg.cost24,
            cost7dUSD: agg.cost7,
            cost30dUSD: agg.cost30,
            localLoadedModels: [],
            updatedAt: scan.antigravityLatestModified ?? .distantPast
        )
    }

    private func buildClaudeSnapshot(
        scan: MultiProviderScanOutput,
        now: Date, dayStart: Date, cut5h: Date, cut24h: Date, cut7d: Date, cut30d: Date,
        acc24: inout [String: ModelAcc], acc7: inout [String: ModelAcc], acc30: inout [String: ModelAcc]
    ) -> AIProviderSnapshot {
        let agg = aggregateEvents(
            provider: .claude, events: scan.claudeEvents,
            now: now, dayStart: dayStart, cut5h: cut5h, cut24h: cut24h, cut7d: cut7d, cut30d: cut30d,
            acc24: &acc24, acc7: &acc7, acc30: &acc30
        )

        // A reading only counts while it is current: its window is still open, and Claude has not
        // answered anything since (beyond a short grace). Anything else is unknown, never guessed.
        let lastTurn = scan.claudeEvents.lazy.filter(\.isModelTurn).map(\.timestamp).max()
        func isCurrent(_ readAt: Date?) -> Bool {
            guard let readAt else { return false }
            return lastTurn.map { $0 <= readAt.addingTimeInterval(120) } ?? true
        }
        let hookUsage = AppState.shared.demoPlanUsageOverride ?? AppState.shared.claudePlanUsage
        let hookCurrent = AppState.shared.demoPlanUsageOverride != nil || isCurrent(hookUsage?.updatedAt)
        func hookPct(_ window: PlanWindow?) -> Double? {
            guard hookCurrent, let window, window.resetsAt > now else { return nil }
            return window.usedPct
        }
        let hook5h = hookPct(hookUsage?.fiveHour)
        let hook7d = hookPct(hookUsage?.sevenDay)
        // Claude Desktop's file has no reset time: past an hour it may describe a finished window.
        let desktopCurrent = isCurrent(scan.claudeDesktopAt)
            && (scan.claudeDesktopAt.map { now.timeIntervalSince($0) < 3600 } ?? false)

        let hookKnown = hook5h != nil || hook7d != nil
        // The most recent of the two answers wins: the status line or the app's and account's figures.
        let quota = scan.claudeQuota?.current(at: now).flatMap {
            hookKnown && (hookUsage?.updatedAt ?? .distantPast) > $0.capturedAt ? nil : $0
        }
        let p5hOfficial = quota != nil ? quota?.fiveHour?.usedPct : hook5h ?? (desktopCurrent ? scan.claudeDesktop5hPct : nil)
        let p7dOfficial = quota != nil ? quota?.sevenDay?.usedPct : hook7d ?? (desktopCurrent ? scan.claudeDesktop7dPct : nil)
        let frac5h = p5hOfficial.map { min(1.0, max(0.0, $0 / 100.0)) }
        let frac7d = p7dOfficial.map { min(1.0, max(0.0, $0 / 100.0)) }

        let source: AIUsageSource = {
            if let quota { return quota.source }
            if hookKnown { return .liveHook }
            return p5hOfficial != nil || p7dOfficial != nil ? .desktopHistory : .localLogs
        }()

        let reset5h = quota != nil ? quota?.fiveHour?.resetsAt : hook5h != nil ? hookUsage?.fiveHour?.resetsAt : nil
        let reset7d = quota != nil ? quota?.sevenDay?.resetsAt : hook7d != nil ? hookUsage?.sevenDay?.resetsAt : nil
        let domIs5h = (frac5h ?? -1) >= (frac7d ?? -1)
        let primaryFrac = max(frac5h ?? 0, frac7d ?? 0)
        let primaryReset = domIs5h ? reset5h : reset7d
        let winDur: TimeInterval = domIs5h ? 5 * 3600 : 7 * 86_400

        let quotaErr5h = scan.claudeEvents.contains { $0.isQuotaError && $0.timestamp >= cut5h }
        let claudeHookState = activeTaskState(matching: .claude)
        let claudeRecentFile = scan.claudeLatestModified.map { now.timeIntervalSince($0) < 35 } ?? false
        let claudeState: AISessionState = {
            if let s = claudeHookState { return s }
            if claudeRecentFile { return .working }
            if scan.claudeLatestModified.map({ now.timeIntervalSince($0) < 120 }) ?? false {
                return .completedRecently
            }
            return .idle
        }()

        let subtitle = scan.claudeInstalled || source != .localLogs
            ? Self.quotaSubtitle(frac5h, frac7d, prefix: source == .localLogs ? nil : source.label, note: Self.claudeNote)
                + (quota.map { Self.ageSuffix($0.capturedAt, now: now) } ?? "")
            : tr("Non détecté")

        return AIProviderSnapshot(
            id: .claude,
            installed: scan.claudeInstalled || p5hOfficial != nil || p7dOfficial != nil,
            hasActivity: p5hOfficial != nil || p7dOfficial != nil || agg.turns7d > 0 || agg.tok30 > 0 || claudeState.isLive,
            sessionState: claudeState,
            activeSessionTitle: AppState.shared.focusTask.flatMap { taskProvider(for: $0) == .claude ? $0.name : nil },
            source: source,
            accountLabel: source == .liveHook ? "Claude Code" : "Claude",
            planName: source == .liveHook ? "StatusLine" : nil,
            didAutoDetectRecovery: false,
            quotaErrorDetected: quotaErr5h || primaryFrac >= 0.999,
            fiveHourFraction: frac5h,
            sevenDayFraction: frac7d,
            quotaNote: frac5h == nil && frac7d == nil ? Self.claudeNote : nil,
            dominantWindowLabel: domIs5h ? "5 h" : tr("7 j"),
            resetDate: primaryReset,
            reset5hDate: reset5h,
            reset7dDate: reset7d,
            resetLabel: AICostPricing.formatCountdown(until: primaryReset, now: now),
            paceLabel: frac5h == nil && frac7d == nil ? nil : AICostPricing.formatPace(fraction: primaryFrac, resetsAt: primaryReset, windowDuration: winDur, now: now),
            detailSubtitle: subtitle,
            promptsToday: agg.promptsToday,
            prompts5h: agg.prompts5h,
            turns5h: agg.turns5h,
            turns7d: agg.turns7d,
            weightedTokens5h: agg.weighted5h,
            weightedTokens7d: agg.weighted7d,
            tokens24h: agg.tok24,
            tokens7d: agg.tok7,
            tokens30d: agg.tok30,
            cost24hUSD: agg.cost24,
            cost7dUSD: agg.cost7,
            cost30dUSD: agg.cost30,
            localLoadedModels: [],
            updatedAt: [scan.claudeLatestModified, hookUsage?.updatedAt, scan.claudeDesktopAt].compactMap { $0 }.max() ?? .distantPast
        )
    }

    private func buildCodexSnapshot(
        scan: MultiProviderScanOutput,
        now: Date, dayStart: Date, cut5h: Date, cut24h: Date, cut7d: Date, cut30d: Date,
        acc24: inout [String: ModelAcc], acc7: inout [String: ModelAcc], acc30: inout [String: ModelAcc]
    ) -> AIProviderSnapshot {
        let agg = aggregateEvents(
            provider: .codex, events: scan.codexEvents,
            now: now, dayStart: dayStart, cut5h: cut5h, cut24h: cut24h, cut7d: cut7d, cut30d: cut30d,
            acc24: &acc24, acc7: &acc7, acc30: &acc30
        )

        let liveCodex = scan.codexQuota?.current(at: now).map {
            CodexPlanUsage(fiveHour: $0.fiveHour, sevenDay: $0.sevenDay, planType: $0.plan, updatedAt: $0.capturedAt)
        } ?? AppState.shared.codexPlanUsage
        func pct(_ live: PlanWindow?, _ logged: Double?, _ loggedReset: Date?) -> (value: Double, reset: Date)? {
            if let live, live.resetsAt > now { return (live.usedPct, live.resetsAt) }
            if let logged, let loggedReset, loggedReset > now { return (logged, loggedReset) }
            return nil
        }
        // A sign-out or a failing read must not leave an old figure on screen.
        let freshCodex = liveCodex.flatMap { now.timeIntervalSince($0.updatedAt) < 600 ? $0 : nil }
        let w5h = pct(freshCodex?.fiveHour, scan.codexLatestRatePrimaryPct, scan.codexLatestRatePrimaryReset)
        let w7d = pct(freshCodex?.sevenDay, scan.codexLatestRateSecondaryPct, scan.codexLatestRateSecondaryReset)
        let frac5h = w5h.map { min(1.0, max(0.0, $0.value / 100.0)) }
        let frac7d = w7d.map { min(1.0, max(0.0, $0.value / 100.0)) }
        let reset5h = w5h?.reset
        let reset7d = w7d?.reset

        let source: AIUsageSource = {
            if w5h == nil && w7d == nil { return .localLogs }
            if freshCodex != nil { return scan.codexQuota != nil ? .account : .liveCLI }
            return .desktopHistory
        }()
        let codexNote = scan.codexSignedIn
            ? tr("Codex n’a pas encore donné de quota à jour")
            : tr("Codex non connecté")

        let domIs5h = (frac5h ?? -1) >= (frac7d ?? -1)
        let primaryFrac = max(frac5h ?? 0, frac7d ?? 0)
        let primaryReset = domIs5h ? reset5h : reset7d
        let winDur: TimeInterval = domIs5h ? 5 * 3600 : 7 * 86_400

        let planLabel = (liveCodex?.planType ?? scan.codexPlanType)?.capitalized
        let hookState = activeTaskState(matching: .codex)
        let recentFile = scan.codexLatestModified.map { now.timeIntervalSince($0) < 25 } ?? false
        let codexState: AISessionState = {
            if let s = hookState { return s }
            if recentFile { return .working }
            if scan.codexLatestModified.map({ now.timeIntervalSince($0) < 120 }) ?? false { return .completedRecently }
            return .idle
        }()

        let subtitle = scan.codexInstalled
            ? Self.quotaSubtitle(frac5h, frac7d, prefix: planLabel, note: codexNote)
            : tr("Non installé")

        return AIProviderSnapshot(
            id: .codex,
            installed: scan.codexInstalled || liveCodex != nil,
            hasActivity: liveCodex != nil || agg.tok30 > 0 || codexState.isLive || source != .localLogs,
            sessionState: codexState,
            activeSessionTitle: nil,
            source: source,
            accountLabel: "Codex",
            planName: planLabel,
            didAutoDetectRecovery: false,
            quotaErrorDetected: primaryFrac >= 0.999,
            fiveHourFraction: frac5h,
            sevenDayFraction: frac7d,
            quotaNote: frac5h == nil && frac7d == nil ? codexNote : nil,
            dominantWindowLabel: domIs5h ? "5 h" : tr("7 j"),
            resetDate: primaryReset,
            reset5hDate: reset5h,
            reset7dDate: reset7d,
            resetLabel: AICostPricing.formatCountdown(until: primaryReset, now: now),
            paceLabel: frac5h == nil && frac7d == nil ? nil : AICostPricing.formatPace(fraction: primaryFrac, resetsAt: primaryReset, windowDuration: winDur, now: now),
            detailSubtitle: subtitle,
            promptsToday: agg.promptsToday,
            prompts5h: agg.prompts5h,
            turns5h: agg.turns5h,
            turns7d: agg.turns7d,
            weightedTokens5h: agg.weighted5h,
            weightedTokens7d: agg.weighted7d,
            tokens24h: agg.tok24,
            tokens7d: agg.tok7,
            tokens30d: agg.tok30,
            cost24hUSD: agg.cost24,
            cost7dUSD: agg.cost7,
            cost30dUSD: agg.cost30,
            localLoadedModels: [],
            updatedAt: max(scan.codexLatestModified ?? .distantPast, liveCodex?.updatedAt ?? .distantPast)
        )
    }

    private func buildCursorSnapshot(
        scan: MultiProviderScanOutput,
        now: Date, dayStart: Date
    ) -> AIProviderSnapshot {
        let cursorActive = AIProviderID.cursor.appBundleIDs.contains(frontmostBundleID)
        let cursorHook = activeTaskState(matching: .cursor)
        let cursorState: AISessionState = cursorHook
            ?? (cursorActive ? .working : ((scan.cursorLatestModified.map { now.timeIntervalSince($0) < 120 } ?? false) ? .completedRecently : .idle))
        let planText = scan.cursorPlan.map { "Plan \($0.capitalized) · " } ?? ""

        let quota = scan.cursorQuota?.current(at: now)
        let cycle = quota?.cycle.map { $0.usedPct / 100 }
        let reset = quota?.cycle?.resetsAt

        return AIProviderSnapshot(
            id: .cursor,
            installed: scan.cursorInstalled,
            hasActivity: cycle != nil || cursorActive || scan.cursorTodayCount > 0 || scan.cursor7dCount > 0,
            sessionState: cursorState,
            activeSessionTitle: cursorActive ? tr("Éditeur actif") : nil,
            source: quota?.source ?? .localLogs,
            accountLabel: "Cursor",
            planName: (quota?.plan ?? scan.cursorPlan)?.capitalized,
            didAutoDetectRecovery: false,
            quotaErrorDetected: (cycle ?? 0) >= 0.999,
            fiveHourFraction: nil,
            sevenDayFraction: nil,
            cycleFraction: cycle,
            quotaNote: cycle == nil ? tr("Connecte-toi dans Cursor pour lire son quota") : nil,
            dominantWindowLabel: "Mois",
            resetDate: reset,
            reset5hDate: nil,
            reset7dDate: nil,
            resetLabel: AICostPricing.formatCountdown(until: reset, now: now),
            paceLabel: nil,
            detailSubtitle: scan.cursorInstalled ? "\(cycle.map { "\(tr("Mois")) : \(Int(($0 * 100).rounded()))% · " } ?? "")\(planText)\(scan.cursor5hCount) (5h) · \(scan.cursorTodayCount) \(tr("auj."))" : tr("Non installé"),
            promptsToday: scan.cursorTodayCount,
            prompts5h: scan.cursor5hCount,
            turns5h: scan.cursor5hCount,
            turns7d: scan.cursor7dCount,
            weightedTokens5h: 0,
            weightedTokens7d: 0,
            tokens24h: 0, tokens7d: 0, tokens30d: 0,
            cost24hUSD: 0, cost7dUSD: 0, cost30dUSD: 0,
            localLoadedModels: [],
            updatedAt: cursorActive ? now : (scan.cursorLatestModified ?? .distantPast)
        )
    }

    private func buildCopilotSnapshot(
        scan: MultiProviderScanOutput,
        now: Date, dayStart: Date
    ) -> AIProviderSnapshot {
        let vscodeActive = AIProviderID.copilot.appBundleIDs.contains(frontmostBundleID) && activeAIProvider == .copilot
        return AIProviderSnapshot(
            id: .copilot,
            installed: scan.copilotInstalled,
            hasActivity: vscodeActive || scan.copilotTodayCount > 0 || scan.copilotAccount != nil,
            sessionState: vscodeActive ? .working : .idle,
            activeSessionTitle: scan.copilotAccount.map { "@\($0)" },
            source: .localLogs,
            accountLabel: scan.copilotAccount.map { "@\($0)" } ?? "GitHub Copilot",
            planName: nil,
            didAutoDetectRecovery: false,
            quotaErrorDetected: false,
            fiveHourFraction: nil,
            sevenDayFraction: nil,
            quotaNote: tr("Copilot ne donne pas son quota"),
            dominantWindowLabel: "Quota",
            resetDate: nil,
            reset5hDate: nil,
            reset7dDate: nil,
            resetLabel: nil,
            paceLabel: nil,
            detailSubtitle: scan.copilotAccount != nil
                ? "GitHub @\(scan.copilotAccount!) · \(scan.copilotTodayCount) session(s) CLI"
                : (scan.copilotInstalled ? tr("Extension VS Code prête") : tr("Non configuré")),
            promptsToday: scan.copilotTodayCount,
            prompts5h: scan.copilot5hCount,
            turns5h: scan.copilot5hCount,
            turns7d: scan.copilotTodayCount,
            weightedTokens5h: 0, weightedTokens7d: 0,
            tokens24h: 0, tokens7d: 0, tokens30d: 0,
            cost24hUSD: 0, cost7dUSD: 0, cost30dUSD: 0,
            localLoadedModels: [],
            updatedAt: vscodeActive ? now : (scan.copilotLatestModified ?? .distantPast)
        )
    }

    private func buildGeminiSnapshot(
        scan: MultiProviderScanOutput,
        now: Date, dayStart: Date, cut5h: Date, cut24h: Date, cut7d: Date, cut30d: Date,
        acc24: inout [String: ModelAcc], acc7: inout [String: ModelAcc], acc30: inout [String: ModelAcc]
    ) -> AIProviderSnapshot {
        let agg = aggregateEvents(
            provider: .geminiCLI, events: scan.geminiEvents,
            now: now, dayStart: dayStart, cut5h: cut5h, cut24h: cut24h, cut7d: cut7d, cut30d: cut30d,
            acc24: &acc24, acc7: &acc7, acc30: &acc30
        )

        let hookState = activeTaskState(matching: .geminiCLI)
        let gemState: AISessionState = hookState
            ?? ((scan.geminiLatestModified.map { now.timeIntervalSince($0) < 90 } ?? false) ? .completedRecently : .idle)

        return AIProviderSnapshot(
            id: .geminiCLI,
            installed: scan.geminiInstalled,
            hasActivity: agg.promptsToday > 0 || agg.tok30 > 0 || gemState.isLive,
            sessionState: gemState,
            activeSessionTitle: nil,
            source: .localLogs,
            accountLabel: "Gemini CLI",
            planName: nil,
            didAutoDetectRecovery: false,
            quotaErrorDetected: false,
            fiveHourFraction: nil,
            sevenDayFraction: nil,
            quotaNote: tr("Gemini CLI ne donne pas son quota"),
            dominantWindowLabel: "Quota",
            resetDate: nil,
            reset5hDate: nil,
            reset7dDate: nil,
            resetLabel: nil,
            paceLabel: nil,
            detailSubtitle: agg.tok24 > 0
                ? tr("Aujourd’hui : %1$@ req · 24h : %2$@ tok", agg.promptsToday, AICostPricing.formatTokens(agg.tok24))
                : (scan.geminiInstalled ? tr("Gemini CLI / AI Studio prêt") : tr("Non installé")),
            promptsToday: agg.promptsToday,
            prompts5h: agg.prompts5h,
            turns5h: agg.turns5h,
            turns7d: agg.turns7d,
            weightedTokens5h: agg.weighted5h,
            weightedTokens7d: agg.weighted7d,
            tokens24h: agg.tok24,
            tokens7d: agg.tok7,
            tokens30d: agg.tok30,
            cost24hUSD: agg.cost24,
            cost7dUSD: agg.cost7,
            cost30dUSD: agg.cost30,
            localLoadedModels: [],
            updatedAt: scan.geminiLatestModified ?? .distantPast
        )
    }

    private func buildOllamaSnapshot(scan: MultiProviderScanOutput, now: Date) -> AIProviderSnapshot {
        let hasLoaded = !scan.ollamaLoadedModels.isEmpty
        return AIProviderSnapshot(
            id: .ollama,
            installed: scan.ollamaInstalled,
            hasActivity: hasLoaded || scan.ollamaAllModelsCount > 0,
            sessionState: hasLoaded ? .working : .idle,
            activeSessionTitle: scan.ollamaLoadedModels.first,
            source: .localRuntime,
            accountLabel: "Local VRAM",
            planName: nil,
            didAutoDetectRecovery: false,
            quotaErrorDetected: false,
            fiveHourFraction: scan.ollamaLoadPct,
            sevenDayFraction: scan.ollamaLoadPct,
            quotaNote: scan.ollamaLoadPct == nil ? tr("Mémoire utilisée inconnue") : nil,
            dominantWindowLabel: "VRAM",
            resetDate: nil, reset5hDate: nil, reset7dDate: nil,
            resetLabel: nil, paceLabel: nil,
            detailSubtitle: hasLoaded
                ? tr("Chargé : %1$@", scan.ollamaLoadedModels.joined(separator: ", "))
                : (scan.ollamaInstalled ? tr("%1$@ modèle(s) prêt(s)", scan.ollamaAllModelsCount) : tr("Non démarré")),
            promptsToday: 0, prompts5h: 0, turns5h: 0, turns7d: 0,
            weightedTokens5h: 0, weightedTokens7d: 0,
            tokens24h: 0, tokens7d: 0, tokens30d: 0,
            cost24hUSD: 0, cost7dUSD: 0, cost30dUSD: 0,
            localLoadedModels: scan.ollamaLoadedModels,
            updatedAt: hasLoaded ? now : .distantPast
        )
    }

    private func taskProvider(for task: AgentTask) -> AIProviderID? {
        let id = task.id.lowercased()
        let name = task.name.lowercased()
        if id.contains("codex") || name.contains("codex") { return .codex }
        if id.contains("cursor") || name.contains("cursor") { return .cursor }
        if id.contains("gemini") || name.contains("gemini") { return .geminiCLI }
        if id.contains("antigravity") || task.source == .antigravity { return .antigravity }
        if id == "integration_claude" || task.source == .claudeCode || name.contains("claude") { return .claude }
        return nil
    }

    private func activeTaskState(matching provider: AIProviderID) -> AISessionState? {
        let relevant = AppState.shared.tasks.filter { taskProvider(for: $0) == provider }
        if relevant.contains(where: { $0.state == .approval || $0.state == .question }) {
            return .waiting
        }
        if provider == .claude && (AppState.shared.pendingApproval != nil || AppState.shared.pendingQuestion != nil) {
            return .waiting
        }
        if relevant.contains(where: { $0.state == .working || $0.state == .thinking || $0.state == .searching }) {
            return .working
        }
        if relevant.contains(where: { $0.state == .finished }) {
            return .completedRecently
        }
        return nil
    }

    private func checkUsageResets() {
        guard AppState.shared.demoPlanUsageOverride == nil else { return }
        let now = Date()
        let before = resets
        for id in AIProviderID.allCases where isProviderVisible(id) {
            guard let snap = snapshots[id] else { continue }
            let account = snap.accountLabel + "|" + (snap.planName ?? "")
            var limits: [String] = []
            func check(_ key: String, _ used: Double?, _ date: Date?, _ name: String) {
                if resets.update("\(id.rawValue).\(key)", used: used, resetsAt: date, account: account, now: now) { limits.append(name) }
            }
            check("5h", snap.fiveHourFraction, snap.reset5hDate, tr("Limite de 5 h"))
            check("7d", snap.sevenDayFraction, snap.reset7dDate, tr("Limite de la semaine"))
            check("cycle", snap.cycleFraction, snap.cycleFraction == nil ? nil : snap.resetDate, tr("Limite du mois"))
            guard !limits.isEmpty else { continue }
            pendingResets.append((id, limits))
            ActivityFeedManager.shared.record(
                source: .agent,
                title: tr("Usage de %1$@ réinitialisé", id.displayName),
                message: limits.joined(separator: " · "),
                icon: "arrow.counterclockwise",
                colorHex: id.brandColorHex,
                markUnread: false
            )
        }
        if resets != before, let data = try? JSONEncoder().encode(resets) {
            UserDefaults.standard.set(data, forKey: "nook.usage.resets")
        }
        announcePendingResets()
    }

    /// One after the other, and only while the Mac is in use: a 5 second preview is easy to miss.
    private func announcePendingResets() {
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard !pendingResets.isEmpty, !isAnnouncingResets, idle < 120 else { return }
        isAnnouncingResets = true
        Task { @MainActor in
            while !pendingResets.isEmpty {
                let next = pendingResets.removeFirst()
                AgentAlerts.shared.postReset(next.provider, limits: next.limits)
                try? await Task.sleep(for: .seconds(5.5))
            }
            isAnnouncingResets = false
        }
    }

    private func checkThresholdAlert(snapshot: AIProviderSnapshot) {
        guard alertsEnabled, snapshot.hasActivity, snapshot.isQuotaKnown else { return }
        let pct = Int((snapshot.primaryFraction * 100).rounded())
        let level = pct >= 100 ? 100 : (pct >= 80 ? 80 : 0)
        let key = snapshot.id
        let prev = lastAlertLevel[key] ?? 0
        if level > prev {
            lastAlertLevel[key] = level
            let msg = level >= 100
                ? tr("%1$@ atteint 100 % sur la fenêtre %2$@.", snapshot.id.displayName, snapshot.dominantWindowLabel)
                : tr("%1$@ approche de sa limite %2$@ (%3$@ %).", snapshot.id.displayName, snapshot.dominantWindowLabel, pct)
            ActivityFeedManager.shared.record(
                source: .agent,
                title: "Quota \(snapshot.id.displayName)",
                message: msg,
                icon: "gauge.with.dots.needle.67percent",
                colorHex: snapshot.id.brandColorHex,
                markUnread: false
            )
            SoundEngine.shared.play(level >= 100 ? "error" : "tick")
        } else if level == 0 && prev > 0 {
            lastAlertLevel[key] = 0
        }
    }

    func focusApp(for provider: AIProviderID) {
        for bid in provider.appBundleIDs {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first {
                running.activate()
                return
            }
        }
        for path in provider.applicationPaths where FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
            return
        }
        for bid in Self.terminalBundles {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first {
                running.activate()
                return
            }
        }
    }

    func focusAntigravity() {
        focusApp(for: .antigravity)
    }
}
