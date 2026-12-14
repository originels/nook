import Foundation

// MARK: - LiveService
// The commands that act on an online service: a push to GitHub, a Cloudflare deployment, a
// Stripe or Resend command… The code page and the closed notch show them with the service's
// logo and what came of them, read from the command and its output only: no account, no key,
// no network. Pure.

enum LiveService: String, CaseIterable, Sendable {
    case github, git, cloudflare, vercel, netlify, stripe, resend, supabase, firebase, docker, npm, railway,
         fly, heroku, aws, gcloud, azure, terraform, expo, prisma, shopify, neon, turso, sentry, convex

    var name: String {
        switch self {
        case .github: return "GitHub"
        case .git: return "Git"
        case .cloudflare: return "Cloudflare"
        case .vercel: return "Vercel"
        case .netlify: return "Netlify"
        case .stripe: return "Stripe"
        case .resend: return "Resend"
        case .supabase: return "Supabase"
        case .firebase: return "Firebase"
        case .docker: return "Docker"
        case .npm: return "npm"
        case .railway: return "Railway"
        case .fly: return "Fly.io"
        case .heroku: return "Heroku"
        case .aws: return "AWS"
        case .gcloud: return "Google Cloud"
        case .azure: return "Azure"
        case .terraform: return "Terraform"
        case .expo: return "Expo"
        case .prisma: return "Prisma"
        case .shopify: return "Shopify"
        case .neon: return "Neon"
        case .turso: return "Turso"
        case .sentry: return "Sentry"
        case .convex: return "Convex"
        }
    }

    /// The command-line tools of each service.
    private static let tools: [String: LiveService] = [
        "git": .github, "gh": .github, "wrangler": .cloudflare, "cloudflared": .cloudflare,
        "vercel": .vercel, "vc": .vercel, "netlify": .netlify, "ntl": .netlify, "netlify-cli": .netlify,
        "stripe": .stripe, "resend": .resend, "resend-cli": .resend, "supabase": .supabase,
        "firebase": .firebase, "firebase-tools": .firebase, "docker": .docker,
        "npm": .npm, "pnpm": .npm, "yarn": .npm, "bun": .npm, "railway": .railway, "fly": .fly, "flyctl": .fly,
        "heroku": .heroku, "aws": .aws, "gcloud": .gcloud, "az": .azure, "terraform": .terraform, "tofu": .terraform,
        "eas": .expo, "eas-cli": .expo, "prisma": .prisma, "shopify": .shopify, "neon": .neon, "neonctl": .neon,
        "turso": .turso, "sentry-cli": .sentry, "convex": .convex,
    ]

    /// Where `curl` talks to a service directly.
    private static let hosts: [(String, LiveService)] = [
        ("api.stripe.com", .stripe), ("api.resend.com", .resend), ("api.cloudflare.com", .cloudflare),
        ("api.vercel.com", .vercel), ("api.github.com", .github), ("api.netlify.com", .netlify),
        ("api.supabase.com", .supabase), ("supabase.co", .supabase), ("sentry.io", .sentry),
    ]

    static func isTool(_ name: String) -> Bool { tools[name] != nil || name == "curl" }

    /// The service a connector belongs to, from its name.
    static func connector(_ name: String) -> LiveService? {
        let name = name.lowercased()
        return allCases.first { $0 != .git && $0 != .fly && $0 != .neon && name.contains($0.rawValue) }
    }

    struct Operation: Equatable, Sendable {
        var service: LiveService
        var title: String
        var isPush = false
        /// Runs until it is stopped (a local server, a listener): it has no result to wait for.
        var isOpenEnded = false
    }

    struct Outcome: Equatable, Sendable {
        var service: LiveService
        /// What happened, in a few words; "" when the output does not say.
        var summary: [String] = []
        var status = ""
        var failed = false
        var link: URL? = nil
    }

    // MARK: The command

    /// What a shell command sends online; the last such step of a chain. Nil for any other.
    static func operation(_ command: String) -> Operation? {
        operations(command).last
    }

    /// Every such step of a chain.
    static func operations(_ command: String) -> [Operation] {
        steps(command).compactMap(operation(words:))
    }

    /// The words of each command of a chain, without the text of heredocs.
    private static func steps(_ command: String) -> [[String]] {
        var lines: [String] = [], end: String? = nil
        for line in command.components(separatedBy: "\n") {
            if let marker = end {
                if line.trimmingCharacters(in: .whitespaces) == marker { end = nil }
                continue
            }
            lines.append(line)
            if let match = line.range(of: "<<-?\\s*['\"]?[A-Za-z_]+", options: .regularExpression) {
                end = String(line[match].drop { !($0.isLetter || $0 == "_") })
            }
        }
        // Cut where the shell does, outside quotes.
        var out: [[String]] = [], words: [String] = [], word = "", quote: Character? = nil
        func endWord() { if !word.isEmpty { words.append(word); word = "" } }
        func endStep() { endWord(); if !words.isEmpty { out.append(words); words = [] } }
        for character in lines.joined(separator: "\n").replacingOccurrences(of: "\\\n", with: " ") {
            if let open = quote {
                if character == open { quote = nil } else { word.append(character) }
            } else if character == "'" || character == "\"" {
                quote = character
            } else if "\n;&|(){}".contains(character) {
                endStep()
            } else if character.isWhitespace {
                endWord()
            } else {
                word.append(character)
            }
        }
        endStep()
        return out
    }

