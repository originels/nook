import Foundation

// MARK: - AgentEdits
// Every agent names its tools and their fields its own way. This reads them all the same:
// which common tool a name stands for, and the file changes an edit call carries.
// Pure: no app state, no file access.

enum AgentEdits {

    // MARK: Tool names

    /// The common name ("Edit", "Bash"…) of an agent's tool, or the name itself if unknown.
    static func canonicalTool(_ name: String) -> String {
        toolNames[name.lowercased()] ?? name
    }

    /// True for the tools that change a file.
    static func isEditTool(_ name: String) -> Bool {
        editTools.contains(canonicalTool(name))
    }

    private static let editTools: Set<String> = ["Edit", "MultiEdit", "Write", "NotebookEdit", "apply_patch"]

    private static let toolNames: [String: String] = {
        let groups: [String: [String]] = [
            "Bash": ["bash", "shell", "run_shell_command", "run_command", "run_terminal_cmd",
                     "run_terminal_command", "exec_command", "execute_command", "local_shell",
                     "terminal", "powershell"],
            "Read": ["read", "read_file", "view_file", "view", "read_many_files"],
            "Write": ["write", "write_file", "write_to_file", "create", "create_file"],
            "Edit": ["edit", "edit_file", "replace", "replace_file_content", "str_replace",
                     "str_replace_editor", "str_replace_based_edit_tool", "search_replace"],
            "MultiEdit": ["multiedit", "multi_edit", "multi_replace_file_content"],
            "apply_patch": ["apply_patch", "applypatch", "patch"],
            "NotebookEdit": ["notebookedit", "edit_notebook"],
            "Grep": ["grep", "grep_search", "search_file_content", "codebase_search", "search_files"],
            "Glob": ["glob", "find_by_name", "file_search"],
            "LS": ["ls", "list", "list_dir", "list_directory"],
            "WebSearch": ["websearch", "web_search", "google_web_search", "search_web"],
            "WebFetch": ["webfetch", "web_fetch", "read_url_content", "fetch"],
            "TodoWrite": ["todowrite", "todo_write", "write_todos"],
            "Task": ["task", "agent"],
        ]
        var flat: [String: String] = [:]
        for (common, names) in groups { for name in names { flat[name] = common } }
        return flat
    }()

    // MARK: Fields

    /// The tool's arguments: a dictionary, or the same thing sent as JSON text (Copilot).
    static func toolInput(_ payload: [String: Any]) -> [String: Any] {
        for key in ["tool_input", "toolArgs"] {
            if let input = payload[key] as? [String: Any], !input.isEmpty { return input }
            if let text = payload[key] as? String, let data = text.data(using: .utf8),
               let input = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { return input }
        }
        return [:]
    }

    static func path(_ input: [String: Any]) -> String? {
        first(input, ["file_path", "filePath", "path", "Path", "TargetFile", "target_file",
                      "AbsolutePath", "absolute_path", "FilePath", "notebook_path", "filename"])
    }

    private static func first(_ input: [String: Any], _ keys: [String]) -> String? {
        for key in keys { if let value = input[key] as? String, !value.isEmpty { return value } }
        return nil
    }

    /// The text taken out and the text put in, whatever the agent calls them.
    static func replacement(_ input: [String: Any]) -> (old: String, new: String)? {
        let pairs = [("old_string", "new_string"), ("oldString", "newString"), ("old_str", "new_str"),
                     ("Target", "Replacement"), ("TargetContent", "ReplacementContent"),
                     ("old_text", "new_text"), ("oldText", "newText")]
        for (oldKey, newKey) in pairs {
            let old = input[oldKey] as? String, new = input[newKey] as? String
            if old != nil || new != nil { return (old ?? "", new ?? "") }
        }
        return nil
    }

    // MARK: Diffs

    /// The file changes of one tool call, one FileDiff per file. Empty for any other tool.
    static func diffs(tool: String, input: [String: Any]) -> [FileDiff] {
        guard isEditTool(tool) else { return [] }
        // Codex and OpenCode send a patch; Hermes' "patch" tool sends either a patch or a replacement.
        if let patch = first(input, ["patch", "patchText", "patch_text", "input", "command"]),
           patch.contains("*** Begin Patch") {
            return patchDiffs(patch)
        }
        guard let path = path(input) else { return [] }

        // Several replacements in one file.
        for key in ["edits", "ReplacementChunks", "replacements"] {
            guard let edits = input[key] as? [[String: Any]], !edits.isEmpty else { continue }
            return keep([merged(edits.compactMap(replacement), path: path)])
        }
        if let change = replacement(input) {
            return keep([DiffEngine.fromEdit(old: change.old, new: change.new, path: path)])
        }
        if let content = first(input, ["content", "Content", "contents", "CodeContent", "file_text",
                                       "fileText", "new_source"]) {
            return keep([DiffEngine.fromNew(content: content, path: path)])
        }
        return []
    }

