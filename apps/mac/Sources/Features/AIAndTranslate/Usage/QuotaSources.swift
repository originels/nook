#if !APPSTORE
import CommonCrypto
import Foundation
import Security
import SQLite3

// Where the real quota figures come from. Method adapted from CodeNotch (MIT, © 2026 Vinz).
// Every source is read-only and returns nil when it has nothing certain: a missing figure is
// shown as "!", never estimated. Sign-in tokens stay in memory and only go to their own service.

struct QuotaReading: Sendable, Equatable {
    var fiveHour: PlanWindow?
    var sevenDay: PlanWindow?
    /// A billing cycle instead of rolling windows (Cursor).
    var cycle: PlanWindow?
    var plan: String?
    let capturedAt: Date
    let source: AIUsageSource

    static let maxAge: TimeInterval = 30 * 60

    /// Without the windows that have ended; nil when too old or empty.
    func current(at now: Date) -> QuotaReading? {
        guard abs(now.timeIntervalSince(capturedAt)) < Self.maxAge else { return nil }
        var copy = self
        if let w = fiveHour, w.resetsAt <= now { copy.fiveHour = nil }
        if let w = sevenDay, w.resetsAt <= now { copy.sevenDay = nil }
        if let w = cycle, w.resetsAt <= now { copy.cycle = nil }
        return copy.fiveHour == nil && copy.sevenDay == nil && copy.cycle == nil ? nil : copy
    }
}

