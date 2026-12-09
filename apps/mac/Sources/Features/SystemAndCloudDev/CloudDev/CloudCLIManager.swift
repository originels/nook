import AppKit
import Foundation

struct WranglerAccountInfo: Equatable {
    let accountName: String?
    let accountID: String?
    let email: String?
    let expiresAt: Date?
}

@MainActor
final class CloudCLIManager: ObservableObject {
    static let shared = CloudCLIManager()

    // Cloudflare / Wrangler state
    @Published private(set) var wranglerAvailable: Bool = false
    @Published private(set) var wranglerConnected: Bool = false
    @Published private(set) var wranglerEmail: String? = nil
    @Published private(set) var wranglerAccountName: String? = nil
    @Published private(set) var isLoggingInWrangler: Bool = false

    // Vercel CLI state
    @Published private(set) var vercelCliAvailable: Bool = false
    @Published private(set) var vercelCliConnected: Bool = false
    @Published private(set) var vercelUsername: String? = nil
    @Published private(set) var vercelTeam: String? = nil
    @Published private(set) var isLoggingInVercel: Bool = false

    @Published var statusMessage: String = ""

    private var loginMonitorTimer: Timer?

    private init() {
        refreshStatus(runWhoami: true)
    }

    // MARK: - Paths (nonisolated for Poller background threads)

