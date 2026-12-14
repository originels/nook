import Foundation

/// Finds command-line tools (brew, ollama, docker…) and builds an environment to run them in.
enum ShellTools {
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
}