actor QuotaSources {
    private enum Provider: Hashable { case claudeCache, claudeCLI, claudeToken, codex, antigravity, cursor }

    private var nextAttempt: [Provider: Date] = [:]
    private var last: [Provider: QuotaReading] = [:]
    private var failures: [Provider: Int] = [:]

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.urlCache = nil
        return URLSession(configuration: config)
    }()
    private let localSession = URLSession(configuration: .ephemeral, delegate: LoopbackTrust(), delegateQueue: nil)

    /// Runs `read` at most every `interval` seconds and keeps the last answer in between.
    private func throttled(
        _ provider: Provider, every interval: TimeInterval, now: Date,
        _ read: () async -> QuotaReading?
    ) async -> QuotaReading? {
        if now >= nextAttempt[provider] ?? .distantPast {
            nextAttempt[provider] = now.addingTimeInterval(interval)
            if let reading = await read() { last[provider] = reading }
        }
        return last[provider]?.current(at: now)
    }

    /// Waits longer after each refusal from a service: 1, 2, 4… up to 15 minutes.
    private func get(_ request: URLRequest, for provider: Provider) async -> Data? {
        guard let (data, response) = try? await session.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return nil }
        if status == 200 {
            failures[provider] = 0
            return data
        }
        let count = (failures[provider] ?? 0) + 1
        failures[provider] = count
        nextAttempt[provider] = Date().addingTimeInterval(min(900, 60 * pow(2, Double(count - 1))))
        if status == 401 || status == 403 { last[provider] = nil }
        return nil
    }

    // MARK: - Claude: the app's cache, then `/usage`, then the sign-in token

    func claude(home: URL, cli: URL?) async -> QuotaReading? {
        let now = Date()
        if let reading = await throttled(.claudeCache, every: 30, now: now, {
            ClaudeAppCache.read(home: home)
        }) { return reading }

        if let cli, let reading = await throttled(.claudeCLI, every: 300, now: now, {
            let reading = ClaudeUsageCommand.read(cli: cli, now: now)
            // Some versions print no percentage: no need to ask them every five minutes.
            if reading == nil { nextAttempt[.claudeCLI] = now.addingTimeInterval(3600) }
            return reading
        }) { return reading }

        return await throttled(.claudeToken, every: 120, now: now) {
            guard let token = loadClaudeToken(now: now) else { return nil }
            var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/usage")!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
            guard let data = await get(request, for: .claudeToken) else { return nil }
            return ClaudeAppCache.reading(fromJSON: data, capturedAt: now, source: .account)
        }
    }

    private func loadClaudeToken(now: Date) -> String? {
        guard let data = KeychainReader.shared.secret(service: "Claude Code-credentials"),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty,
              let expires = Self.number(oauth["expiresAt"]), expires / 1000 > now.timeIntervalSince1970 else { return nil }
        return token
    }

    // MARK: - Codex: the saved sign-in

    func codex(home: URL) async -> QuotaReading? {
        let now = Date()
        let authURL = home.appendingPathComponent(".codex/auth.json")
        guard FileManager.default.fileExists(atPath: authURL.path) else {
            last[.codex] = nil
            return nil
        }
        return await throttled(.codex, every: 120, now: now) {
            guard let data = try? Data(contentsOf: authURL),
                  let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let tokens = root["tokens"] as? [String: Any],
                  let token = tokens["access_token"] as? String, !token.isEmpty,
                  let account = tokens["account_id"] as? String, !account.isEmpty else { return nil }
            if let exp = (Self.claims(inJWT: token)?["exp"] as? NSNumber)?.doubleValue,
               exp <= now.timeIntervalSince1970 { return nil }
            var request = URLRequest(url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue(account, forHTTPHeaderField: "ChatGPT-Account-Id")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            guard let body = await get(request, for: .codex) else { return nil }
            return Self.codexReading(fromJSON: body, now: now)
        }
    }

    static func codexReading(fromJSON data: Data, now: Date) -> QuotaReading? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var reading = QuotaReading(plan: root["plan_type"] as? String, capturedAt: now, source: .account)
        let limits = root["rate_limit"] as? [String: Any] ?? [:]
        for key in ["primary_window", "secondary_window"] {
            guard let window = limits[key] as? [String: Any],
                  let used = number(window["used_percent"]) else { continue }
            let reset = number(window["reset_at"]).map { Date(timeIntervalSince1970: $0) }
                ?? number(window["reset_after_seconds"]).map { now.addingTimeInterval($0) }
            guard let reset else { continue }
            let seconds = number(window["limit_window_seconds"]) ?? (key == "primary_window" ? 18_000 : 604_800)
            let value = PlanWindow(usedPct: clamped(used), resetsAt: reset)
            if seconds > 86_400 { reading.sevenDay = value } else { reading.fiveHour = value }
        }
        return reading.fiveHour == nil && reading.sevenDay == nil ? nil : reading
    }

    // MARK: - Antigravity: its own local server, while the app or `agy` runs

    // Google's service is not asked directly: it only answers Antigravity itself.
    func antigravity() async -> QuotaReading? {
        let now = Date()
        return await throttled(.antigravity, every: 60, now: now) {
            guard let server = AntigravityServer.find() else { return nil }
            for port in server.ports {
                let path = "/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary"
                var request = URLRequest(url: URL(string: "https://127.0.0.1:\(port)\(path)")!)
                request.httpMethod = "POST"
                request.timeoutInterval = 10
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                if let token = server.csrfToken { request.setValue(token, forHTTPHeaderField: "x-codeium-csrf-token") }
                request.httpBody = Data(#"{"forceRefresh":true}"#.utf8)
                guard let (data, response) = try? await localSession.data(for: request),
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      let reading = AntigravityServer.reading(fromJSON: data, now: now) else { continue }
                return reading
            }
            return nil
        }
    }

    // MARK: - Cursor: the editor's session

    func cursor(home: URL) async -> QuotaReading? {
        let now = Date()
        return await throttled(.cursor, every: 300, now: now) {
            guard let login = CursorLogin.load(home: home) else {
                last[.cursor] = nil
                return nil
            }
            var request = URLRequest(url: URL(string: "https://cursor.com/api/usage-summary")!)
            request.setValue("WorkosCursorSessionToken=\(login.account)::\(login.token)", forHTTPHeaderField: "Cookie")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            guard let data = await get(request, for: .cursor) else { return nil }
            return Self.cursorReading(fromJSON: data, now: now)
        }
    }

    static func cursorReading(fromJSON data: Data, now: Date) -> QuotaReading? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let reset = isoDate(root["billingCycleEnd"]) else { return nil }
        let usage = root["individualUsage"] as? [String: Any] ?? [:]
        let plan = usage["plan"] as? [String: Any] ?? [:]
        func spent(_ any: Any?) -> Double? {
            guard let bucket = any as? [String: Any], bucket["enabled"] as? Bool == true,
                  let limit = number(bucket["limit"]), limit > 0, let used = number(bucket["used"]) else { return nil }
            return used / limit * 100
        }
        let included = [number(plan["autoPercentUsed"]), number(plan["apiPercentUsed"])].compactMap { $0 }.max()
        guard let used = included ?? spent(usage["overall"]) ?? spent(usage["onDemand"]) else { return nil }
        return QuotaReading(cycle: PlanWindow(usedPct: clamped(used), resetsAt: reset),
                            plan: root["membershipType"] as? String, capturedAt: now, source: .account)
    }

    // MARK: - Shared helpers

    static func number(_ any: Any?) -> Double? {
        (any as? NSNumber)?.doubleValue ?? (any as? String).flatMap(Double.init)
    }

    static func clamped(_ percent: Double) -> Double { min(100, max(0, percent)) }

    static func isoDate(_ any: Any?) -> Date? {
        guard let text = any as? String else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = f.date(from: text) { return date }
        f.formatOptions = [.withInternetDateTime]
        if let date = f.date(from: text) { return date }
        // More than three decimals: the formatter refuses them.
        return f.date(from: text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression))
    }

    static func claims(inJWT token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        return Data(base64Encoded: payload).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
    }

    /// Output of a short command, or nil. The output is drained while it runs, so it cannot block.
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 10, directory: URL? = nil) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        do { try process.run() } catch { return nil }
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        stop.cancel()
        return String(data: data, encoding: .utf8)
    }
}