    nonisolated static var wranglerConfigURLs: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent("Library/Preferences/.wrangler/config/default.toml"),
            home.appendingPathComponent(".wrangler/config/default.toml"),
        ]
    }

    nonisolated static var vercelAuthURLs: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent("Library/Application Support/com.vercel.cli/auth.json"),
            home.appendingPathComponent(".local/share/com.vercel.cli/auth.json"),
            home.appendingPathComponent(".config/com.vercel.cli/auth.json"),
        ]
    }

    nonisolated static var vercelConfigURLs: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent("Library/Application Support/com.vercel.cli/config.json"),
            home.appendingPathComponent(".local/share/com.vercel.cli/config.json"),
        ]
    }

    nonisolated static func findExecutable(_ names: [String]) -> (path: String, prefixArgs: [String])? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidateDirs = [
            "/opt/homebrew/bin",
            "/opt/homebrew/opt/node@20/bin",
            "/opt/homebrew/opt/node@22/bin",
            "/usr/local/bin",
            "/usr/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.local/bin",
        ]
        for name in names {
            for dir in candidateDirs {
                let p = "\(dir)/\(name)"
                if FileManager.default.isExecutableFile(atPath: p) {
                    return (p, [])
                }
            }
        }
        return nil
    }

    nonisolated static func defaultEnv() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extra = "/opt/homebrew/bin:/opt/homebrew/opt/node@20/bin:/opt/homebrew/opt/node@22/bin:/usr/local/bin"
        env["PATH"] = extra + ":" + (env["PATH"] ?? "/usr/bin:/bin")
        env.removeValue(forKey: "HOMEBREW_ASK")
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        return env
    }

    // MARK: - Wrangler Token & TOML Reader

    struct WranglerConfig {
        let oauthToken: String?
        let expirationTime: Date?
        let refreshToken: String?
    }

    nonisolated static func readWranglerConfig() -> WranglerConfig? {
        for url in wranglerConfigURLs {
            guard FileManager.default.fileExists(atPath: url.path),
                  let content = try? String(contentsOf: url, encoding: .utf8) else { continue }
            var token: String?
            var refresh: String?
            var expDate: Date?
            for rawLine in content.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("oauth_token") {
                    token = extractTomlValue(line)
                } else if line.hasPrefix("refresh_token") {
                    refresh = extractTomlValue(line)
                } else if line.hasPrefix("expiration_time") {
                    if let str = extractTomlValue(line) {
                        let iso = ISO8601DateFormatter()
                        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                        expDate = iso.date(from: str) ?? ISO8601DateFormatter().date(from: str)
                    }
                }
            }
            if let token, !token.isEmpty {
                return WranglerConfig(oauthToken: token, expirationTime: expDate, refreshToken: refresh)
            }
        }
        return nil
    }

    nonisolated private static func extractTomlValue(_ line: String) -> String? {
        guard let eq = line.firstIndex(of: "=") else { return nil }
        let raw = line[line.index(after: eq)...]
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        return raw.isEmpty ? nil : raw
    }

    /// Returns a fresh Wrangler OAuth token if available, running `npx wrangler whoami` to refresh if expired.
    nonisolated static func resolveWranglerTokenSync() -> String? {
        guard let cfg = readWranglerConfig() else { return nil }
        let needsRefresh: Bool = {
            guard let exp = cfg.expirationTime else { return false }
            return exp.timeIntervalSinceNow < 120
        }()
        if needsRefresh {
            _ = runWranglerCommandSync(["whoami"])
            return readWranglerConfig()?.oauthToken ?? cfg.oauthToken
        }
        return cfg.oauthToken
    }

    @discardableResult
    nonisolated static func runWranglerCommandSync(_ wranglerArgs: [String]) -> (exitCode: Int32, output: String) {
        let cmd: (path: String, args: [String])? = {
            if let w = findExecutable(["wrangler"]) {
                return (w.path, wranglerArgs)
            }
            if let npx = findExecutable(["npx"]) {
                return (npx.path, ["--no-install", "wrangler"] + wranglerArgs)
            }
            return nil
        }()
        guard let cmd else { return (-1, "") }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: cmd.path)
        p.arguments = cmd.args
        p.environment = defaultEnv()
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
            p.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let out = String(data: data, encoding: .utf8) ?? ""
            return (p.terminationStatus, out)
        } catch {
            return (-1, error.localizedDescription)
        }
    }

    // MARK: - Vercel CLI Token Reader

    nonisolated static func readVercelCLIToken() -> String? {
        for url in vercelAuthURLs {
            guard FileManager.default.fileExists(atPath: url.path),
                  let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let token = json["token"] as? String, !token.isEmpty else { continue }
            return token
        }
        return nil
    }

    nonisolated static func readVercelCLICurrentTeam() -> String? {
        for url in vercelConfigURLs {
            guard FileManager.default.fileExists(atPath: url.path),
                  let data = try? Data(contentsOf: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let team = json["currentTeam"] as? String, !team.isEmpty else { continue }
            return team
        }
        return nil
    }

    // MARK: - Status Refresh

    func refreshStatus(runWhoami: Bool = false) {
        let hasNpxOrWrangler = Self.findExecutable(["wrangler", "npx"]) != nil
        let hasVercel = Self.findExecutable(["vercel"]) != nil
        wranglerAvailable = hasNpxOrWrangler
        vercelCliAvailable = hasVercel

        let wCfg = Self.readWranglerConfig()
        wranglerConnected = (wCfg?.oauthToken != nil)

        let vTok = Self.readVercelCLIToken()
        vercelCliConnected = (vTok != nil)
        vercelTeam = Self.readVercelCLICurrentTeam()

        if runWhoami {
            Task.detached(priority: .utility) { [weak self] in
                await self?.fetchCLIAccountDetails()
            }
        }
    }

    private func fetchCLIAccountDetails() async {
        // 1. Wrangler whoami (also auto-refreshes OAuth token if stale)
        if Self.readWranglerConfig() != nil {
            let res = await Task.detached(priority: .utility) {
                Self.runWranglerCommandSync(["whoami"])
            }.value
            let parsed = Self.parseWranglerWhoami(res.output)
            await MainActor.run {
                self.wranglerConnected = (Self.readWranglerConfig()?.oauthToken != nil)
                if let email = parsed.email { self.wranglerEmail = email }
                if let acct = parsed.accountName { self.wranglerAccountName = acct }
            }
        }

        // 2. Vercel whoami
        if let vToken = Self.readVercelCLIToken() {
            if let user = await fetchVercelUserFromAPI(token: vToken) {
                await MainActor.run {
                    self.vercelCliConnected = true
                    self.vercelUsername = user
                }
            }
        }
    }

    nonisolated private static func parseWranglerWhoami(_ output: String) -> (email: String?, accountName: String?) {
        var email: String?
        var accountName: String?
        for line in output.components(separatedBy: .newlines) {
            if line.contains("@") && (line.contains("associated with the email") || line.contains("email")) {
                let words = line.split(separator: " ")
                for w in words where w.contains("@") {
                    email = String(w).trimmingCharacters(in: CharacterSet(charactersIn: ".,:;\"'()"))
                    break
                }
            }
            // Match markdown table row: │ Account Name │ account_id │
            if line.contains("│") {
                let cols = line.split(separator: "│").map { $0.trimmingCharacters(in: .whitespaces) }
                if cols.count >= 2, cols[0] != "Account Name", !cols[0].contains("─"), !cols[0].isEmpty {
                    accountName = cols[0]
                }
            }
        }
        return (email, accountName)
    }

    private func fetchVercelUserFromAPI(token: String) async -> String? {
        guard let url = URL(string: "https://api.vercel.com/v2/user") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let user = json["user"] as? [String: Any] else { return nil }
        return (user["username"] as? String) ?? (user["name"] as? String) ?? (user["email"] as? String)
    }

    // MARK: - Interactive Login Flows

    /// Launches Wrangler OAuth login in the user's browser and monitors `default.toml`
    func connectWrangler() {
        guard !isLoggingInWrangler else { return }
        isLoggingInWrangler = true
        statusMessage = "Ouverture de la connexion Cloudflare Wrangler…"

        let cmd: (path: String, args: [String])? = {
            if let w = Self.findExecutable(["wrangler"]) {
                return (w.path, ["login"])
            }
            if let npx = Self.findExecutable(["npx"]) {
                return (npx.path, ["--no-install", "wrangler", "login"])
            }
            return nil
        }()

        guard let cmd else {
            isLoggingInWrangler = false
            statusMessage = "❌ Wrangler / npx introuvable sur ce Mac."
            return
        }

        Task { [weak self] in
            let loginError = await Task.detached(priority: .userInitiated) {
                Self.runWranglerLoginProcessSync(path: cmd.path, args: cmd.args)
            }.value

            guard let self else { return }
            self.isLoggingInWrangler = false
            if let loginError {
                self.statusMessage = "❌ Erreur Wrangler : \(loginError)"
                return
            }
            self.refreshStatus(runWhoami: true)
            if Self.readWranglerConfig()?.oauthToken != nil {
                self.statusMessage = "✓ Cloudflare connecté via Wrangler."
                CloudflarePoller.shared.refreshNow()
            } else {
                self.statusMessage = "Connexion Wrangler annulée ou en attente."
            }
        }
    }

    private final class OnceFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false
        func tryFire() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if fired { return false }
            fired = true
            return true
        }
    }

    nonisolated private static func runWranglerLoginProcessSync(path: String, args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.environment = defaultEnv()
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe

        let once = OnceFlag()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty, let txt = String(data: chunk, encoding: .utf8) else { return }
            if let range = txt.range(of: #"https://dash\.cloudflare\.com[^\s]+"#, options: .regularExpression),
               once.tryFire(),
               let url = URL(string: String(txt[range])) {
                DispatchQueue.main.async { _ = NSWorkspace.shared.open(url) }
            }
        }

        do {
            try p.run()
            p.waitUntilExit()
            pipe.fileHandleForReading.readabilityHandler = nil
            return nil
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            return error.localizedDescription
        }
    }

    func disconnectWrangler() {
        for url in Self.wranglerConfigURLs {
            try? FileManager.default.removeItem(at: url)
        }
        wranglerConnected = false
        wranglerEmail = nil
        wranglerAccountName = nil
        AppState.shared.cloudflareDeployments = []
        AppState.shared.cloudflareWorkers = []
        statusMessage = "Session Wrangler déconnectée."
    }

    /// Imports active Vercel CLI token (`auth.json`) or opens Terminal to run `vercel login`.
    func connectVercelCLI() {
        if let token = Self.readVercelCLIToken() {
            isLoggingInVercel = true
            statusMessage = "Vérification de Vercel CLI…"
            Task {
                if let user = await fetchVercelUserFromAPI(token: token) {
                    self.vercelCliConnected = true
                    self.vercelUsername = user
                    self.vercelTeam = Self.readVercelCLICurrentTeam()
                    self.statusMessage = "✓ Vercel CLI connecté (\(user))."
                    VercelPoller.shared.refreshNow()
                } else {
                    self.launchVercelTerminalLogin()
                }
                self.isLoggingInVercel = false
            }
        } else {
            launchVercelTerminalLogin()
        }
    }

    private func launchVercelTerminalLogin() {
        guard let vercelExe = Self.findExecutable(["vercel"])?.path else {
            statusMessage = "❌ Vercel CLI introuvable (/opt/homebrew/bin/vercel)."
            return
        }
        isLoggingInVercel = true
        statusMessage = "Finalisez la connexion Vercel dans le Terminal…"
        let script = "tell application \"Terminal\" to do script \"'\(vercelExe)' login\""
        if let appleScript = NSAppleScript(source: script) {
            var err: NSDictionary?
            appleScript.executeAndReturnError(&err)
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))

        var ticks = 0
        loginMonitorTimer?.invalidate()
        loginMonitorTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                ticks += 1
                if Self.readVercelCLIToken() != nil {
                    timer.invalidate()
                    self.loginMonitorTimer = nil
                    self.isLoggingInVercel = false
                    self.refreshStatus(runWhoami: true)
                    self.statusMessage = "✓ Vercel CLI connecté."
                    VercelPoller.shared.refreshNow()
                } else if ticks > 80 {
                    timer.invalidate()
                    self.loginMonitorTimer = nil
                    self.isLoggingInVercel = false
                }
            }
        }
    }
}