    /// What one command does online, from its words (a shell step, or a process's arguments).
    static func operation(words: [String]) -> Operation? {
        var words = words[...]
        // VAR=x sudo npx --yes wrangler@4 deploy → wrangler deploy
        let skips: Set<String> = ["sudo", "env", "time", "command", "exec", "npx", "bunx", "pnpx", "dlx", "nohup",
                                  "then", "do", "if", "!"]
        while let first = words.first {
            if skips.contains((first as NSString).lastPathComponent) || (first.hasPrefix("-") && first != words.last)
                || first.range(of: "^[A-Za-z_][A-Za-z0-9_]*=", options: .regularExpression) != nil {
                words = words.dropFirst()
            } else if ["npm", "pnpm", "yarn", "bun"].contains(first), let next = words.dropFirst().first,
                      ["exec", "dlx", "x"].contains(next) {
                words = words.dropFirst(2)
            } else if ["pnpm", "yarn", "bun"].contains(first), let next = words.dropFirst().first,
                      let service = tools[next], service != .npm {
                words = words.dropFirst()
            } else { break }
        }
        guard let first = words.first else { return nil }
        let tool = ((first as NSString).lastPathComponent).components(separatedBy: "@")[0]
        let rest = Array(words.dropFirst())
        if tool == "curl" { return request(rest) }
        guard let service = tools[tool],
              !rest.contains(where: { ["--help", "-h", "--version", "-v", "-V", "--dry-run"].contains($0) }) else { return nil }
        if tool == "git" { return git(rest) }

        // Only plain words: never a value, a name or a key that follows an option.
        let verbs = Array(rest.filter {
            $0.count <= 24 && $0.range(of: "^[a-z][a-z:-]*$", options: .regularExpression) != nil
        }.prefix(2))
        let verb = verbs.first ?? ""
        if ["help", "version", "completion", "completions", "whoami", "mcp", "lsp", "telemetry"].contains(verb) { return nil }
        switch service {
        case .github:
            // What only reads is asked all day long by editors and agents.
            let reads: Set<String> = ["auth", "api", "status", "alias", "config", "extension", "search", "copilot", "browse", ""]
            let looks: Set<String> = ["view", "list", "status", "diff", "checks", "watch"]
            if reads.contains(verb) || looks.contains(verbs.last ?? "") { return nil }
            let names = ["pr create": "Pull request", "pr merge": "Fusion", "release create": tr("Nouvelle version"),
                         "repo create": tr("Nouveau dépôt"), "issue create": tr("Nouvelle issue"), "workflow run": tr("Action lancée"),
                         "repo clone": "Clone"]
            let title = verbs.joined(separator: " ")
            return Operation(service: .github, title: names[title] ?? title)
        case .docker:
            guard ["push", "pull", "build", "buildx", "compose"].contains(verb) else { return nil }
        case .npm:
            guard verb == "publish" else { return nil }
        case .terraform:
            guard ["apply", "destroy", "plan", "init", "import"].contains(verb) else { return nil }
        case .aws, .gcloud, .azure:
            // Credential helpers call these in the background.
            if ["configure", "config", "auth", "sts", "info", "components", "ecr", "account", ""].contains(verb) { return nil }
        case .vercel:
            if verb.isEmpty { return Operation(service: .vercel, title: tr("Déploiement")) }
        default:
            if verb.isEmpty { return nil }
        }
        if ["deploy", "up"].contains(verb) || (verbs.count == 2 && verbs[1] == "deploy")
            || (service == .cloudflare && verb == "publish") {
            return Operation(service: service, title: service == .docker ? verbs.joined(separator: " ") : tr("Déploiement"))
        }
        if verb == "publish" { return Operation(service: service, title: tr("Publication")) }
        if service == .resend, verb == "emails", verbs.last == "send" { return Operation(service: service, title: tr("Envoi d’e-mail")) }
        let openEnded: Set<String> = ["dev", "listen", "tunnel", "tail", "logs", "log", "serve", "start", "watch", "studio"]
        return Operation(service: service, title: verbs.joined(separator: " "),
                         isOpenEnded: verbs.contains { openEnded.contains($0) })
    }

    private static func git(_ rest: [String]) -> Operation? {
        var index = 0
        while index < rest.count, rest[index].hasPrefix("-") { index += ["-C", "-c"].contains(rest[index]) ? 2 : 1 }
        guard index < rest.count else { return nil }
        switch rest[index] {
        case "push": return rest.contains("-n") ? nil : Operation(service: .github, title: "Push", isPush: true)
        case "pull": return Operation(service: .github, title: "Pull")
        case "clone": return Operation(service: .github, title: "Clone")
        default: return nil   // commit, status…: nothing leaves the Mac
        }
    }

