import Foundation

// MARK: - LiveCodeFeed
// What the "Code en direct" page shows: the sessions at work, how far each one's turn is
// (Read, Edit, Bash, Done) and what it does. HookServer feeds it, in memory only.

/// The steps of a turn, in the order the page lists them.
enum LiveStep: Int, CaseIterable {
    case read, edit, bash, done

    var title: String {
        switch self {
        case .read: return "Read"
        case .edit: return "Edit"
        case .bash: return "Bash"
        case .done: return "Done"
        }
    }

    /// The step a tool belongs to; nil for one that is neither (a task list, a question).
    init?(tool: String) {
        let name = AgentEdits.canonicalTool(tool)
        if AgentEdits.isEditTool(name) { self = .edit; return }
        switch name {
        case "Read", "Grep", "Glob", "LS", "WebSearch", "WebFetch": self = .read
        case "Bash": self = .bash
        default: return nil
        }
    }
}

struct LiveSession: Identifiable, Equatable {
    let id: String
    /// The agent at work; "" for a command no agent started.
    var pill: String
    /// The app a command was started from (Terminal, an editor…), when no agent did.
    var app: String? = nil
    var step: LiveStep? = nil
    var passed: Set<LiveStep> = []
    var isWorking = false
    /// Set for a command seen on the Mac, outside any agent.
    var service: LiveService? = nil
    var lastActive: Date
    /// What it did last, oldest first.
    var items: [LiveItem] = []
    /// The steps the AI set itself, when it keeps a list (AgentPlan).
    var plan: [PlanStep] = []

    var provider: AIProviderID? { LiveCodeFeed.provider(for: pill) }
    /// A command typed in a terminal or started by an app, not by an agent.
    var isPlainCommand: Bool { service != nil && pill.isEmpty }

    mutating func reach(_ next: LiveStep) {
        if let step, step != next { passed.insert(step) }
        step = next
    }
}

/// Who started a command.
enum ServiceOrigin: Equatable, Sendable {
    /// An AI agent, by its pill.
    case agent(String)
    /// The app it was typed in or started from, by its path.
    case app(String)
    case unknown

    var logName: String {
        switch self {
        case .agent(let pill): return pill
        case .app(let path): return (path as NSString).lastPathComponent
        case .unknown: return "?"
        }
    }
}

/// How long the page stays once nothing happens any more.
struct CodeRest {
    static let delay: TimeInterval = 30 * 60
    var lastActive: Date

    func isOver(at now: Date, busy: Bool) -> Bool { !busy && now.timeIntervalSince(lastActive) >= Self.delay }
    /// Until the next look: the rest of the delay, or a minute when only a busy page holds it.
    func wait(from now: Date) -> TimeInterval { max(60, Self.delay - now.timeIntervalSince(lastActive) + 1) }
}

@MainActor
final class LiveCodeFeed: ObservableObject {
    static let shared = LiveCodeFeed()

    @Published private(set) var sessions: [LiveSession] = [] {
        didSet { if let latest = sessions.lazy.map(\.lastActive).max(), latest > rest.lastActive { noteActivity(latest) } }
    }
    @Published private(set) var shownId: String? = nil

    /// When the page leaves the notch, and when it comes back.
    private var rest = CodeRest(lastActive: UserDefaults.standard.object(forKey: "nook.code.lastActive") as? Date ?? .now)
    private var restCheck: DispatchWorkItem?
    private var lastSaved = Date.distantPast

    private var nextItemId = 0
    private var pickedId: String? = nil
    /// The past action being read: it stays, and its session with it, even finished.
    var heldItem: Int? = nil { didSet { if heldItem == nil, oldValue != nil { removeOldItems() } } }
    private var isHeld: Bool { heldItem != nil }
    /// Two sessions at work: the one on screen stays there until it is silent for this long.
    private static let hold: TimeInterval = 6
    private static let maxSessions = 12
    private static let maxItems = 30
    /// A finished action stays on screen this long, and so does a finished turn.
    static let afterglow: TimeInterval = 120
    /// A session that went silent without saying it ended (its app was closed) is dropped.
    private static let stale: TimeInterval = 15 * 60

    var shown: LiveSession? { sessions.first { $0.id == shownId } }
    var othersWorking: Int { sessions.filter { $0.id != shownId && $0.isWorking }.count }

    // MARK: Rest

