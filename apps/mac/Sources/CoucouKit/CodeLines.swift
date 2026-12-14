import Foundation

// MARK: - CodeLines
// One file change as an editor shows it: numbered lines around the change, coloured by a
// small tokenizer, the old lines and the new ones. Pure, but for `readableText`, which
// reads the edited file to number its lines.

struct CodeToken: Equatable, Sendable {
    enum Kind: Sendable { case text, keyword, string, number, type, function, op, comment, error }
    var text: String
    var kind: Kind
}

struct CodeLine: Identifiable, Equatable, Sendable {
    enum Kind: Sendable { case context, added, removed, gap }
    var id: Int
    var kind: Kind
    var number: Int?
    var tokens: [CodeToken]
    var length: Int

    /// The first `count` characters, for a line being written.
    func prefix(_ count: Int) -> [CodeToken] {
        var left = count, out: [CodeToken] = []
        for token in tokens where left > 0 {
            out.append(token.text.count <= left ? token
                       : CodeToken(text: String(token.text.prefix(left)), kind: token.kind))
            left -= token.text.count
        }
        return out
    }
}

enum CodeLines {
    static let maxLines = 400
    private static let maxLength = 300

    static func lines(of diff: FileDiff) -> [CodeLine] {
        let ext = (diff.path as NSString).pathExtension.lowercased()
        var out: [CodeLine] = []
        for (index, hunk) in diff.hunks.enumerated() {
            if index > 0 { out.append(CodeLine(id: out.count, kind: .gap, number: nil, tokens: [], length: 0)) }
            for line in hunk.lines {
                guard out.count < maxLines else { return out }
                let kind: CodeLine.Kind = switch line.kind {
                case .context: .context
                case .added: .added
                case .removed: .removed
                }
                let number = line.kind == .removed ? line.origLine : line.newLine
                let text = String(line.text.replacingOccurrences(of: "\t", with: "    ").prefix(maxLength))
                out.append(CodeLine(id: out.count, kind: kind, number: number > 0 ? number : nil,
                                    tokens: tokens(text, ext: ext), length: text.count))
            }
        }
        return out
    }

    // MARK: Colours

    private static let keywords: Set<String> = [
        "import", "from", "export", "default", "const", "let", "var", "func", "function", "fn", "def",
        "return", "if", "else", "elif", "guard", "switch", "case", "for", "while", "in", "of", "do", "try",
        "catch", "except", "finally", "throw", "throws", "raise", "async", "await", "class", "struct",
        "enum", "protocol", "interface", "extension", "impl", "trait", "type", "public", "private",
        "static", "final", "override", "init", "self", "this", "super", "new", "nil", "null", "None",
        "true", "false", "True", "False", "break", "continue", "with", "as", "is", "and", "or", "not",
        "lambda", "yield", "package", "use", "mod", "pub", "mut", "match", "where", "some", "any",
        "weak", "lazy", "defer", "then", "fi", "done", "echo", "local", "void", "int", "bool", "string"
    ]
    private static let hashComments: Set<String> = ["py", "sh", "bash", "zsh", "yml", "yaml", "rb", "toml", "conf"]
    private static let plain: Set<String> = ["md", "txt", "log", "csv", ""]

    static func tokens(_ line: String, ext: String) -> [CodeToken] {
        if plain.contains(ext) { return line.isEmpty ? [] : [CodeToken(text: line, kind: .text)] }
        let c = Array(line)
        var out: [CodeToken] = [], i = 0
        func add(_ text: String, _ kind: CodeToken.Kind) {
            if let last = out.last, last.kind == kind { out[out.count - 1].text += text }
            else { out.append(CodeToken(text: text, kind: kind)) }
        }
        while i < c.count {
            let ch = c[i]
            if (ch == "/" && i + 1 < c.count && (c[i + 1] == "/" || c[i + 1] == "*"))
                || (ch == "#" && hashComments.contains(ext)) {
                add(String(c[i...]), .comment)
                break
            }
            if ch == "\"" || ch == "'" || ch == "`" {
                var j = i + 1
                while j < c.count, c[j] != ch { j += c[j] == "\\" ? 2 : 1 }
                j = min(j + 1, c.count)
                add(String(c[i..<j]), .string)
                i = j
            } else if ch.isNumber {
                var j = i + 1
                while j < c.count, c[j].isNumber || c[j].isLetter || c[j] == "_"
                        || (c[j] == "." && j + 1 < c.count && c[j + 1].isNumber) { j += 1 }
                add(String(c[i..<j]), .number)
                i = j
            } else if ch.isLetter || ch == "_" || ch == "$" || ch == "@" {
                var j = i + 1
                while j < c.count, c[j].isLetter || c[j].isNumber || c[j] == "_" { j += 1 }
                let word = String(c[i..<j])
                let kind: CodeToken.Kind
                if keywords.contains(word) || ch == "@" { kind = .keyword }
                else if word.count > 1, word == word.uppercased(), word.contains(where: \.isLetter) { kind = .number }
                else if j < c.count, c[j] == "(", !ch.isUppercase { kind = .function }
                else if ch.isUppercase { kind = .type }
                else { kind = .text }
                add(word, kind)
                i = j
            } else {
                add(String(ch), "=+-*/<>!&|?%^~".contains(ch) ? .op : .text)
                i += 1
            }
        }
        return out
    }
}