    private static func keep(_ diffs: [FileDiff]) -> [FileDiff] {
        diffs.filter { $0.added > 0 || $0.removed > 0 }
    }

    private static func merged(_ changes: [(old: String, new: String)], path: String) -> FileDiff {
        var out = FileDiff(path: path, added: 0, removed: 0, hunks: [], tooLarge: false, isNewFile: false)
        for change in changes {
            let diff = DiffEngine.fromEdit(old: change.old, new: change.new, path: path)
            out.added += diff.added
            out.removed += diff.removed
            out.hunks += diff.hunks
            out.tooLarge = out.tooLarge || diff.tooLarge
        }
        return out
    }

    /// Reads the "*** Begin Patch" format: lines already marked "+", "-" or " ".
    static func patchDiffs(_ patch: String) -> [FileDiff] {
        var out: [FileDiff] = []
        var current: FileDiff? = nil
        var lines: [DiffLine] = []

        func closeHunk() {
            if !lines.isEmpty { current?.hunks.append(DiffHunk(origStart: 1, newStart: 1, lines: lines)) }
            lines = []
        }
        func closeFile() {
            closeHunk()
            if var diff = current {
                let all = diff.hunks.reduce(0) { $0 + $1.lines.count }
                if all > FileDiff.maxLines { diff.hunks = []; diff.tooLarge = true }
                out.append(diff)
            }
            current = nil
        }

        for raw in patch.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if raw.hasPrefix("*** Update File: ") || raw.hasPrefix("*** Add File: ") {
                closeFile()
                let isNew = raw.hasPrefix("*** Add File: ")
                let name = raw.dropFirst(isNew ? 14 : 17).trimmingCharacters(in: .whitespaces)
                current = FileDiff(path: name, added: 0, removed: 0, hunks: [], tooLarge: false, isNewFile: isNew)
            } else if raw.hasPrefix("*** Move to: ") {
                current?.path = raw.dropFirst(13).trimmingCharacters(in: .whitespaces)
            } else if raw.hasPrefix("*** End of File") {
                continue
            } else if raw.hasPrefix("*** ") {
                closeFile()   // another file's header without lines, or the end
            } else if raw.hasPrefix("@@") {
                closeHunk()
            } else if current != nil {
                let text = String(raw.dropFirst())
                switch raw.first {
                case "+":
                    current?.added += 1
                    lines.append(DiffLine(kind: .added, text: text, origLine: -1, newLine: -1))
                case "-":
                    current?.removed += 1
                    lines.append(DiffLine(kind: .removed, text: text, origLine: -1, newLine: -1))
                case " ":
                    lines.append(DiffLine(kind: .context, text: text, origLine: -1, newLine: -1))
                default:
                    break
                }
            }
        }
        closeFile()
        return keep(out)
    }

    // MARK: Calls waiting for their result

    /// Some agents (OpenCode, Hermes) send an edit's content before it runs and only the tool's
    /// name after. The content is kept from one to the other, per session.
    struct Pending {
        private var calls: [String: [[String: Any]]] = [:]
        private static let maxPerTool = 8

        private func key(_ session: String, _ tool: String) -> String { "\(session)\u{1F}\(tool)" }

        mutating func begin(session: String, tool: String, input: [String: Any]) {
            guard AgentEdits.isEditTool(tool), !input.isEmpty else { return }
            var queue = calls[key(session, tool)] ?? []
            queue.append(input)
            if queue.count > Self.maxPerTool { queue.removeFirst() }
            calls[key(session, tool)] = queue
        }

        /// The finished call's content: what the event carries, else what was kept.
        mutating func end(session: String, tool: String, input: [String: Any]) -> [String: Any] {
            let k = key(session, tool)
            guard var queue = calls[k], !queue.isEmpty else { return input }
            let at = input.isEmpty ? 0
                : queue.firstIndex { NSDictionary(dictionary: $0).isEqual(to: input) } ?? 0
            let kept = queue.remove(at: at)
            calls[k] = queue.isEmpty ? nil : queue
            return input.isEmpty ? kept : input
        }

        mutating func clear(session: String) {
            calls = calls.filter { !$0.key.hasPrefix("\(session)\u{1F}") }
        }
    }
}
