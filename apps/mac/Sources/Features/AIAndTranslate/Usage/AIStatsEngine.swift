#if !APPSTORE
import Foundation
import Combine

/// Reads the token counts Claude Code and Codex write on this Mac, for the Hub's "Stats IA" page.
/// Nothing leaves the Mac. Files are read on a background queue, only from the point reached last time,
/// and only while the page asks for it: nothing runs when the page is closed.
@MainActor
final class AIStatsEngine: ObservableObject {
    static let shared = AIStatsEngine()

    enum Provider: Int, CaseIterable, Identifiable, Sendable {
        case claude, codex
        var id: Int { rawValue }
        var name: String { self == .claude ? "Claude Code" : "Codex" }
    }

    struct Day: Identifiable, Sendable {
        let date: Date
        var tokens: [Provider: Int] = [:]
        var cost: Double = 0
        var id: Date { date }
        var total: Int { tokens.values.reduce(0, +) }
    }

    struct ModelRow: Identifiable, Sendable {
        let name: String
        let provider: Provider
        var tokens: Int
        var cost: Double?
        var id: String { "\(provider.rawValue)|\(name)" }
    }

    struct ProjectRow: Identifiable, Sendable {
        let path: String
        var tokens: Int
        var cost: Double
        var sessions: Int
        var id: String { path }
        var name: String { path.isEmpty ? tr("Sans dossier") : (path as NSString).lastPathComponent }
    }

    struct Session: Identifiable, Sendable {
        let id: String
        let provider: Provider
        var cwd: String
        var title: String?
        var start: Date
        var end: Date
        var tokens: Int
        var cost: Double
        var model: String
        var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
        var projectName: String { cwd.isEmpty ? tr("Sans dossier") : (cwd as NSString).lastPathComponent }
    }

    struct Summary: Sendable {
        var days: [Day] = []
        var models: [ModelRow] = []
        var projects: [ProjectRow] = []
        var sessions: [Session] = []
        var tokens = 0
        var cost = 0.0
        /// Input tokens read from the prompt cache, and every input token (cached or not).
        var cacheRead = 0
        var inputAll = 0
        /// Claude tokens from a model whose price Nook doesn't know: their cost isn't counted.
        var uncostedTokens = 0
        /// Tokens per day over the last 26 weeks, for the activity grid.
        var heat: [Date: Int] = [:]
        var cacheShare: Double? { inputAll > 0 ? Double(cacheRead) / Double(inputAll) : nil }
    }

    @Published private(set) var summary = Summary()
    @Published private(set) var isLoading = false
    @Published private(set) var lastRead: Date?
    @Published var periodDays: Int = UserDefaults.standard.object(forKey: "nook.stats.period") as? Int ?? 30 {
        didSet {
            UserDefaults.standard.set(periodDays, forKey: "nook.stats.period")
            recompute()
        }
    }

    private let reader = AIStatsReader()
    private var running = false

    /// Reads what changed since the last time, then rebuilds the numbers. Cheap when nothing changed.
    func refresh() {
        guard !running else { return }
        running = true
        isLoading = summary.days.isEmpty
        let days = periodDays
        Task.detached(priority: .utility) { [reader] in
            let result = reader.scanAndSummarize(periodDays: days)
            await MainActor.run {
                self.summary = result
                self.isLoading = false
                self.running = false
                self.lastRead = Date()
            }
        }
    }

    private func recompute() {
        let days = periodDays
        Task.detached(priority: .userInitiated) { [reader] in
            let result = reader.summarize(periodDays: days)
            await MainActor.run { self.summary = result }
        }
    }
}

// MARK: - Prices

/// Claude API prices in US dollars per million tokens (Anthropic's first-party list).
/// Claude Code on a subscription isn't billed per token: this is what the same use would cost on the API.
enum ClaudeAPIPrices {
    struct Rate { let input, output, cacheRead, cacheWrite5m: Double; var cacheWrite1h: Double { input * 2 } }