/// Another app's keychain item. macOS may ask the user first, so the answer, a refusal included,
/// is kept until that app writes the item again.
private final class KeychainReader: @unchecked Sendable {
    static let shared = KeychainReader()
    private let lock = NSLock()
    private var answers: [String: (itemDate: Date, data: Data?)] = [:]

    func secret(service: String, account: String? = nil) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        var query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                      kSecMatchLimit: kSecMatchLimitOne]
        if let account { query[kSecAttrAccount] = account }
        var item: CFTypeRef?
        // Attributes alone never show a dialog.
        query[kSecReturnAttributes] = true
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let itemDate = (item as? [CFString: Any])?[kSecAttrModificationDate] as? Date else { return nil }
        if let answer = answers[service], answer.itemDate == itemDate { return answer.data }
        query[kSecReturnAttributes] = nil
        query[kSecReturnData] = true
        item = nil
        let data = SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess ? item as? Data : nil
        answers[service] = (itemDate, data)
        return data
    }
}

/// Accepts the self-signed certificate of a server on this Mac, and nothing else.
private final class LoopbackTrust: NSObject, URLSessionDelegate {
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.host == "127.0.0.1", let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

// MARK: - The Claude app's cache

// zstd decoder in Sources/Vendor/zstd (BSD), which macOS does not provide.
@_silgen_name("ZSTD_findFrameCompressedSize")
private func ZSTD_findFrameCompressedSize(_ src: UnsafeRawPointer?, _ size: Int) -> Int
@_silgen_name("ZSTD_decompress")
private func ZSTD_decompress(_ dst: UnsafeMutableRawPointer?, _ capacity: Int, _ src: UnsafeRawPointer?, _ size: Int) -> Int
@_silgen_name("ZSTD_isError")
private func ZSTD_isError(_ code: Int) -> UInt32

/// The usage response behind the Claude app's own usage panel, as its web cache keeps it.
/// Other entries are rejected on their address alone: their content is never read.
enum ClaudeAppCache {
    private static let headerBytes = 24
    private static let maxKeyBytes = 8 * 1024
    private static let maxEntryBytes = 512 * 1024
    private static let maxBodyBytes = 256 * 1024

    static func read(home: URL) -> QuotaReading? {
        let directory = home.appendingPathComponent("Library/Application Support/Claude/Cache/Cache_Data")
        // Thousands of files: names and plain `stat`, much lighter than URL resource values.
        let folder = directory.path
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return nil }
        let oldest = Date().addingTimeInterval(-QuotaReading.maxAge)
        let recent: [(url: URL, modified: Date)] = files.compactMap { name in
            var info = stat()
            guard name.utf8.suffix(2).elementsEqual("_0".utf8),
                  stat("\(folder)/\(name)", &info) == 0,
                  info.st_size > headerBytes, info.st_size <= maxEntryBytes else { return nil }
            let modified = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
            return modified > oldest ? (directory.appendingPathComponent(name), modified) : nil
        }
        let organization = organization(home: home)
        // The app uses several addresses for the same figures: the most recent answer wins.
        return recent.sorted { $0.modified > $1.modified }.prefix(400).lazy
            .compactMap { reading(at: $0.url, modified: $0.modified, organization: organization) }
            .first
    }

