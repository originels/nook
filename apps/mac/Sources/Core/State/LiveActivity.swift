import Foundation

// MARK: - LiveActivity
// What an agent's event says, as lines for the "Code en direct" page: a command and its
// result, the lines of a file it read, what it searched… Pure: no file is read here.

struct LiveItem: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case edit, read, command, search, web, connector, agent, prompt, answer, waiting, error }

    let id: Int
    var kind: Kind
    var title: String
    /// The file it is about, "" for none.
    var path = ""
    /// What the right of the tab says: the path from the project's folder, else the state.
    var detail = ""
    var lines: [CodeLine] = []
    var date = Date()
    /// When it finished; nil for one that was already done when it appeared (an edit, an answer).
    var endedAt: Date? = nil
    /// Pairs a tool's result with its start; "" for an agent that gives no id.
    var callId = ""
    var isRunning = false
    var failed = false
    /// GitHub, Cloudflare…: its logo, what is sent there, and the page a click opens.
    var service: LiveService? = nil
    var operation: LiveService.Operation? = nil
    /// Every service the command reaches, so a process it starts is not shown twice.
    var operations: [LiveService.Operation] = []
    var link: URL? = nil
    /// Replaces "Terminé" when more is known.
    var status = ""
}

enum LiveActivity {
    static let maxLines = 120
    private static let maxText = 20_000

    struct Start: Equatable {
        var kind: LiveItem.Kind
        var title: String
        var path = ""
        var text = ""
        var service: LiveService? = nil
        var operations: [LiveService.Operation] = []
    }

    /// What to show when a tool starts. Nil for an edit (shown once made, with its lines) and
    /// for tools that say nothing to the user (task lists, questions).
    static func start(tool raw: String, input: [String: Any]) -> Start? {
        let tool = AgentEdits.canonicalTool(raw)
        func field(_ names: String...) -> String {
            for name in names {
                if let text = input[name] as? String, !text.isEmpty { return text }
                if let parts = input[name] as? [String], !parts.isEmpty { return parts.joined(separator: " ") }
            }
            return ""
        }
        switch tool {
        case "Bash":
            let command = field("command", "cmd", "CommandLine")
            guard !command.isEmpty else { return nil }
            let operations = LiveService.operations(command)
            let operation = operations.last
            return Start(kind: .command, title: operation?.title ?? "Terminal", text: "$ " + command,
                         service: operation?.service, operations: operations)
        case "Read":
            let path = AgentEdits.path(input) ?? field("AbsolutePath", "absolute_path", "path")
            return path.isEmpty ? nil : Start(kind: .read, title: (path as NSString).lastPathComponent, path: path)
        case "Grep", "Glob", "LS":
            let what = field("pattern", "query", "Query", "Pattern", "path", "DirectoryPath", "dir_path")
            return what.isEmpty ? nil : Start(kind: .search, title: oneLine(what))
        case "WebSearch":
            return Start(kind: .web, title: oneLine(field("query", "Query")))
        case "WebFetch":
            let url = field("url", "Url", "prompt")
            return Start(kind: .web, title: URL(string: url)?.host ?? oneLine(url))
        case "Task", "spawn_agent":
            return Start(kind: .agent, title: tr("Sous-agent"), text: field("description", "message", "prompt"))
        default:
            guard tool.hasPrefix("mcp__"), !tool.hasPrefix("mcp__ccd_") else { return nil }
            let parts = tool.dropFirst(5).components(separatedBy: "__")
            guard let action = parts.last, parts.count >= 2 else { return nil }
            // A connector can be known by a bare identifier only: its action says more.
            let server = UUID(uuidString: parts[0]) == nil ? parts[0].replacingOccurrences(of: "_", with: " ") + " · " : ""
            return Start(kind: .connector, title: server + action.replacingOccurrences(of: "_", with: " "),
                         service: LiveService.connector(parts[0]))
        }
    }

    // MARK: Results

    /// The text of a tool's result, whatever the agent calls it, and the number of its first line.
    static func result(_ payload: [String: Any], kind: LiveItem.Kind) -> (text: String, firstLine: Int) {
        for key in ["tool_response", "toolResult", "tool_result", "tool_output", "result"] {
            guard let value = payload[key] else { continue }
            let file = (value as? [String: Any])?["file"] as? [String: Any]
            let text = text(of: value)
            guard !text.isEmpty else { continue }
            // The end of a command's output says how it went; a file is read from its start.
            return (String(kind == .command ? text.suffix(maxText) : text.prefix(maxText)),
                    file?["startLine"] as? Int ?? 1)
        }
        return ("", 1)
    }