// MARK: - True line numbers

extension AgentEdits {

    /// Claude's own patch of the edit, with the file's real line numbers and the lines around.
    static func structuredDiff(_ payload: [String: Any], path: String) -> FileDiff? {
        guard let response = payload["tool_response"] as? [String: Any],
              let hunks = response["structuredPatch"] as? [[String: Any]], !hunks.isEmpty else { return nil }
        var diff = FileDiff(path: path, added: 0, removed: 0, hunks: [], tooLarge: false, isNewFile: false)
        for hunk in hunks {
            guard let lines = hunk["lines"] as? [String] else { continue }
            var old = hunk["oldStart"] as? Int ?? 1, new = hunk["newStart"] as? Int ?? 1
            var out: [DiffLine] = []
            for line in lines {
                let text = String(line.dropFirst())
                switch line.first {
                case "+": out.append(DiffLine(kind: .added, text: text, origLine: -1, newLine: new)); new += 1; diff.added += 1
                case "-": out.append(DiffLine(kind: .removed, text: text, origLine: old, newLine: -1)); old += 1; diff.removed += 1
                case "\\": break   // "\ No newline at end of file"
                default: out.append(DiffLine(kind: .context, text: text, origLine: old, newLine: new)); old += 1; new += 1
                }
            }
            diff.hunks.append(DiffHunk(origStart: 1, newStart: 1, lines: out))
        }
        return diff.added + diff.removed > 0 ? diff : nil
    }

    /// The edit as whole lines of the edited file `after`, with their numbers. Each replacement
    /// is undone in `after` to find what was there before. Nil when one cannot be found.
    static func located(input: [String: Any], path: String, after: String) -> FileDiff? {
        let edits = ["edits", "ReplacementChunks", "replacements"]
            .compactMap { input[$0] as? [[String: Any]] }.first { !$0.isEmpty }
        let changes = edits?.compactMap(replacement) ?? replacement(input).map { [$0] } ?? []
        guard !changes.isEmpty else { return nil }
        var before = after
        for change in changes.reversed() {
            guard !change.new.isEmpty, let range = before.range(of: change.new) else { return nil }
            before.replaceSubrange(range, with: change.old)
        }
        return wholeLines(before: before, after: after, path: path)
    }

    /// A patch's own lines, numbered by finding them in the edited file.
    static func numbered(_ diff: FileDiff, after: String) -> FileDiff {
        let file = after.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var diff = diff, from = 0
        for h in diff.hunks.indices {
            let now = diff.hunks[h].lines.filter { $0.kind != .removed }.map(\.text)
            guard !now.isEmpty, now.count <= file.count,
                  let at = (from...max(from, file.count - now.count)).first(where: {
                      $0 + now.count <= file.count && file[$0..<($0 + now.count)].elementsEqual(now)
                  }) else { continue }
            var line = at + 1
            for i in diff.hunks[h].lines.indices {
                if diff.hunks[h].lines[i].kind == .removed {
                    diff.hunks[h].lines[i].origLine = line
                } else {
                    diff.hunks[h].lines[i].newLine = line
                    line += 1
                }
            }
            from = at + now.count
        }
        return diff
    }

    static func wholeLines(before: String, after: String, path: String, context: Int = 3) -> FileDiff? {
        let old = before.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let new = after.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var head = 0
        while head < min(old.count, new.count), old[head] == new[head] { head += 1 }
        var tail = 0
        while tail < min(old.count, new.count) - head, old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
        // The change with `context` lines around it, then numbered from where it starts.
        let start = max(0, head - context), keep = max(0, tail - context)
        // A final "" keeps a last empty line, which the diff would drop.
        var diff = DiffEngine.fromEdit(old: old[start..<(old.count - keep)].joined(separator: "\n") + "\n",
                                       new: new[start..<(new.count - keep)].joined(separator: "\n") + "\n", path: path)
        guard !diff.tooLarge, diff.added + diff.removed > 0 else { return nil }
        for h in diff.hunks.indices {
            for i in diff.hunks[h].lines.indices {
                if diff.hunks[h].lines[i].origLine > 0 { diff.hunks[h].lines[i].origLine += start }
                if diff.hunks[h].lines[i].newLine > 0 { diff.hunks[h].lines[i].newLine += start }
            }
        }
        return diff
    }

    /// The edited file, to number its lines. Folders macOS guards with a permission prompt are
    /// left alone: those edits show without numbers rather than have Nook ask for access.
    static func readableText(at path: String, home: String = NSHomeDirectory()) -> String? {
        let path = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let guarded = ["Desktop", "Documents", "Downloads", "Library", "Pictures", "Movies", "Music"].map { "\(home)/\($0)/" }
        guard path.hasPrefix("/"), !path.hasPrefix("/Volumes/"), !guarded.contains(where: path.hasPrefix),
              let info = try? FileManager.default.attributesOfItem(atPath: path),
              info[.type] as? FileAttributeType == .typeRegular,
              let size = info[.size] as? Int, size <= 1_048_576 else { return nil }
        return try? String(contentsOfFile: path, encoding: .utf8)
    }
}