    /// The signed-in account, so that another account's figures are never shown.
    private static func organization(home: URL) -> String? {
        guard let data = try? Data(contentsOf: home.appendingPathComponent(".claude.json")),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return (root["oauthAccount"] as? [String: Any])?["organizationUuid"] as? String
    }

    private static func reading(at url: URL, modified: Date, organization: String?) -> QuotaReading? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: headerBytes + maxKeyBytes),
              isUsageEntry([UInt8](head), organization: organization) != nil,
              (try? handle.seek(toOffset: 0)) != nil,
              let data = try? handle.read(upToCount: maxEntryBytes) else { return nil }
        let entry = [UInt8](data)
        // Checked again: the app may have rewritten the file between the two reads.
        guard let bodyStart = isUsageEntry(entry, organization: organization),
              let (body, rest) = decompress(entry, from: bodyStart) else { return nil }
        return reading(fromJSON: body, capturedAt: httpDate(in: entry, from: rest) ?? modified, source: .appCache)
    }

    /// Where the content starts when this entry is the usage address, else nil.
    private static func isUsageEntry(_ entry: [UInt8], organization: String?) -> Int? {
        func integer(_ offset: Int, _ count: Int) -> UInt64 {
            (0..<count).reversed().reduce(0) { $0 << 8 | UInt64(entry[offset + $1]) }
        }
        guard entry.count > headerBytes, integer(0, 8) == 0xfcfb_6d1b_a772_5c30 else { return nil }
        let length = Int(integer(12, 4))
        guard length > 0, length <= maxKeyBytes, headerBytes + length <= entry.count,
              let key = String(bytes: entry[headerBytes..<(headerBytes + length)], encoding: .utf8),
              let marker = key.range(of: "https://claude.ai/api/organizations/", options: .backwards) else { return nil }
        let path = key[marker.upperBound...].prefix { $0 != "?" && $0 != "#" }.split(separator: "/", omittingEmptySubsequences: false)
        guard path.count == 2, path[1] == "usage", organization == nil || path[0] == organization! else { return nil }
        return headerBytes + length
    }

    private static func decompress(_ entry: [UInt8], from start: Int) -> (body: Data, rest: Int)? {
        guard start < entry.count else { return nil }
        return entry.withUnsafeBytes { raw in
            let source = raw.baseAddress! + start
            let frame = ZSTD_findFrameCompressedSize(source, raw.count - start)
            guard ZSTD_isError(frame) == 0, frame > 0, frame <= raw.count - start else { return nil }
            var output = [UInt8](repeating: 0, count: maxBodyBytes)
            let written = output.withUnsafeMutableBytes { ZSTD_decompress($0.baseAddress, $0.count, source, frame) }
            guard ZSTD_isError(written) == 0, written > 0, written <= maxBodyBytes else { return nil }
            return (Data(output[0..<written]), start + frame)
        }
    }

    /// The server's own time for this answer, from the headers stored after the content.
    private static func httpDate(in entry: [UInt8], from start: Int) -> Date? {
        let trailer = Data(entry[start...])
        for name in ["\0date:", "\0Date:"] {
            guard let found = trailer.range(of: Data(name.utf8)),
                  let end = trailer[found.upperBound...].firstIndex(of: 0),
                  let text = String(data: trailer[found.upperBound..<end], encoding: .utf8) else { continue }
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            if let date = f.date(from: text.trimmingCharacters(in: .whitespaces)) { return date }
        }
        return nil
    }

    static func reading(fromJSON data: Data, capturedAt: Date, source: AIUsageSource) -> QuotaReading? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func window(_ key: String) -> PlanWindow? {
            guard let w = root[key] as? [String: Any],
                  let used = QuotaSources.number(w["utilization"]),
                  let reset = QuotaSources.isoDate(w["resets_at"]) else { return nil }
            return PlanWindow(usedPct: QuotaSources.clamped(used), resetsAt: reset)
        }
        let reading = QuotaReading(fiveHour: window("five_hour"), sevenDay: window("seven_day"),
                                   capturedAt: capturedAt, source: source)
        return reading.fiveHour == nil && reading.sevenDay == nil ? nil : reading
    }
}