    /// An agent or a command is at work: the page is there again at once.
    func noteActivity(_ date: Date = .now) {
        // Agents send several events a second.
        rest.lastActive = date
        if date.timeIntervalSince(lastSaved) > 30 {
            lastSaved = date
            UserDefaults.standard.set(date, forKey: "nook.code.lastActive")
        }
        if NotchLayout.shared.codeIsResting || restCheck == nil { checkRest() }
    }

    func checkRest() {
        restCheck?.cancel()
        let state = AppState.shared, layout = NotchLayout.shared
        let isRead = state.mode == .expanded && [.liveCode, .approval].contains(state.view)
        let busy = isRead || sessions.contains(where: \.isWorking)
        let resting = layout.hidesRestingCode && rest.isOver(at: .now, busy: busy)
        if layout.codeIsResting != resting { layout.codeIsResting = resting }
        if resting {
            restCheck = nil
            if state.view == .liveCode { state.view = .overview }
            return
        }
        guard layout.hidesRestingCode else { restCheck = nil; return }
        let work = DispatchWorkItem { [weak self] in self?.checkRest() }
        restCheck = work
        // On the clock, so that the time the Mac sleeps counts too.
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + rest.wait(from: .now), execute: work)
    }

    // MARK: Events

    func event(_ name: String, payload: [String: Any], session: String, pill: String, cwd: String,
               now: Date = Date()) {
        let id = "\(pill)|\(session)"
        guard ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "Stop", "StopFailure",
               "Interrupt", "SessionEnd"].contains(name) else { return }
        let index: Int
        if let found = sessions.firstIndex(where: { $0.id == id }) {
            index = found
        } else {
            guard name == "UserPromptSubmit" || name == "PreToolUse" else { return }
            index = open(id, pill: pill, now: now)
        }

        let tool = payload["tool_name"] as? String ?? ""
        var session = sessions[index]
        session.lastActive = now
        switch name {
        case "UserPromptSubmit":
            session.step = nil
            session.passed = []
            session.isWorking = true
            session.items = []
            // A list all done belonged to the last request.
            if session.plan.allSatisfy({ $0.status == .done }) { session.plan = [] }
            // Not the notes an app slips in as if the user had typed them.
            if let prompt = payload["prompt"] as? String, !prompt.isEmpty, !prompt.hasPrefix("<") {
                session.items = [item(.prompt, tr("Ta demande"), LiveActivity.lines(prompt))]
            }
        case "PreToolUse":
            if session.step == .done { session.step = nil; session.passed = [] }   // an agent that sends no prompt event
            if let step = LiveStep(tool: tool) { session.reach(step) }
            session.isWorking = true
            let input = AgentEdits.toolInput(payload)
            AgentPlan.apply(tool: tool, input: input, to: &session.plan)
            if let start = LiveActivity.start(tool: tool, input: input) {
                var new = item(start.kind, start.title, LiveActivity.lines(start.text))
                new.path = start.path.isEmpty || start.path.hasPrefix("/") || cwd.isEmpty ? start.path : "\(cwd)/\(start.path)"
                new.detail = new.path.isEmpty ? "" : Self.shortPath(new.path, cwd: projectFolder(cwd))
                new.callId = Self.callId(payload)
                new.isRunning = true
                new.service = start.service
                new.operations = start.operations
                new.operation = start.operations.last
                session.items = Array((session.items + [new]).suffix(Self.maxItems))
            }
        case "PostToolUse", "PostToolUseFailure":
            finish(tool: tool, payload: payload, failed: name == "PostToolUseFailure", in: &session)
        case "Stop":
            session.reach(.done)
            session.isWorking = false
            Self.settle(&session)
            let answer = payload["last_assistant_message"] as? String ?? payload["message"] as? String ?? ""
            if !answer.isEmpty { session.items.append(item(.answer, tr("Réponse"), LiveActivity.lines(answer))) }
        case "StopFailure":
            session.isWorking = false
            Self.settle(&session)
            let error = payload["error_details"] as? String ?? payload["error"] as? String ?? tr("L’IA s’est arrêtée sur une erreur.")
            var new = item(.error, tr("Erreur"), LiveActivity.lines(error, kind: .error))
            new.failed = true
            session.items.append(new)
        default:
            session.isWorking = false
            Self.settle(&session)
        }
        if sessions[index] != session { sessions[index] = session }
        removeOldItems(now: now)
        if session.isWorking { show(id, now: now) } else { clear(id, after: Self.afterglow) }
        sweepLater()
    }

    /// An agent waits for a permission Nook cannot give in its place: the page says so.
    func waiting(_ text: String, agent: String, session: String, pill: String, now: Date = Date()) {
        let id = "\(pill)|\(session)"
        let index = sessions.firstIndex { $0.id == id } ?? open(id, pill: pill, now: now)
        sessions[index].lastActive = now
        sessions[index].isWorking = true
        sessions[index].items.append(item(.waiting, tr("Autorisation demandée"),
                                          LiveActivity.lines([text, tr("Réponds dans %1$@.", agent)].filter { !$0.isEmpty }.joined(separator: "\n"))))
        pickedId = nil
        shownId = id
        sweepLater()
    }

    // MARK: Commands seen on the Mac

    /// True when an agent's own command already shows this one.
    func alreadyShows(_ operation: LiveService.Operation, now: Date = Date()) -> Bool {
        sessions.contains { session in
            session.service == nil && session.items.contains { item in
                item.operations.contains(operation)
                    && (item.isRunning || item.status == tr("En arrière-plan") || now.timeIntervalSince(session.lastActive) < 3)
            }
        }
    }

    /// A command typed in a terminal, or started by an app Nook is not linked to.
    func serviceStarted(_ operation: LiveService.Operation, command: String, folder: String, origin: ServiceOrigin,
                        now: Date = Date()) {
        let id = "service|\(operation.service.rawValue)|\(operation.title)"
        let index = sessions.firstIndex { $0.id == id } ?? open(id, pill: "", now: now)
        var new = item(.command, operation.title,
                       LiveActivity.lines("$ \(command)" + (folder.isEmpty ? "" : tr("\ndans %1$@", folder))))
        new.service = operation.service
        new.isRunning = true
        sessions[index].service = operation.service
        if case .agent(let pill) = origin { sessions[index].pill = pill } else { sessions[index].pill = "" }
        if case .app(let path) = origin { sessions[index].app = path } else { sessions[index].app = nil }
        sessions[index].passed = []
        sessions[index].step = .bash
        sessions[index].items = [new]
        sessions[index].lastActive = now
        sessions[index].isWorking = !operation.isOpenEnded
        if !isHeld || shown == nil {
            pickedId = nil
            shownId = id
        }
        if operation.isOpenEnded { clear(id, after: Self.afterglow) }
        sweepLater()
    }

    /// It ended. Only its own shell knows whether it worked, so the page does not say.
    func serviceEnded(_ operation: LiveService.Operation, now: Date = Date()) {
        let id = "service|\(operation.service.rawValue)|\(operation.title)"
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        Self.settle(&sessions[index])
        sessions[index].reach(.done)
        sessions[index].isWorking = false
        sessions[index].lastActive = now
        clear(id, after: Self.afterglow)
    }

    private func open(_ id: String, pill: String, now: Date) -> Int {
        if sessions.count >= Self.maxSessions,
           let oldest = sessions.filter({ $0.id != shownId }).min(by: { $0.lastActive < $1.lastActive }) {
            sessions.removeAll { $0.id == oldest.id }
        }
        sessions.append(LiveSession(id: id, pill: pill, lastActive: now))
        return sessions.count - 1
    }

    private func item(_ kind: LiveItem.Kind, _ title: String, _ lines: [CodeLine]) -> LiveItem {
        nextItemId += 1
        return LiveItem(id: nextItemId, kind: kind, title: title, lines: lines)
    }

    private static func callId(_ payload: [String: Any]) -> String {
        payload["tool_use_id"] as? String ?? payload["toolUseId"] as? String ?? payload["call_id"] as? String ?? ""
    }

    private static func settle(_ session: inout LiveSession) {
        for index in session.items.indices where session.items[index].isRunning {
            session.items[index].isRunning = false
            session.items[index].endedAt = Date()
        }
    }

    /// A tool answered: its result joins what it showed when it started.
    private func finish(tool: String, payload: [String: Any], failed: Bool, in session: inout LiveSession) {
        let input = AgentEdits.toolInput(payload)
        let call = Self.callId(payload)
        let start = LiveActivity.start(tool: tool, input: input)
        let error = payload["error"] as? String ?? ""
        let failed = failed || !error.isEmpty
        let match = session.items.lastIndex {
            $0.isRunning && (call.isEmpty ? start == nil || $0.kind == start?.kind : $0.callId == call)
        }
        guard let match else {
            // A refused or failed edit has nothing on screen yet.
            guard failed, AgentEdits.isEditTool(tool) else { return }
            var new = item(.error, AgentEdits.path(input).map { ($0 as NSString).lastPathComponent } ?? tr("Erreur"),
                           LiveActivity.lines(error.isEmpty ? tr("La modification a échoué.") : error, kind: .error))
            new.failed = true
            session.items = Array((session.items + [new]).suffix(Self.maxItems))
            return
        }
        session.items[match].isRunning = false
        session.items[match].endedAt = Date()
        session.items[match].failed = failed
        let item = session.items[match], id = session.id
        var (text, first) = LiveActivity.result(payload, kind: item.kind)
        if failed, !error.isEmpty { text = String(error.suffix(20_000)) }
        // Started in the background: the tool answers at once, the command goes on.
        let inBackground = (payload["tool_response"] as? [String: Any])?["backgroundTaskId"] is String
        if inBackground { session.items[match].status = tr("En arrière-plan") }
        var summary: [CodeLine] = []
        if let operation = item.operation, !inBackground {
            let outcome = LiveService.outcome(operation, output: text, failed: failed)
            session.items[match].service = outcome.service
            session.items[match].failed = outcome.failed
            session.items[match].status = outcome.status
            session.items[match].link = outcome.link
            summary = LiveActivity.lines(outcome.summary.joined(separator: "\n"), kind: .function)
        }
        guard !text.isEmpty else { return }
        let command = item.lines.map { $0.tokens.map(\.text).joined() }.joined(separator: "\n")
        let result = text
        Task.detached(priority: .userInitiated) {
            var lines: [CodeLine] = switch item.kind {
            case .command: LiveActivity.commandLines(command, output: result, failed: failed)
            case .read where !failed: LiveActivity.codeLines(result, path: item.path, firstLine: first)
            default: LiveActivity.lines(result, kind: failed ? .error : .text)
            }
            if !summary.isEmpty {
                lines = (summary + lines).enumerated().map { index, line in
                    var line = line
                    line.id = index
                    return line
                }
            }
            let shown = lines
            await MainActor.run { Self.shared.fill(item.id, of: id, with: shown) }
        }
    }

    private func fill(_ itemId: Int, of id: String, with lines: [CodeLine]) {
        guard let index = sessions.firstIndex(where: { $0.id == id }),
              let at = sessions[index].items.firstIndex(where: { $0.id == itemId }) else { return }
        sessions[index].items[at].lines = lines
    }

    // MARK: Leaving the page clean

    private func clear(_ id: String, after delay: TimeInterval) {
        guard let seen = sessions.first(where: { $0.id == id })?.lastActive else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, let session = self.sessions.first(where: { $0.id == id }),
                  !session.isWorking, session.lastActive == seen else { return }
            if self.isHeld, self.shownId == id { return self.clear(id, after: delay) }
            self.drop([id])
        }
    }

    private func drop(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        sessions.removeAll { ids.contains($0.id) }
        if let pickedId, ids.contains(pickedId) { self.pickedId = nil }
        if let shownId, ids.contains(shownId) {
            self.shownId = sessions.filter(\.isWorking).max { $0.lastActive < $1.lastActive }?.id
        }
    }

    /// Takes away what finished long enough ago. At work, the last action stays until another one
    /// comes: the page is never empty while the AI thinks.
    private func removeOldItems(now: Date = Date()) {
        for index in sessions.indices {
            let gone = Set(removable(sessions[index]).filter { now >= Self.end($0) }.map(\.id))
            if !gone.isEmpty { sessions[index].items.removeAll { gone.contains($0.id) } }
        }
    }

    private func removable(_ session: LiveSession) -> [LiveItem] {
        session.items.filter { !$0.isRunning && $0.id != heldItem && !(session.isWorking && $0.id == session.items.last?.id) }
    }

    private static func end(_ item: LiveItem) -> Date { (item.endedAt ?? item.date).addingTimeInterval(afterglow) }

    private var sweepPlanned = false

    /// One check a minute, or when the next action has to go, and only while a session is open.
    private func sweepLater() {
        guard !sweepPlanned, !sessions.isEmpty else { return }
        sweepPlanned = true
        let next = sessions.flatMap(removable).map { Self.end($0).timeIntervalSinceNow }.min() ?? 60
        DispatchQueue.main.asyncAfter(deadline: .now() + min(60, max(1, next))) { [weak self] in
            guard let self else { return }
            self.sweepPlanned = false
            let now = Date()
            self.drop(Set(self.sessions.filter { now.timeIntervalSince($0.lastActive) > Self.stale }.map(\.id)))
            self.removeOldItems(now: now)
            self.sweepLater()
        }
    }

    /// A file was changed. Numbering and colouring its lines happens off the main thread.
    func edited(_ diffs: [FileDiff], input: [String: Any], payload: [String: Any],
                session: String, pill: String, cwd: String) {
        let id = "\(pill)|\(session)"
        guard !diffs.isEmpty, sessions.contains(where: { $0.id == id }) else { return }
        let claude = diffs.count == 1 ? AgentEdits.structuredDiff(payload, path: diffs[0].path) : nil
        // Only the replaced texts leave the main actor, not the whole event.
        let replaced = claude == nil && diffs.count == 1 ? ReplacedText(input) : nil
        let project = projectFolder(cwd)
        let numbers = diffs.map { _ -> Int in nextItemId += 1; return nextItemId }
        Task.detached(priority: .userInitiated) {
            let edits = zip(diffs, numbers).map { diff, number -> LiveItem in
                let path = diff.path.hasPrefix("/") || cwd.isEmpty ? diff.path : "\(cwd)/\(diff.path)"
                var best = claude ?? diff
                if claude == nil, !diff.isNewFile, let after = AgentEdits.readableText(at: path) {
                    best = replaced.flatMap { AgentEdits.located(input: $0.input, path: path, after: after) }
                        ?? AgentEdits.numbered(diff, after: after)
                }
                let lines = LiveActivity.isPrivate(path)
                    ? LiveActivity.lines(tr("Contenu masqué : ce fichier peut contenir des secrets.")) : CodeLines.lines(of: best)
                return LiveItem(id: number, kind: .edit, title: (path as NSString).lastPathComponent, path: path,
                                detail: Self.shortPath(path, cwd: project), lines: lines)
            }
            await MainActor.run { Self.shared.add(edits, to: id) }
        }
    }

    private func add(_ edits: [LiveItem], to id: String) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        let all = (sessions[index].items + edits).sorted { $0.id < $1.id }
        sessions[index].items = Array(all.suffix(Self.maxItems))
    }

    // MARK: The session on screen

    private func show(_ id: String, now: Date) {
        guard id != shownId else { return }
        if isHeld, shown != nil { return }
        if let shown, shown.isWorking {
            if pickedId == shown.id { return }
            if now.timeIntervalSince(shown.lastActive) < Self.hold { return }
        }
        pickedId = nil
        shownId = id
    }

    /// Shows the next session at work.
    func showNext() {
        let working = sessions.filter { $0.isWorking || $0.id == shownId }
        guard working.count > 1, let at = working.firstIndex(where: { $0.id == shownId }) else { return }
        pickedId = working[(at + 1) % working.count].id
        shownId = pickedId
    }

    // MARK: Helpers

    private var projects: [String: String] = [:]

    /// The repository `cwd` is in, else `cwd`: an agent that enters a subfolder stays in its project.
    private func projectFolder(_ cwd: String) -> String {
        guard cwd.hasPrefix("/") else { return cwd }
        if let known = projects[cwd] { return known }
        let home = NSHomeDirectory()
        var folder = cwd, found = cwd
        while folder.count > 1, folder != home {
            if FileManager.default.fileExists(atPath: folder + "/.git") { found = folder; break }
            folder = (folder as NSString).deletingLastPathComponent
        }
        if projects.count > 200 { projects = [:] }
        projects[cwd] = found
        return found
    }

    nonisolated static func shortPath(_ path: String, cwd: String) -> String {
        if !cwd.isEmpty, path.hasPrefix(cwd + "/") { return String(path.dropFirst(cwd.count + 1)) }
        return path.split(separator: "/").suffix(2).joined(separator: "/")
    }

    /// The usage counter that goes with an agent; nil for one whose usage Nook cannot read.
    nonisolated static func provider(for id: String) -> AIProviderID? {
        let id = id.lowercased()
        if id.contains("claude")      { return .claude }
        if id.contains("codex")       { return .codex }
        if id.contains("cursor")      { return .cursor }
        if id.contains("antigravity") { return .antigravity }
        if id.contains("gemini")      { return .geminiCLI }
        if id.contains("copilot")     { return .copilot }
        return nil
    }
}

/// The old and new texts of an edit, whatever the agent calls them.
private struct ReplacedText: Sendable {
    let pairs: [[String: String]]

    init?(_ input: [String: Any]) {
        let edits = ["edits", "ReplacementChunks", "replacements"]
            .compactMap { input[$0] as? [[String: Any]] }.first { !$0.isEmpty }
        let changes = edits?.compactMap(AgentEdits.replacement) ?? AgentEdits.replacement(input).map { [$0] } ?? []
        guard !changes.isEmpty else { return nil }
        pairs = changes.map { ["old_string": $0.old, "new_string": $0.new] }
    }

    var input: [String: Any] { ["edits": pairs] }
}