    private static func text(of value: Any, depth: Int = 0) -> String {
        if let text = value as? String {
            // Some agents send the result as JSON text.
            if depth == 0, text.hasPrefix("{"), let data = text.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let inner = self.text(of: object, depth: 1)
                if !inner.isEmpty { return inner }
            }
            return text
        }
        guard depth < 7 else { return "" }
        if let list = value as? [Any] {
            return list.prefix(60).map { text(of: $0, depth: depth + 1) }.filter { !$0.isEmpty }.joined(separator: "\n")
        }
        guard let object = value as? [String: Any] else { return "" }
        let output = ["stdout", "stderr"].compactMap { object[$0] as? String }.filter { !$0.isEmpty }
        if !output.isEmpty { return output.joined(separator: "\n") }
        if let title = object["title"] as? String, let url = object["url"] as? String { return "\(title) — \(url)" }
        for key in ["file", "content", "filenames", "results", "output", "text", "textResultForLlm", "llmContent",
                    "returnDisplay", "aggregated_output", "result"] {
            if let inner = object[key] {
                let text = text(of: inner, depth: depth + 1)
                if !text.isEmpty { return text }
            }
        }
        return ""
    }

    // MARK: Lines

    /// A file that was read: its lines, numbered and coloured.
    static func codeLines(_ text: String, path: String, firstLine: Int) -> [CodeLine] {
        guard !isPrivate(path) else { return lines(tr("Contenu masqué : ce fichier peut contenir des secrets.")) }
        let ext = (path as NSString).pathExtension.lowercased()
        return split(text).prefix(maxLines).enumerated().map { index, line in
            CodeLine(id: index, kind: .context, number: firstLine + index,
                     tokens: CodeLines.tokens(line, ext: ext), length: line.count)
        }
    }

    /// A command and what it answered; the end of it when it is long.
    static func commandLines(_ command: String, output: String, failed: Bool) -> [CodeLine] {
        var out = lines(command)
        guard !output.isEmpty else { return out }
        let hidden = isPrivate(command)
        let all = hidden ? [tr("Résultat masqué : il peut contenir des secrets.")] : split(output)
        if all.count > maxLines { out.append(CodeLine(id: out.count, kind: .gap, number: nil, tokens: [], length: 0)) }
        for line in all.suffix(maxLines) {
            out.append(CodeLine(id: out.count, kind: .context, number: nil,
                                tokens: [CodeToken(text: line, kind: failed ? .error : .comment)], length: line.count))
        }
        return out
    }

    static func lines(_ text: String, kind: CodeToken.Kind = .text) -> [CodeLine] {
        split(text).prefix(maxLines).enumerated().map { index, line in
            CodeLine(id: index, kind: .context, number: nil, tokens: [CodeToken(text: line, kind: kind)], length: line.count)
        }
    }

    private static func split(_ text: String) -> [String] {
        var lines = masked(text)
            .replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\t", with: "    ")
            .components(separatedBy: "\n")
            .map { String($0.prefix(300)) }
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        return lines
    }

    static func oneLine(_ text: String) -> String {
        String(masked(text).split(whereSeparator: \.isNewline).joined(separator: " ").prefix(120))
    }

    // MARK: Secrets

    private static let privateWords = [".env", "secret", "credential", "password", ".pem", ".key", "private_key",
                                       "api_key", "keychain", ".netrc", ".pgpass", "id_rsa", "id_ed25519",
                                       "find-generic-password", "printenv", "auth.json"]

    /// A file or a command whose content must not show up in the notch.
    static func isPrivate(_ text: String) -> Bool {
        let text = text.lowercased()
        return privateWords.contains { text.contains($0) }
    }

    /// Hides what looks like a key or a token.
    static func masked(_ text: String) -> String {
        text.replacingOccurrences(
            of: "(sk|pk|rk)[-_][A-Za-z0-9_-]{16,}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|xox[a-z]-[A-Za-z0-9-]{10,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{30,}|eyJ[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]*|(?<=://)[^\\s/@]+(?=@)|(?<=Bearer )[A-Za-z0-9._~+/-]{12,}",
            with: "••••••", options: .regularExpression)
    }
}