    /// Longest names first, so "opus-5-6" wins over "opus-5".
    private static let table: [(String, Rate)] = [
        ("fable-5-2",  Rate(input: 8,    output: 40,  cacheRead: 0.20, cacheWrite5m: 10)),
        ("mythos-5-2", Rate(input: 8,    output: 40,  cacheRead: 0.20, cacheWrite5m: 10)),
        ("fable-5-1",  Rate(input: 10,   output: 50,  cacheRead: 0.25, cacheWrite5m: 12.5)),
        ("mythos-5-1", Rate(input: 10,   output: 50,  cacheRead: 0.25, cacheWrite5m: 12.5)),
        ("fable-5",    Rate(input: 10,   output: 50,  cacheRead: 1.00, cacheWrite5m: 12.5)),
        ("mythos-5",   Rate(input: 10,   output: 50,  cacheRead: 1.00, cacheWrite5m: 12.5)),
        ("opus-5-6",   Rate(input: 4,    output: 20,  cacheRead: 0.20, cacheWrite5m: 5)),
        ("opus-5-5",   Rate(input: 4,    output: 20,  cacheRead: 0.20, cacheWrite5m: 5)),
        ("opus-5",     Rate(input: 5,    output: 25,  cacheRead: 0.50, cacheWrite5m: 6.25)),
        ("opus-4-8",   Rate(input: 5,    output: 25,  cacheRead: 0.50, cacheWrite5m: 6.25)),
        ("opus-4-7",   Rate(input: 5,    output: 25,  cacheRead: 0.50, cacheWrite5m: 6.25)),
        ("opus-4-6",   Rate(input: 5,    output: 25,  cacheRead: 0.50, cacheWrite5m: 6.25)),
        ("sonnet-5-6", Rate(input: 2,    output: 10,  cacheRead: 0.10, cacheWrite5m: 2.5)),
        ("sonnet-5-5", Rate(input: 2,    output: 10,  cacheRead: 0.10, cacheWrite5m: 2.5)),
        ("sonnet-5",   Rate(input: 2,    output: 10,  cacheRead: 0.20, cacheWrite5m: 2.5)),
        ("sonnet-4-6", Rate(input: 3,    output: 15,  cacheRead: 0.30, cacheWrite5m: 3.75)),
        ("haiku-5-5",  Rate(input: 0.10, output: 0.50, cacheRead: 0.01, cacheWrite5m: 0.125)),
        ("haiku-4-5",  Rate(input: 1,    output: 5,   cacheRead: 0.10, cacheWrite5m: 1.25)),
    ]

    static func rate(for model: String) -> Rate? {
        let name = model.lowercased()
        return table.first { name.contains($0.0) }?.1
    }
}

// MARK: - Reading

/// One answer of a model: its tokens and when it came.
private struct TokenRecord {
    var time: Double
    var model: String
    var session: Int        // index into the file's sessions
    var input = 0
    var output = 0
    var cacheRead = 0
    var cacheWrite5m = 0
    var cacheWrite1h = 0
    var total: Int { input + output + cacheRead + cacheWrite5m + cacheWrite1h }
}

private struct FileSession {
    var id: String
    var cwd: String = ""
    var title: String?
}

private final class FileState {
    var mtime: Double = 0
    var size: UInt64 = 0
    var consumed: UInt64 = 0
    var sessions: [FileSession] = []
    var sessionIndex: [String: Int] = [:]
    /// Claude writes one answer on several lines while it streams: kept once, by message id.
    var byMessage: [String: TokenRecord] = [:]
    var records: [TokenRecord] = []   // Codex
    // Codex: the running totals, to turn them into per-answer amounts.
    var codexModel = "codex"
    var lastInput = 0, lastCached = 0, lastOutput = 0

    func session(_ id: String) -> Int {
        if let i = sessionIndex[id] { return i }
        sessions.append(FileSession(id: id))
        sessionIndex[id] = sessions.count - 1
        return sessions.count - 1
    }
}

final class AIStatsReader: @unchecked Sendable {
    private let lock = NSLock()
    private var claudeFiles: [String: FileState] = [:]
    private var codexFiles: [String: FileState] = [:]
    private static let horizonDays = 26 * 7

    func scanAndSummarize(periodDays: Int) -> AIStatsEngine.Summary {
        lock.lock(); defer { lock.unlock() }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let oldest = Date().addingTimeInterval(-Double(Self.horizonDays + 1) * 86_400).timeIntervalSince1970
        scan(root: home.appendingPathComponent(".claude/projects"), into: &claudeFiles, oldest: oldest, read: Self.readClaude)
        for dir in [".codex/sessions", ".codex/archived_sessions"] {
            scan(root: home.appendingPathComponent(dir), into: &codexFiles, oldest: oldest, read: Self.readCodex)
        }
        return build(periodDays: periodDays)
    }