// MARK: - Claude Code's `/usage`

enum ClaudeUsageCommand {
    /// No hooks, no MCP servers, no saved conversation: the question must leave no trace.
    static func read(cli: URL, now: Date) -> QuotaReading? {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nook/usage", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let arguments = ["--print", "--no-session-persistence", "--strict-mcp-config",
                         "--settings", #"{"disableAllHooks":true}"#, "/usage"]
        return QuotaSources.run(cli.path, arguments, timeout: 20, directory: directory).flatMap { parse($0, now: now) }
    }

    /// "Current session: 49% used · resets Dec 13 at 11:50pm (Europe/Paris)"
    static func parse(_ text: String, now: Date) -> QuotaReading? {
        let pattern = #"(?mi)^\s*(?:Current\s+)?(session|week(?:ly)?\s*\(all models\)):\s*(\d+(?:\.\d+)?)%\s*used\W*resets(?:\s*at)?\s*(.+?)\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        var reading = QuotaReading(capturedAt: now, source: .liveCLI)
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            let parts = (1...3).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
            guard parts.count == 3, let used = Double(parts[1]), let reset = resetDate(parts[2], now: now) else { continue }
            let window = PlanWindow(usedPct: QuotaSources.clamped(used), resetsAt: reset)
            if parts[0].lowercased() == "session" { reading.fiveHour = window } else { reading.sevenDay = window }
        }
        return reading.fiveHour == nil && reading.sevenDay == nil ? nil : reading
    }

    private static func resetDate(_ text: String, now: Date) -> Date? {
        var stamp = text
        var zone = TimeZone.current
        if let open = stamp.lastIndex(of: "("), stamp.hasSuffix(")") {
            zone = TimeZone(identifier: String(stamp[stamp.index(after: open)...].dropLast())) ?? zone
            stamp = stamp[..<open].trimmingCharacters(in: .whitespaces)
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let year = calendar.component(.year, from: now)
        // The text has no year: take the one that gives the closest date.
        for format in ["yyyy MMM d 'at' h:mma", "yyyy MMM d 'at' ha"] {
            f.dateFormat = format
            let dates = (year - 1...year + 1).compactMap { f.date(from: "\($0) \(stamp)") }
            if let date = dates.min(by: { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }) { return date }
        }
        return nil
    }
}

// MARK: - Antigravity's local server

enum AntigravityServer {
    struct Endpoint { let ports: [Int]; let csrfToken: String? }

    static func find() -> Endpoint? {
        guard let table = QuotaSources.run("/bin/ps", ["-Awwo", "pid=,command="]) else { return nil }
        let lines = table.split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
        if let app = lines.first(where: { words in
            words.count > 1 && words.contains("--csrf_token") && words.contains { $0.contains("language_server") }
        }), let flag = app.firstIndex(of: "--csrf_token"), flag + 1 < app.count,
           let endpoint = endpoint(pid: app[0], token: app[flag + 1]) {
            return endpoint
        }
        // `agy`, the command-line version, answers without a token.
        guard let cli = lines.first(where: { $0.count > 1 && ($0[1] as NSString).lastPathComponent == "agy" }) else { return nil }
        return endpoint(pid: cli[0], token: nil)
    }

    private static func endpoint(pid: String, token: String?) -> Endpoint? {
        let sockets = QuotaSources.run("/usr/sbin/lsof", ["-nP", "-a", "-p", pid, "-iTCP", "-sTCP:LISTEN", "-Fn"]) ?? ""
        let ports = sockets.split(separator: "\n").filter { $0.hasPrefix("n") }
            .compactMap { $0.split(separator: ":").last.flatMap { Int($0) } }
        return ports.isEmpty ? nil : Endpoint(ports: ports, csrfToken: token)
    }