    /// `curl https://api.resend.com/emails`: the service behind the address.
    private static func request(_ words: [String]) -> Operation? {
        for word in words {
            guard word.hasPrefix("https://"), let url = URL(string: word), let host = url.host?.lowercased(),
                  let service = hosts.first(where: { host == $0.0 || host.hasSuffix("." + $0.0) })?.1 else { continue }
            let sendsMail = service == .resend && url.path.hasPrefix("/emails")
            return Operation(service: service, title: sendsMail ? tr("Envoi d’e-mail") : tr("Appel API"))
        }
        return nil
    }

    // MARK: A running process

    /// The words of a process as its user typed them: `node …/node_modules/wrangler/bin/x.js deploy`
    /// is `wrangler deploy`.
    static func words(ofProcess arguments: [String]) -> [String] {
        guard let first = arguments.first else { return [] }
        // npm writes its whole command in its name.
        if first.hasPrefix("npm ") { return first.components(separatedBy: " ") }
        let name = (first as NSString).lastPathComponent.lowercased()
        guard ["node", "bun", "deno", "ruby"].contains(name) || name.hasPrefix("python") else { return arguments }
        let rest = Array(arguments.dropFirst().drop { $0.hasPrefix("-") })
        guard let script = rest.first else { return name == "bun" ? arguments : [] }
        var tool = (script as NSString).lastPathComponent
        for ending in [".js", ".mjs", ".cjs", ".py"] where tool.hasSuffix(ending) { tool = String(tool.dropLast(ending.count)) }
        if tools[tool] == nil, let range = script.range(of: "/node_modules/", options: .backwards) {
            let parts = script[range.upperBound...].split(separator: "/").map(String.init)
            // "@stripe/mcp" is not the "stripe" tool: a scoped package keeps its whole name.
            tool = parts.first?.hasPrefix("@") == true ? parts.prefix(2).joined(separator: "/") : parts.first ?? tool
            if tool.contains("/") { return [] }
        }
        if name == "bun", tools[tool] == nil { return arguments }
        return tools[tool] == nil ? [] : [tool] + rest.dropFirst()
    }

    // MARK: The result

    static func outcome(_ operation: Operation, output: String, failed: Bool) -> Outcome {
        var out = Outcome(service: operation.service, failed: failed)
        guard operation.isPush else {
            out.link = link(in: output, for: operation.service)
            if let link = out.link, !failed { out.summary = [link.absoluteString] }
            return out
        }
        // "To https://github.com/me/app.git"; the address can hold a password: only its path is kept.
        var repository = ""
        if let to = first("(?m)^To (\\S+)", in: output) {
            let address = to[0]
            if let path = first("github\\.com[:/]+([\\w.-]+/[\\w.-]+)", in: address) {
                repository = path[0].hasSuffix(".git") ? String(path[0].dropLast(4)) : path[0]
                out.summary.append(repository)
            } else {
                out.service = .git
            }
        }
        // A push piped into another command hides its failure: the output tells.
        if output.range(of: "\\[(remote )?rejected\\]|(?m)^fatal: |error: failed to push", options: .regularExpression) != nil {
            out.failed = true
            out.status = tr("Refusé")
        } else if let moved = first("([0-9a-f]{7,40})\\.{2,3}([0-9a-f]{7,40})\\s+(\\S+)\\s+->\\s+(\\S+)", in: output) {
            out.summary.append("\(moved[2]) → \(moved[3])   \(moved[0].prefix(7)) → \(moved[1].prefix(7))")
            out.status = failed ? "" : tr("Envoyé")
            if !repository.isEmpty { out.link = URL(string: "https://github.com/\(repository)/commit/\(moved[1])") }
        } else if let new = first("\\[new (?:branch|tag)\\]\\s+(\\S+)\\s+->", in: output) {
            out.summary.append(tr("Nouveau : %1$@", new[0]))
            out.status = failed ? "" : tr("Envoyé")
            if !repository.isEmpty { out.link = URL(string: "https://github.com/\(repository)") }
        } else if output.contains("Everything up-to-date") {
            out.status = tr("Déjà à jour")
        }
        return out
    }

    /// The last address of the service's own domains in the output: a click opens it.
    private static func link(in output: String, for service: LiveService) -> URL? {
        let hosts: [String] = switch service {
        case .github: ["github.com"]
        case .cloudflare: ["workers.dev", "pages.dev"]
        case .vercel: ["vercel.app"]
        case .netlify: ["netlify.app"]
        case .supabase: ["supabase.com"]
        case .firebase: ["web.app"]
        case .fly: ["fly.dev"]
        case .railway: ["railway.app"]
        case .expo: ["expo.dev"]
        default: []
        }
        guard let regex = try? NSRegularExpression(pattern: "https://[^\\s\"'<>)\\]]+") else { return nil }
        let whole = NSRange(output.startIndex..., in: output)
        return regex.matches(in: output, range: whole).reversed().lazy
            .compactMap { Range($0.range, in: output).flatMap { URL(string: String(output[$0])) } }
            .first { url in
                guard let host = url.host?.lowercased(), url.user == nil else { return false }
                return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
            }
    }

    private static func first(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }
}