    func summarize(periodDays: Int) -> AIStatsEngine.Summary {
        lock.lock(); defer { lock.unlock() }
        return build(periodDays: periodDays)
    }

    private func scan(root: URL, into files: inout [String: FileState], oldest: Double,
                      read: (Data, FileState) -> Void) {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles]) else { return }
        var seen = Set<String>()
        for case let url as URL in walker where url.pathExtension == "jsonl" {
            var st = stat()
            guard stat(url.path, &st) == 0 else { continue }
            let mtime = Double(st.st_mtimespec.tv_sec)
            let size = UInt64(st.st_size)
            guard mtime >= oldest else { continue }
            seen.insert(url.path)
            var state = files[url.path] ?? FileState()
            if state.mtime == mtime && state.size == size { continue }
            if size < state.consumed { state = FileState() }   // rewritten from the start
            Self.readNewLines(url: url, state: state, read: read)
            state.mtime = mtime
            state.size = size
            files[url.path] = state
        }
        for key in files.keys where !seen.contains(key) { files[key] = nil }
    }

    /// Reads the complete lines added since last time, 4 MB at a time. A line still being written waits.
    private static func readNewLines(url: URL, state: FileState, read: (Data, FileState) -> Void) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: state.consumed)) != nil else { return }
        var carry = Data()
        var done = false
        while !done {
            // Each 4 MB chunk is let go before the next one: the file is never in memory whole.
            autoreleasepool {
                let chunk: Data
                do { chunk = try handle.read(upToCount: 4 << 20) ?? Data() } catch { done = true; return }
                if chunk.isEmpty { done = true; return }
                var block = carry
                block.append(chunk)
                guard let lastNewline = block.lastIndex(of: 0x0A) else { carry = block; return }
                let complete = block[block.startIndex...lastNewline]
                state.consumed += UInt64(complete.count)
                for line in complete.split(separator: 0x0A) {
                    autoreleasepool { read(Data(line), state) }
                }
                carry = Data(block[block.index(after: lastNewline)...])
            }
        }
    }

    private static let assistantMarker = Data(#""type":"assistant""#.utf8)
    private static let usageMarker = Data(#""usage""#.utf8)
    private static let titleMarker = Data(#""customTitle""#.utf8)

    private static func readClaude(_ line: Data, _ state: FileState) {
        if line.range(of: titleMarker) != nil,
           let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
           let id = obj["sessionId"] as? String, let title = obj["customTitle"] as? String, !title.isEmpty {
            state.sessions[state.session(id)].title = title
            return
        }
        guard line.range(of: assistantMarker) != nil, line.range(of: usageMarker) != nil,
              let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let msg = obj["message"] as? [String: Any],
              let usage = msg["usage"] as? [String: Any],
              let time = parseTime(obj["timestamp"] as? String) else { return }
        let model = (msg["model"] as? String) ?? "claude"
        guard model != "<synthetic>" else { return }
        let sessionId = (obj["sessionId"] as? String) ?? "?"
        let s = state.session(sessionId)
        if state.sessions[s].cwd.isEmpty, let cwd = obj["cwd"] as? String { state.sessions[s].cwd = cwd }

        var rec = TokenRecord(time: time, model: model, session: s)
        // When the answer took several calls, `iterations` holds each one; the top level can still be zero.
        let parts = (usage["iterations"] as? [[String: Any]]).flatMap { $0.isEmpty ? nil : $0 } ?? [usage]
        for part in parts {
            rec.input += int(part["input_tokens"])
            rec.output += int(part["output_tokens"])
            rec.cacheRead += int(part["cache_read_input_tokens"])
            let write = int(part["cache_creation_input_tokens"])
            if let split = part["cache_creation"] as? [String: Any] {
                let long = int(split["ephemeral_1h_input_tokens"])
                rec.cacheWrite1h += long
                rec.cacheWrite5m += max(0, write - long)
            } else {
                rec.cacheWrite5m += write
            }
        }
        let key = (msg["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
        if let previous = state.byMessage[key], previous.total > rec.total { return }
        state.byMessage[key] = rec
    }

    private static func readCodex(_ line: Data, _ state: FileState) {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        let payload = obj["payload"] as? [String: Any] ?? [:]
        switch obj["type"] as? String {
        case "session_meta":
            let id = (payload["id"] as? String) ?? "?"
            let s = state.session(id)
            if let cwd = payload["cwd"] as? String { state.sessions[s].cwd = cwd }
        case "turn_context":
            if let model = payload["model"] as? String, !model.isEmpty { state.codexModel = model }
            if state.sessions.isEmpty, let cwd = payload["cwd"] as? String {
                state.sessions[state.session("?")].cwd = cwd
            }
        case "event_msg":
            guard (payload["type"] as? String) == "token_count",
                  let info = payload["info"] as? [String: Any],
                  let total = info["total_token_usage"] as? [String: Any],
                  let time = parseTime(obj["timestamp"] as? String) else { return }
            let input = int(total["input_tokens"]), cached = int(total["cached_input_tokens"])
            let output = int(total["output_tokens"])
            // The totals only grow: an event that repeats them adds nothing.
            let dInput = input - state.lastInput, dCached = cached - state.lastCached, dOutput = output - state.lastOutput
            guard dInput > 0 || dOutput > 0 else { return }
            state.lastInput = input; state.lastCached = cached; state.lastOutput = output
            let s = state.sessions.isEmpty ? state.session("?") : 0
            var rec = TokenRecord(time: time, model: state.codexModel, session: s)
            rec.cacheRead = max(0, dCached)
            rec.input = max(0, dInput - max(0, dCached))   // OpenAI counts cached tokens inside the input
            rec.output = max(0, dOutput)
            state.records.append(rec)
        default:
            return
        }
    }

    // MARK: Building the numbers

    private func build(periodDays: Int) -> AIStatsEngine.Summary {
        typealias E = AIStatsEngine
        let cal = Calendar.current
        let now = Date()
        let today = cal.startOfDay(for: now)
        let periodStart = cal.date(byAdding: .day, value: -(periodDays - 1), to: today)!.timeIntervalSince1970
        let heatStart = cal.date(byAdding: .day, value: -(Self.horizonDays - 1), to: today)!.timeIntervalSince1970

        var summary = E.Summary()
        var days: [Date: E.Day] = [:]
        var models: [String: E.ModelRow] = [:]
        var projects: [String: E.ProjectRow] = [:]
        var sessions: [String: E.Session] = [:]
        var dayCache: [Int: Date] = [:]

        func dayOf(_ t: Double) -> Date {
            let key = Int(t / 3600)   // the hour: cheap key, then the real day from the calendar
            if let d = dayCache[key] { return d }
            let d = cal.startOfDay(for: Date(timeIntervalSince1970: t))
            dayCache[key] = d
            return d
        }

        func add(_ r: TokenRecord, provider: E.Provider, file: FileState) {
            guard r.time >= heatStart else { return }
            let tokens = r.total
            let day = dayOf(r.time)
            summary.heat[day, default: 0] += tokens
            guard r.time >= periodStart else { return }

            var cost: Double? = nil
            if provider == .claude, let rate = ClaudeAPIPrices.rate(for: r.model) {
                cost = (Double(r.input) * rate.input + Double(r.output) * rate.output
                        + Double(r.cacheRead) * rate.cacheRead + Double(r.cacheWrite5m) * rate.cacheWrite5m
                        + Double(r.cacheWrite1h) * rate.cacheWrite1h) / 1_000_000
            } else if provider == .claude {
                summary.uncostedTokens += tokens
            }
            let c = cost ?? 0

            summary.tokens += tokens
            summary.cost += c
            summary.cacheRead += r.cacheRead
            summary.inputAll += r.input + r.cacheRead + r.cacheWrite5m + r.cacheWrite1h

            var d = days[day] ?? E.Day(date: day)
            d.tokens[provider, default: 0] += tokens
            d.cost += c
            days[day] = d

            let modelKey = "\(provider.rawValue)|\(r.model)"
            var m = models[modelKey] ?? E.ModelRow(name: Self.prettyModel(r.model), provider: provider, tokens: 0,
                                                   cost: provider == .claude ? 0 : nil)
            m.tokens += tokens
            if let cost { m.cost = (m.cost ?? 0) + cost }
            models[modelKey] = m

            let fs = file.sessions.indices.contains(r.session) ? file.sessions[r.session] : FileSession(id: "?")
            let sessionKey = "\(provider.rawValue)|\(fs.id)"
            var s = sessions[sessionKey] ?? E.Session(id: fs.id, provider: provider, cwd: fs.cwd, title: fs.title,
                                                      start: Date(timeIntervalSince1970: r.time),
                                                      end: Date(timeIntervalSince1970: r.time),
                                                      tokens: 0, cost: 0, model: Self.prettyModel(r.model))
            if s.cwd.isEmpty { s.cwd = fs.cwd }
            if s.title == nil { s.title = fs.title }
            let t = Date(timeIntervalSince1970: r.time)
            if t < s.start { s.start = t }
            if t > s.end { s.end = t; s.model = Self.prettyModel(r.model) }
            s.tokens += tokens
            s.cost += c
            sessions[sessionKey] = s
        }

        for file in claudeFiles.values {
            for r in file.byMessage.values { add(r, provider: .claude, file: file) }
        }
        for file in codexFiles.values {
            for r in file.records { add(r, provider: .codex, file: file) }
        }

        for s in sessions.values {
            var p = projects[s.cwd] ?? E.ProjectRow(path: s.cwd, tokens: 0, cost: 0, sessions: 0)
            p.tokens += s.tokens
            p.cost += s.cost
            p.sessions += 1
            projects[s.cwd] = p
        }

        // Every day of the period, even the empty ones, so the chart has no holes.
        summary.days = (0..<periodDays).compactMap { offset in
            cal.date(byAdding: .day, value: offset - (periodDays - 1), to: today)
        }.map { days[$0] ?? E.Day(date: $0) }
        summary.models = models.values.sorted { $0.tokens > $1.tokens }
        summary.projects = projects.values.sorted { $0.tokens > $1.tokens }
        summary.sessions = sessions.values.sorted { $0.end > $1.end }
        return summary
    }

    /// "claude-opus-5-6" → "Opus 5.6", "gpt-5.5" → "GPT-5.5".
    static func prettyModel(_ raw: String) -> String {
        var name = raw.lowercased()
        if let bracket = name.range(of: "[") { name = String(name[..<bracket.lowerBound]) }
        if name.hasPrefix("claude-") {
            var parts = name.dropFirst(7).split(separator: "-").map(String.init)
            if let last = parts.last, last.count == 8, Int(last) != nil { parts.removeLast() }   // a date
            guard let family = parts.first else { return raw }
            let version = parts.dropFirst().joined(separator: ".")
            return family.prefix(1).uppercased() + family.dropFirst() + (version.isEmpty ? "" : " " + version)
        }
        if name.hasPrefix("gpt") { return "GPT" + name.dropFirst(3) }
        return raw
    }

    private static func int(_ value: Any?) -> Int {
        if let i = value as? Int { return max(0, i) }
        if let d = value as? Double { return max(0, Int(d)) }
        return 0
    }

    private static let isoFull: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain = ISO8601DateFormatter()

    private static func parseTime(_ s: String?) -> Double? {
        guard let s else { return nil }
        return (isoFull.date(from: s) ?? isoPlain.date(from: s))?.timeIntervalSince1970
    }
}

// MARK: - Forecast

enum LimitForecast {
    enum Outcome: Equatable {
        case reached(Date)    // at this pace, the limit is hit at that time, before the reset
        case holds(Date)      // the reset comes first
        case full             // already at 100 %
    }

    /// From the share used so far in a window of `window` seconds that ends at `reset`.
    static func outcome(used: Double, reset: Date, window: TimeInterval, now: Date = Date()) -> Outcome? {
        guard used.isFinite, reset > now else { return nil }
        if used >= 1 { return .full }
        let start = reset.addingTimeInterval(-window)
        let elapsed = now.timeIntervalSince(start)
        guard elapsed > 60, used > 0.001 else { return .holds(reset) }
        let rate = used / elapsed
        let hit = now.addingTimeInterval((1 - used) / rate)
        return hit < reset ? .reached(hit) : .holds(reset)
    }
}

#endif