    /// Antigravity counts Gemini and the other models apart: the fuller one is kept.
    static func reading(fromJSON data: Data, now: Date) -> QuotaReading? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let holder = (root["response"] as? [String: Any]) ?? (root["summary"] as? [String: Any]) ?? root
        let groups = (holder["groups"] ?? holder["quotaGroups"]) as? [[String: Any]] ?? []
        let buckets = groups.flatMap { $0["buckets"] as? [[String: Any]] ?? [] } + (holder["buckets"] as? [[String: Any]] ?? [])
        var reading = QuotaReading(capturedAt: now, source: .liveCLI)
        for bucket in buckets where bucket["disabled"] as? Bool != true {
            let remaining = bucket["remaining"] as? [String: Any]
            let left = QuotaSources.number(bucket["remainingFraction"])
                ?? QuotaSources.number(remaining?["remainingFraction"])
                ?? (remaining?["case"] as? String == "remainingFraction" ? QuotaSources.number(remaining?["value"]) : nil)
            guard let left, (0...1).contains(left), let reset = QuotaSources.isoDate(bucket["resetTime"]) else { continue }
            let name = ["window", "bucketId", "displayName"].compactMap { bucket[$0] as? String }.joined(separator: " ").lowercased()
            let window = PlanWindow(usedPct: (1 - left) * 100, resetsAt: reset)
            if name.contains("week") || reset.timeIntervalSince(now) > 86_400 {
                if window.usedPct >= reading.sevenDay?.usedPct ?? -1 { reading.sevenDay = window }
            } else if window.usedPct >= reading.fiveHour?.usedPct ?? -1 {
                reading.fiveHour = window
            }
        }
        return reading.fiveHour == nil && reading.sevenDay == nil ? nil : reading
    }
}

// MARK: - Cursor's session

enum CursorLogin {
    static func load(home: URL) -> (account: String, token: String)? {
        let store = home.appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")
        if let stored = value("cursorAuth/accessToken", in: store), let token = open(stored),
           let account = value("cursorAuth/stripeMembershipAuthId", in: store) ?? subject(token) {
            return (account, token)
        }
        // `cursor-agent`, the command-line version, keeps its own in the keychain.
        guard let data = KeychainReader.shared.secret(service: "cursor-access-token", account: "cursor-user"),
              let token = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let account = subject(token) else { return nil }
        return (account, token)
    }

    private static func subject(_ token: String) -> String? {
        (QuotaSources.claims(inJWT: token)?["sub"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func value(_ key: String, in store: URL) -> String? {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        // Read in place; `immutable` is the only way in when Cursor is closed.
        let escaped = store.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? store.path
        let walOpen = FileManager.default.fileExists(atPath: store.path + "-wal")
        guard sqlite3_open_v2("file:\(escaped)?\(walOpen ? "mode=ro" : "immutable=1")", &db,
                              SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { return nil }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, "SELECT value FROM ItemTable WHERE key = ? LIMIT 1", -1, &statement, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_text(statement, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else { return nil }
        let value = String(cString: text).trimmingCharacters(in: CharacterSet(charactersIn: "\" \n"))
        return value.isEmpty ? nil : value
    }

    /// Recent versions seal the token with a key kept in the keychain.
    private static func open(_ stored: String) -> String? {
        let prefix = "cursor-safe-storage:v1:"
        guard stored.hasPrefix("cursor-safe-storage:") else { return stored }
        guard stored.hasPrefix(prefix), let sealed = Data(base64Encoded: String(stored.dropFirst(prefix.count))),
              let password = KeychainReader.shared.secret(service: "Cursor Safe Storage") else { return nil }
        return unseal(sealed, password: password)
    }

    static func unseal(_ sealed: Data, password: Data) -> String? {
        guard sealed.starts(with: Data("v10".utf8)), sealed.count > 3 else { return nil }
        let cipher = [UInt8](sealed.dropFirst(3))
        var key = [UInt8](repeating: 0, count: kCCKeySizeAES128)
        let salt = [UInt8]("saltysalt".utf8)
        let derived = password.withUnsafeBytes { secret in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), secret.bindMemory(to: Int8.self).baseAddress, password.count,
                                 salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003, &key, key.count)
        }
        guard derived == kCCSuccess else { return nil }
        let iv = [UInt8](repeating: UInt8(ascii: " "), count: kCCBlockSizeAES128)
        var output = [UInt8](repeating: 0, count: cipher.count + kCCBlockSizeAES128)
        var written = 0
        let status = CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                             key, key.count, iv, cipher, cipher.count, &output, output.count, &written)
        guard status == kCCSuccess, written > 0 else { return nil }
        return String(bytes: output[0..<written], encoding: .utf8)
    }
}
#endif
