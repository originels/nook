import Foundation
import Darwin
import AppKit
import SwiftUI
import CryptoKit

// MARK: - HookServer
// Listens on a Unix domain socket for events from nb-hook (Claude Code hooks).
// Thread-safe: socket I/O on background threads, state updates dispatched to main queue.

final class HookServer: @unchecked Sendable {
    static let shared = HookServer()

    // Support directory paths
    static var supportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Nook")
    }
    static var socketPath: String {
        #if APPSTORE
        // Container home root keeps path ≤ 103 bytes (sun_path limit on macOS is 104 incl. NUL)
        return NSHomeDirectory() + "/nb.sock"
        #else
        return supportDir.appendingPathComponent("nb.sock").path
        #endif
    }
    // hookScriptPath is only used by the non-App Store build.
    // App Store build derives the command from the panel-selected claudeURL in buildHooksData(claudeURL:).
    static var hookScriptPath: String { supportDir.appendingPathComponent("nb-hook").path }

    // No approval blocking state — notch is notification-only, user answers in VS Code

    static let maxPayload = 1_048_576          // 1 MB — reject oversized messages
    static let receiveTimeoutSeconds: Int = 5   // SO_RCVTIMEO on client sockets
    static let maxConnections = 32              // concurrent connection ceiling

    var serverFD: Int32 = -1
    let connectionLock = NSLock()
    var connectionCount = 0
    /// Permission requests waiting for a click, oldest first; the head is on the card.
    /// Each one holds its nb-hook connection open until it is answered or dropped.
    var approvals = ApprovalQueue()
    /// One read source per queued request: it notices the client hanging up, and its
    /// cancel handler is the only place the request's fd is closed.
    var approvalSources: [UUID: any DispatchSourceRead] = [:]
    /// AskUserQuestions waiting for an answer, oldest first, one per session; the head is on
    /// the card. Each one holds its nb-hook connection open until it is answered or dropped.
    var questions = QuestionQueue()
    /// One read source per waiting question: it notices the client hanging up, and its
    /// cancel handler is the only place the question's fd is closed.
    var questionSources: [UUID: any DispatchSourceRead] = [:]
    var shownQuestion: UUID? = nil            // the question the card shows

    /// True when a real nb-hook connection is holding the approval fd open.
    @MainActor var hasRealPendingApproval: Bool { !approvals.isEmpty }
    /// True when a real nb-hook connection is holding a question fd open.
    @MainActor var hasRealPendingQuestion: Bool { !questions.isEmpty }
    var focusBeforeQuestion: String? = nil    // saved focus to restore after question
    var activeSessionId: String? = nil        // current Claude Code session
    var focusBeforeApproval: String? = nil    // saved focus to restore after approval
    /// The notch was closed when the first request opened it: it closes again once the last one is answered.
    var closedBeforeApproval = false
    var focusBeforeAlert: String? = nil       // saved focus while another pill's card shows
    var alertPill: String? = nil              // the pill that took the focus for its alert
    var sessions = PillSessionRegistry()      // live sessions behind each pill
    var pendingEdits = AgentEdits.Pending()   // edits announced before they run, until they are done
    var board = SessionBoard()                // what each of those sessions shows

    private init() {}

    // MARK: - Approval queue helpers

    /// Note shown when a request was answered outside Coucou.
    @MainActor
    func handledNote(pill: String) -> String {
        switch PillCatalog.basePillId(pill) {
        case "agent_cursor":  return "Handled in Cursor."
        case "agent_codex":   return "Handled in Codex."
        case "agent_copilot": return "Handled in Copilot CLI."
        case "agent_muse":    return "Handled in Muse Code."
        case "agent_hermes":  return "Handled in Hermes."
        case "agent_antigravity": return "Handled in Antigravity."
        default:              return "Handled in \(claudeHostName(pill: pill))."
        }
    }

    /// Note shown when a request waited too long and went back to the agent.
    @MainActor
    func waitingNote(pill: String) -> String {
        switch PillCatalog.basePillId(pill) {
        case "agent_cursor":  return "Still waiting in Cursor."
        case "agent_codex":   return "Still waiting in Codex."
        case "agent_copilot": return "Still waiting in Copilot CLI."
        case "agent_muse":    return "Still waiting in Muse Code."
        case "agent_hermes":  return "Still waiting in Hermes."
        case "agent_antigravity": return "Still waiting in Antigravity."
        default:              return "Still waiting in \(claudeHostName(pill: pill))."
        }
    }

    /// Puts the oldest waiting request on the card. When the card already shows it, only
    /// its "n waiting" count is refreshed (no sound, no focus change).
    @MainActor
    func showApprovalHead() {
        let state = AppState.shared
        guard let head = approvals.head else { return }
        if let shown = state.pendingApproval, shown.id == head.id {
            if shown.queueCount != approvals.count { state.pendingApproval?.queueCount = approvals.count }
            return
        }
        syncPill(head.pillId)
        state.pendingApproval = ApprovalInfo(sessionId: head.sessionId, tool: head.tool,
                                              command: head.command, inputKey: head.inputKey,
                                              pillId: head.displayPill, id: head.id,
                                              queueCount: approvals.count,
                                              projectName: head.projectName, changes: head.changes)
        state.isPinned = true
        // Approval always forces the island open — the user must be able to respond.
        // Save the focus once, so it comes back when the last request is gone.
        if focusBeforeApproval == nil { focusBeforeApproval = state.focusId }
        if state.view != .approval { closedBeforeApproval = state.mode != .expanded }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.72)) { state.focusId = head.displayPill }
        if AgentAlerts.shared.opensNotch(.approval) || state.mode == .expanded { expandIfNeeded(to: .approval) }
    }

    /// Takes one request out of the queue. With `answer`, the decision is written to its
    /// nb-hook first; without, the connection just closes and the agent asks again itself.
    /// The cancel handler of its source closes the fd — never close it directly.
    /// The next request in line then takes the card; when none is left the card closes,
    /// with `note` for three seconds if one is given.
    @MainActor
    func removeApproval(id: UUID, answer json: String? = nil, note: String? = nil, timedOut: Bool = false) {
        guard let entry = approvals.remove(id: id) else { return }
        let age = Int(Date().timeIntervalSince(entry.received))
        nbLog("Approval \(entry.tool) closed after \(age) s: \(json.map { _ in "answered from Nook" } ?? note ?? "dropped")")
        let source = approvalSources.removeValue(forKey: id)
        if let json {
            let fd = entry.fd
            Task.detached { [weak self] in
                // Write while the fd is still valid, then cancel → the cancel handler closes it.
                self?.sendLine(fd: fd, text: json)
                DispatchQueue.main.async { source?.cancel() }
            }
        } else {
            source?.cancel()
        }

        let state = AppState.shared
        let sessionKey = Self.boardKey(entry.sessionId, pill: entry.pillId, cwd: entry.cwd)
        if timedOut {
            approvals.markTimedOut(pillId: entry.pillId, sessionKey: sessionKey)
        } else {
            approvals.clearTimedOut(pillId: entry.pillId, sessionKey: sessionKey)
        }
        // When timed out, the session stays marked waiting until a later hook moves it on (#1117).
        syncPill(entry.pillId)
        if timedOut {
            AppState.shared.updateTask(id: entry.displayPill, state: .approval)
            setPillBadge(id: entry.displayPill, badge: .approval)
        } else if !approvals.entries.contains(where: { $0.displayPill == entry.displayPill })
            && !approvals.hasTimedOut(forPill: entry.pillId) {
            clearPillBadge(id: entry.displayPill)
        }
        if approvals.head != nil {
            showApprovalHead()
            return
        }
        // Last request gone: close the card and give the focus back.
        state.pendingApproval = nil
        state.isPinned = false
        if let prev = focusBeforeApproval {
            focusBeforeApproval = nil
            if state.focusId == entry.displayPill, state.tasks.contains(where: { $0.id == prev }) {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.72)) { state.focusId = prev }
            }
        }
        if questions.head != nil {
            showQuestionHead()
            return
        }
        if let note {
            state.noteMessage = note
            state.view = .note
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                NotificationCenter.default.post(name: .islandCollapse, object: nil)
            }
        } else {
            state.view = state.lastUserView
            // Opened only for the request: close again instead of staying open on Home.
            if closedBeforeApproval {
                NotificationCenter.default.post(name: .islandCollapse, object: nil)
            }
        }
        closedBeforeApproval = false
    }

    // MARK: - Sessions on the board

    /// A session's key on the board: its id, or for one that sends none its pill and folder
    /// (the same key the recap and the question queue use).
    static func boardKey(_ session: String, pill: String, cwd: String) -> String {
        (session == "unknown" || session.isEmpty) ? "\(pill)+\(cwd)" : session
    }

    /// Records what an event says about a session of `pill` on the board.
    @MainActor
    func record(pill: String, session key: String, raw: String, title: String,
                        _ change: (inout BoardSession) -> Void = { _ in }) {
        board.update(pill: pill, session: key, rawSession: raw, title: title, now: Date(), change)
    }

    /// The sessions of `pill` waiting for you, with what they wait for (a permission first).
    @MainActor
    func waitingSessions(pill: String) -> [String: BotState] {
        var waiting: [String: BotState] = [:]
        for sessionKey in approvals.timedOutSessions(forPill: pill) {
            waiting[sessionKey] = .approval
        }
        for q in questions.entries where q.pillId == pill { waiting[q.sessionId] = .question }
        for a in approvals.entries where a.pillId == pill {
            waiting[Self.boardKey(a.sessionId, pill: pill, cwd: a.cwd)] = .approval
        }
        return waiting
    }

    /// A session that starts waiting while it shares `pill` with another pops out into a pill
    /// of its own. Returns that pill, nil when the session stays (it is alone in its pill).
    @MainActor
    func popOutIfShared(pill: String, session key: String, raw: String, title: String) -> String? {
        record(pill: pill, session: key, raw: raw, title: title)
        let popped = board.popOut(pill: pill, session: key, now: Date())
        if let popped { nbLog("\(key.prefix(8)) waits: out of \(pill) into \(popped)") }
        return popped
    }

    /// Writes the board to `pill` and to the pills popped out of it: the session the pill
    /// shows (name, steps, state, last message, terminal), the list the open card shows when
    /// several share it, each popped-out session's own pill, and the folding back of those
    /// no longer waiting.
    @MainActor
    func syncPill(_ pill: String) {
        let state = AppState.shared
        let now = Date()
        var gone = board.keep(pill: pill) { sessions.display(pill: pill, session: $0.rawSession) != nil }
        let waiting = waitingSessions(pill: pill)
        let (folded, recheck) = board.fold(pill: pill, waiting: Set(waiting.keys), now: now)
        gone += folded
        for id in gone where state.tasks.contains(where: { $0.id == id }) {
            if state.focusId == id { state.focusId = pill }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.72)) { state.removeTask(id: id) }
        }
        if let recheck {
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, recheck.timeIntervalSince(now))) { [weak self] in
                self?.syncPill(pill)
            }
        }
        guard let client = state.tasks.first(where: { $0.id == pill }) else { return }
        for (session, popped) in board.poppedOut(pill: pill) {
            showPoppedOut(popped, of: client, session: session, waiting: waiting[session])
        }
        guard let index = state.tasks.firstIndex(where: { $0.id == pill }) else { return }
        guard let shown = board.shown(pill: pill, waiting: Set(waiting.keys), now: now),
              let session = board.session(pill: pill, session: shown) else {
            if !state.tasks[index].sessionLines.isEmpty { state.tasks[index].sessionLines = [] }
            return
        }
        write(session, waiting: waiting[shown], client: pill, to: index)
        let lines = board.lines(pill: pill).map { line in
            SessionLine(id: line.session, title: line.value.title,
                        state: waiting[line.session] ?? line.value.state,
                        lastStep: Self.readableStep(line.value.steps.last ?? ""),
                        isShown: line.session == shown)
        }
        if state.tasks[index].sessionLines != lines { state.tasks[index].sessionLines = lines }
    }

    /// Puts one session's state, steps, last message, title and terminal on the task at `index`.
    @MainActor
    func write(_ session: BoardSession, waiting: BotState?, client: String, to index: Int) {
        let state = AppState.shared
        var task = state.tasks[index]
        task.state = waiting ?? session.state
        if task.steps != session.steps {
            task.steps = session.steps
            task.stepIndex = max(0, session.steps.count - 1)
        }
        task.finalLine = session.finalLine
        // A third-party agent's pill keeps the agent's name; Claude Code's and Codex's take the session's.
        if !session.title.isEmpty, task.isIntegration || task.pill == "agent_claude-desktop" || task.id != task.pill {
            task.name = session.title
        }
        if let display = sessions.display(pill: client, session: session.rawSession) {
            if !display.cwd.isEmpty { task.sessionCwd = display.cwd }
            task.sessionId = session.rawSession
            if task.pill == "integration_claude" { task.hostApp = display.hostApp }
            if !display.bundleId.isEmpty { task.sessionBundleId = display.bundleId }
        }
        if state.tasks[index] != task { state.tasks[index] = task }
    }

    /// Creates or refreshes the pill a waiting session popped out into, right after its
    /// client's pills, in the client's color.
    @MainActor
    func showPoppedOut(_ id: String, of client: AgentTask, session: String, waiting: BotState?) {
        guard let value = board.session(pill: client.id, session: session) else { return }
        let state = AppState.shared
        if !state.tasks.contains(where: { $0.id == id }) {
            var task = AgentTask(id: id, name: value.title, color: client.color, state: waiting ?? value.state,
                                 steps: [], source: client.source, isIntegration: client.isIntegration)
            task.hostApp = client.hostApp
            let at = (state.tasks.lastIndex(where: { $0.pill == client.pill }) ?? state.tasks.count - 1) + 1
            withAnimation(.spring(response: 0.5, dampingFraction: 0.72)) { state.tasks.insert(task, at: at) }
        }
        guard let index = state.tasks.firstIndex(where: { $0.id == id }) else { return }
        write(value, waiting: waiting, client: client.id, to: index)
    }

    /// A step as the open card lists it: a file edit reads "name +3 −1".
    static func readableStep(_ step: String) -> String {
        guard let diff = step.parseDiffStep() else { return step }
        return "\(diff.filename) +\(diff.added) −\(diff.removed)"
    }

    // MARK: - Question queue helpers

    /// Puts the oldest waiting question on the card. When the card already shows it, only
    /// the list the card and the iPhone read is refreshed (no sound, no focus change).
    @MainActor
    func showQuestionHead() {
        let state = AppState.shared
        state.waitingQuestions = questions.entries
        guard let head = questions.head else { return }
        let needsDisplay = shownQuestion != head.id || state.view != .question
        guard needsDisplay else { return }
        shownQuestion = head.id
        state.pendingQuestion = head.question
        state.isPinned = true
        if focusBeforeQuestion == nil { focusBeforeQuestion = state.focusId }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.72)) { state.focusId = head.displayPill }
        if AgentAlerts.shared.opensNotch(.question) || state.mode == .expanded { expandIfNeeded(to: .question) }
    }

    /// Takes one question out of the queue. With `answer`, the line is written to its nb-hook
    /// first; without, the connection just closes and the agent asks again itself. The cancel
    /// handler of its source closes the fd — never close it directly. The next question then
    /// takes the card; when none is left the card closes.
    @MainActor
    func removeQuestion(id: UUID, answer json: String? = nil) {
        guard let entry = questions.remove(id: id) else { return }
        let source = questionSources.removeValue(forKey: id)
        if let json {
            let fd = entry.fd
            Task.detached { [weak self] in
                // Write while the fd is still valid, then cancel → the cancel handler closes it.
                self?.sendLine(fd: fd, text: json)
                DispatchQueue.main.async { source?.cancel() }
            }
        } else {
            source?.cancel()
        }

        let state = AppState.shared
        // The session's pill leaves its question state; a popped-out one folds back soon after.
        syncPill(entry.pillId)
        if !questions.entries.contains(where: { $0.displayPill == entry.displayPill })
            && !approvals.entries.contains(where: { $0.displayPill == entry.displayPill }) {
            clearPillBadge(id: entry.displayPill)
        }
        if questions.head != nil {
            showQuestionHead()
            return
        }
        state.waitingQuestions = []
        closeQuestionCard(pill: entry.displayPill)
    }

    /// No question left: close the card and give the focus back, or return to
    /// an approval waiting behind it (#851).
    @MainActor
    func closeQuestionCard(pill: String?) {
        let state = AppState.shared
        shownQuestion = nil
        state.pendingQuestion = nil
        state.isPinned = false
        if let prev = focusBeforeQuestion {
            focusBeforeQuestion = nil
            if let pill, state.focusId == pill, state.tasks.contains(where: { $0.id == prev }) {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.72)) { state.focusId = prev }
            }
        }
        if let head = approvals.head {
            state.pendingApproval = ApprovalInfo(sessionId: head.sessionId, tool: head.tool,
                                                  command: head.command, inputKey: head.inputKey,
                                                  pillId: head.displayPill, id: head.id,
                                                  queueCount: approvals.count,
                                                  projectName: head.projectName, changes: head.changes)
            state.isPinned = true
            withAnimation(.spring(response: 0.5, dampingFraction: 0.72)) { state.focusId = head.displayPill }
            if AgentAlerts.shared.opensNotch(.approval) || state.mode == .expanded { expandIfNeeded(to: .approval) }
            return
        }
        state.view = state.lastUserView
    }

    /// The question `id` (the one the card or the iPhone showed), else the card's.
    /// nil when that question no longer waits.
    @MainActor
    func waitingQuestion(_ id: UUID?) -> QueuedQuestion? {
        guard let id else { return questions.head }
        guard let entry = questions.entry(id: id) else {
            nbLog("Answer for a question no longer waiting, ignored")
            return nil
        }
        return entry
    }

    /// Called by QuestionView and the iPhone. Sends the answers to the session that asked
    /// question `id` (the card's when nil), then the next question takes the card.
    @MainActor
    func sendQuestionAnswers(_ answers: [String: Any], for id: UUID? = nil) {
        // Only intercept a demo question — real questions always have a live fd.
        if DemoEngine.shared.isActive, questions.isEmpty {
            AppState.shared.pendingQuestion = nil
            AppState.shared.isPinned = false
            AppState.shared.view = AppState.shared.lastUserView
            DemoEngine.shared.handleQuestionAnswered(answers: answers)
            return
        }
        guard !questions.isEmpty else { closeQuestionCard(pill: nil); return }
        guard let entry = waitingQuestion(id) else { return }
        guard let data = try? JSONSerialization.data(withJSONObject: ["permissionDecision": "answer", "answers": answers], options: .withoutEscapingSlashes),
              let json = String(data: data, encoding: .utf8) else {
            removeQuestion(id: entry.id)
            return
        }
        RecapStore.shared.recordQuestionAnswered(sessionId: entry.sessionId)
        removeQuestion(id: entry.id, answer: json)
    }

    /// Called by QuestionView.onDisappear — the card left the screen without an answer.
    /// Every waiting question goes back to its terminal ("ask") at once, since none of them
    /// is on screen any more; does NOT navigate (view already changed).
    @MainActor
    func releaseQuestionFD() {
        guard !questions.isEmpty else { return }
        let state = AppState.shared
        let gone = questions.removeAll()
        for entry in gone {
            let source = questionSources.removeValue(forKey: entry.id)
            let fd = entry.fd
            Task.detached { [weak self] in
                self?.sendLine(fd: fd, text: #"{"permissionDecision":"ask"}"#)
                DispatchQueue.main.async { source?.cancel() }
            }
        }
        shownQuestion = nil
        focusBeforeQuestion = nil
        state.waitingQuestions = []
        state.pendingQuestion = nil
        for pill in Set(gone.map(\.pillId)) {
            syncPill(pill)
            clearPillBadge(id: pill)
        }
    }

    /// Called by QuestionView "Reply in terminal" button: question `id` (the card's when nil)
    /// goes back to its terminal.
    @MainActor
    func sendQuestionAsk(for id: UUID? = nil) {
        guard !questions.isEmpty else { closeQuestionCard(pill: nil); return }
        guard let entry = waitingQuestion(id) else { return }
        removeQuestion(id: entry.id, answer: #"{"permissionDecision":"ask"}"#)
    }

    /// The events that mean an agent is working with you (MachineVitals' work streak).
    static let workEvents: Set<String> = ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "Stop"]

    /// Returns the tool_input serialized as sorted-keys JSON, "" if absent or empty.
    /// Same computation used in processPermissionRequest and processEvent to match PostToolUse.
    static func approvalInputKey(_ input: [String: Any]) -> String {
        guard !input.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: input, options: .sortedKeys),
              let str = String(data: data, encoding: .utf8) else { return "" }
        return str
    }

    // MARK: - Start

    func start() {
        // Ensure support directory exists (mode 0700 — not world-readable)
        let dir = Self.supportDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700 as NSNumber], ofItemAtPath: dir.path)
        #if !APPSTORE
        installHookScript()
        #endif
        Thread.detachNewThread { self.serverThread() }
    }

    // MARK: - Socket server (background thread)

    func serverThread() {
        let path = Self.socketPath
        // sun_path on macOS is 104 bytes including the NUL terminator → max 103 usable bytes
        let maxSunPathBytes = MemoryLayout<sockaddr_un>.size - MemoryLayout<sa_family_t>.size - 1
        guard path.utf8.count <= maxSunPathBytes else {
            NSLog("HookServer: socket path too long (\(path.utf8.count) bytes, max \(maxSunPathBytes)): \(path)")
            return
        }
        try? FileManager.default.removeItem(atPath: path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        serverFD = fd

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let cpath = Array(path.utf8CString)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, c) in cpath.enumerated() where i < raw.count { raw[i] = UInt8(bitPattern: c) }
        }

        let bindRC = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bindRC == 0 else { close(fd); return }
        // Restrict socket to owner only
        chmod(path, 0o600)
        guard Darwin.listen(fd, 32) == 0 else { close(fd); return }

        while true {
            let clientFD = Darwin.accept(fd, nil, nil)
            guard clientFD >= 0 else {
                // Never end the server on a failed accept (#853); pause unless it was transient.
                // A listening socket that is gone for good (closed, not a socket) ends the loop.
                let err = errno
                if err == EBADF || err == EINVAL || err == ENOTSOCK { break }
                if err != EINTR && err != ECONNABORTED { usleep(100_000) }
                continue
            }
            // Reject connections from other users (same-UID check)
            var euid: uid_t = 0
            var egid: gid_t = 0
            guard getpeereid(clientFD, &euid, &egid) == 0, euid == getuid() else {
                close(clientFD)
                continue
            }
            // Enforce concurrent connection ceiling
            connectionLock.lock()
            let count = connectionCount
            if count < Self.maxConnections { connectionCount += 1 }
            connectionLock.unlock()
            guard count < Self.maxConnections else {
                close(clientFD)
                continue
            }
            Thread.detachNewThread { self.handleClient(fd: clientFD) }
        }
    }

    // MARK: - Client handler (background thread)

    func handleClient(fd: Int32) {
        defer {
            connectionLock.lock(); connectionCount -= 1; connectionLock.unlock()
        }
        // 5-second receive timeout — unresponsive clients don't hold threads forever
        var tv = timeval(tv_sec: Self.receiveTimeoutSeconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        // Read newline-delimited JSON
        var raw = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        outer: while true {
            let n = recv(fd, &buf, buf.count, 0)
            if n <= 0 { break }
            for i in 0..<n {
                if buf[i] == UInt8(ascii: "\n") { break outer }
                raw.append(buf[i])
            }
            if raw.count > Self.maxPayload { break }
        }

        guard !raw.isEmpty,
              let payload = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
            sendLine(fd: fd, text: #"{"ok":true}"#)
            close(fd)
            return
        }

        let nookKind = payload["nook_kind"] as? String ?? ""

        // Without the « Affichage du code » plugin, Nook shows nothing of the agents (steps,
        // questions, approvals): each one gets the answer that leaves it to ask by itself, at once,
        // so Claude Code and the others never wait on Nook.
        if !PluginRegistry.codeInstalled, nookKind != "statusline" {
            let eventName = payload["hook_event_name"] as? String ?? ""
            if eventName == "PermissionRequest" {
                close(fd)   // no decision: the agent asks in its own window
            } else if nookKind == "ask_user_question" || nookKind == "agy_pre_tool" {
                sendLine(fd: fd, text: #"{"permissionDecision":"ask"}"#)
                close(fd)
            } else {
                sendLine(fd: fd, text: #"{"ok":true}"#)
                close(fd)
            }
            return
        }

        // statusline payloads are handled separately — no session, no reveal, no sound
        if nookKind == "statusline" {
            Task { @MainActor in self.processStatusLine(payload: payload) }
            sendLine(fd: fd, text: #"{"ok":true}"#)
            close(fd)
            return
        }

        // AskUserQuestion via --ask PreToolUse hook — hold fd open like PermissionRequest
        if nookKind == "ask_user_question" {
            let toolInput = payload["tool_input"] as? [String: Any] ?? [:]
            if let parsed = AskQuestion.parse(toolInput: toolInput) {
                Task { @MainActor in self.processQuestionRequest(fd: fd, parsed: parsed, payload: payload) }
            } else {
                // Malformed payload — fall back: send ask so Claude Code re-asks in terminal
                sendLine(fd: fd, text: #"{"permissionDecision":"ask"}"#)
                close(fd)
            }
            return
        }

        let eventName = payload["hook_event_name"] as? String ?? ""

        // Mark CLI event notification (SSH, git, stripe, vercel, etc.)
        if let type = payload["type"] as? String, type == "cli_event", let cmd = payload["command"] as? String {
            Task { @MainActor in
                var icon = "terminal.fill"
                var color = "#FFFFFF"
                if cmd.contains("ssh") { icon = "lock.open.fill"; color = "#22C55E" }
                else if cmd.contains("git") { icon = "apple.terminal.fill"; color = "#FFFFFF" }
                else if cmd.contains("stripe") { icon = "creditcard.fill"; color = "#6366F1" }
                else if cmd.contains("vercel") { icon = "triangle.fill"; color = "#FFFFFF" }

                ActivityFeedManager.shared.record(
                    source: .terminal,
                    title: "Terminal",
                    message: cmd,
                    icon: icon,
                    colorHex: color
                )
                let state = AppState.shared
                if !state.isPinned && state.mode != .expanded {
                    state.integrationEventMessage = "Terminal: \(cmd)"
                    state.integrationEventIcon = icon
                    state.integrationEventColor = color
                    state.view = .integrationEvent
                    NotificationCenter.default.post(name: .hookReveal, object: nil)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 6.0) {
                        if AppState.shared.view == .integrationEvent && !AppState.shared.isPinned {
                            NotificationCenter.default.post(name: .islandCollapse, object: nil)
                        }
                    }
                }
            }
            sendLine(fd: fd, text: #"{"ok":true}"#)
            close(fd)
            return
        }

        // Antigravity PreToolUse: its hook waits for an answer. "ask" right away leaves the tool
        // to Antigravity's own rules and prompt; a command it has no rule for waits for a click
        // in the notch when that is turned on in Settings.
        if nookKind == "agy_pre_tool" {
            let gate = Self.agyApprovalGate(payload)
            Task { @MainActor in
                self.processEvent(name: eventName, payload: payload)
                if let gate {
                    self.processAgyApproval(fd: fd, payload: payload, command: gate.command,
                                            waitSeconds: gate.waitSeconds)
                }
            }
            if gate == nil {
                sendLine(fd: fd, text: #"{"permissionDecision":"ask"}"#)
                close(fd)
            }
            return
        }

        if eventName == "PermissionRequest" {
            // Antigravity only, as its setting says: never a blanket yes to the other agents.
            if payload["nook_agent"] as? String == "antigravity",
               UserDefaults.standard.bool(forKey: "auto-allow-antigravity") {
                sendLine(fd: fd, text: #"{"permissionDecision":"allow"}"#)
                close(fd)
                if let toolInput = payload["tool_input"] as? [String: Any], let cmd = toolInput["command"] as? String {
                    Task { @MainActor in
                        ActivityFeedManager.shared.record(
                            source: .agent,
                            title: "Auto-Allow",
                            message: cmd,
                            icon: "terminal.fill",
                            colorHex: "#22C55E"
                        )
                    }
                }
                return
            }
            // Hold fd open — Claude Code waits for our decision (up to 120s)
            Task { @MainActor in self.processPermissionRequest(fd: fd, payload: payload) }
        } else {
            Task { @MainActor in self.processEvent(name: eventName, payload: payload) }
            sendLine(fd: fd, text: #"{"ok":true}"#)
            close(fd)
        }
    }


    // MARK: - Event → AppState
    // Claude Code events route to the permanent "integration_claude" task.
    // Events tagged with a valid nook_agent route to a dynamic "integration_<agent>" task.
    // View switches only happen if VS Code (or the agent pill) is currently focused.
    // When not focused: state updates animate the mini bot in the pill; badge shown for alerts.

    @MainActor
    func processEvent(name: String, payload: [String: Any]) {
        let state = AppState.shared
        let sessionId = payload["session_id"] as? String
                     ?? payload["conversation_id"] as? String
                     ?? "unknown"
        let cwd = payload["cwd"] as? String ?? ""
        let projectName = sessionName(payload, cwd: cwd)

        // Determine which pill this event belongs to.
        // nook_agent must be lowercase, digits and hyphens, ≤ 24 chars.
        let rawAgent = payload["nook_agent"] as? String ?? ""
        let validAgent = Self.validateAgent(rawAgent)

        let termProgram = payload["term_program"] as? String ?? ""
        let bundleId    = payload["bundle_id"]    as? String ?? ""
        #if !APPSTORE
        if (name == "SessionStart" || name == "UserPromptSubmit") && (payload["nook_agent"] as? String ?? "").isEmpty {
            SessionLauncher.shared.remember(folder: cwd, terminal: bundleId)
        }
        #endif

        // Cursor identified solely by its stable Electron bundle ID.
        // ToDesktop builds other apps too — do not match on "todesktop" alone.
        let isCursorEditor = bundleId.lowercased() == "com.todesktop.230313mzl4w4u92"
        let isVSCodeEditor = !isCursorEditor && (
            termProgram.lowercased().contains("vscode") ||
            bundleId.lowercased().contains("vscode"))

        // Routing:
        // • "codex" → agent_codex (GitHub build only: workspace pill, approvals in the notch)
        // • other valid nook_agent → external pill (fire-and-forget, no approval card)
        // • Cursor bundle ID → agent_cursor
        // • VS Code → integration_claude
        // • a known terminal (Warp, Terminal, iTerm…) → integration_claude, host recorded on the task
        #if !APPSTORE
        let isCodexEvent = rawAgent == "codex"
        #else
        let isCodexEvent = false
        #endif
        let agentId: String
        let isExternalAgent: Bool
        var hostApp: String? = nil
        if isCodexEvent {
            agentId = "agent_codex"
            isExternalAgent = false
        } else if let agent = validAgent {
            agentId = "agent_\(agent)"
            isExternalAgent = true
        } else if isCursorEditor {
            agentId = "agent_cursor"
            isExternalAgent = false
        } else if isVSCodeEditor {
            agentId = "integration_claude"
            isExternalAgent = false
        } else if let host = ClaudeHost.terminal(termProgram: termProgram, bundleId: bundleId) {
            agentId = "integration_claude"
            isExternalAgent = false
            hostApp = host.bundleId
        } else {
            nbLog("Ignored \(name) from \(termProgram.isEmpty ? bundleId : termProgram) (\(projectName))")
            return
        }

        if agentId == "agent_antigravity"
            || agentId == "agent_codex"
            || agentId == "agent_cursor"
            || agentId == "agent_gemini"
            || agentId == "integration_claude" {
            AIUsageManager.shared.scheduleQuickRefresh()
        }

        // The user is looking at the session's terminal: a finish or an error is already in
        // front of them, so the pill only takes a badge (no sound, no reveal). Warp exposes
        // no active tab, so a sibling session in another tab of the same terminal is quiet too.
        let terminalInFront = hostApp != nil
            && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == hostApp
        // Several sessions can share one pill (it is chosen from the client, not from the
        // session). The registry tells a turn-ending event whether it may touch the pill,
        // and which session owns the project name shown on it.
        let display = PillSessionRegistry.Display(
            session: sessionId,
            projectName: isExternalAgent ? (validAgent ?? projectName) : projectName,
            cwd: isExternalAgent ? "" : cwd,
            hostApp: hostApp, bundleId: bundleId)
        // For sessions that carry no id, derive a unique key from pill + cwd so that
        // concurrent anonymous sessions are tracked independently in RecapStore.
        let recapSessionId = (sessionId == "unknown" || sessionId.isEmpty)
            ? "\(agentId)+\(cwd)"
            : sessionId
        let boardSessionKey = Self.boardKey(sessionId, pill: agentId, cwd: cwd)

        // A post-decision event clears any "still waiting" reminder left by an earlier timeout (#1117).
        if approvals.clearTimedOut(byEvent: name, pillId: agentId, sessionKey: boardSessionKey) {
            let badgeTarget = board.poppedPill(pill: agentId, session: boardSessionKey) ?? agentId
            if !approvals.entries.contains(where: { $0.displayPill == badgeTarget }),
               !approvals.hasTimedOut(forPill: agentId),
               let idx = state.tasks.firstIndex(where: { $0.id == badgeTarget }),
               state.tasks[idx].pillBadge == .approval {
                clearPillBadge(id: badgeTarget)
            }
        }

        // Waiting permission requests: an event that settles one (its tool finished, or its
        // turn ended) takes it off the card, then is processed normally.
        if !approvals.isEmpty {
            let eventTool = payload["tool_name"] as? String ?? ""
            let eventKey = Self.approvalInputKey(payload["tool_input"] as? [String: Any] ?? [:])
            for entry in approvals.resolved(byEvent: name, sessionId: sessionId, pillId: agentId,
                                            tool: eventTool, inputKey: eventKey) {
                removeApproval(id: entry.id, note: handledNote(pill: entry.displayPill))
            }
            // A session still waiting on a decision is held back (its parallel tool calls
            // would pull the pill out of its approval state). Other sessions go through.
            if approvals.entries.contains(where: { $0.pillId == agentId && $0.sessionId == sessionId }) {
                return
            }
        }
        // What the event says goes to its session on the board, and the pill shows the board:
        // the session it shows, its steps and state; a session waiting for you keeps that state.
        let key = recapSessionId
        let now = Date()
        if Self.workEvents.contains(name) { MachineVitals.shared.agentWorked() }
        func note(_ change: (inout BoardSession) -> Void = { _ in }) {
            record(pill: agentId, session: key, raw: sessionId, title: projectName, change)
        }
        func step(_ text: String) { note { $0.appendStep(text) } }
        defer { syncPill(agentId) }
        LiveCodeFeed.shared.event(name, payload: payload, session: key, pill: agentId, cwd: cwd)

        switch name {

        case "SessionStart":
            activeSessionId = sessionId
            approvals.clearTimedOut(pillId: agentId, sessionKey: boardSessionKey)
            upsertTask(pill: agentId, display: display, working: false,
                       externalAgent: isExternalAgent ? validAgent : nil)
            note { $0.finalLine = nil }
            nbLog("SessionStart \(isExternalAgent ? agentId : projectName) (\(sessionId.prefix(8)))")
            NotificationCenter.default.post(name: .checkMondayRecap, object: nil)
            if state.isPresent { expandIfNeeded(to: .overview) }
            SoundEngine.shared.play("work")
            if agentId == "agent_hermes", let platform = payload["platform"] as? String,
               !platform.isEmpty, platform != "cli" {
                let capitalized = platform.prefix(1).uppercased() + platform.dropFirst()
                step(String(capitalized))
            }

        case "UserPromptSubmit":
            activeSessionId = sessionId
            upsertTask(pill: agentId, display: display, working: true,
                       externalAgent: isExternalAgent ? validAgent : nil)
            note {
                $0.state = .thinking
                $0.finalLine = nil
                $0.endedAt = nil
                if let prompt = payload["prompt"] as? String, !prompt.isEmpty { $0.appendStep(String(prompt.prefix(60))) }
            }
            RecapStore.shared.userPromptSubmit(sessionId: recapSessionId, pillId: agentId, project: projectName)
            NotificationCenter.default.post(name: .checkMondayRecap, object: nil)
            // A new turn: the finished card would show the prompt as if it were the answer.
            if state.mode == .expanded && state.view == .finished && state.focusId == agentId { state.view = .overview }
            if state.isPresent { expandIfNeeded(to: .overview) }

        case "PreToolUse":
            activeSessionId = sessionId
            let tool = payload["tool_name"] as? String ?? "Tool"
            note { $0.finalLine = nil }
            RecapStore.shared.preToolUse(sessionId: recapSessionId, tool: tool)
            // AskUserQuestion is handled via the dedicated --ask hook.
            // Skip state/step update here to avoid flickering over the question card.
            guard tool != "AskUserQuestion" else { break }
            upsertTask(pill: agentId, display: display, working: true,
                       externalAgent: isExternalAgent ? validAgent : nil)
            let isQuestion = tool == "ask_question" || tool.hasSuffix(":ask_question")
            let input = AgentEdits.toolInput(payload)
            pendingEdits.begin(session: key, tool: tool, input: input)
            let label = localizedStep(tool: tool, input: input)
            note {
                $0.state = isQuestion ? .question : .working
                $0.endedAt = nil
                $0.appendStep(label)
            }
            if isQuestion {
                AgentAlerts.shared.post(.question, pill: agentId, detail: projectName, host: hostApp ?? bundleId)
                if state.isPresent && AgentAlerts.shared.opensNotch(.question) { expandIfNeeded(to: .overview) }
            }
            nbLog("PreToolUse \(tool)")

        case "PostToolUse":
            sessions.note(pill: agentId, display: display, working: true)
            note { $0.state = .working }
            // Live diff, for every agent's edit tools (AgentEdits)
            let diffTool = payload["tool_name"] as? String ?? ""
            guard AgentEdits.isEditTool(diffTool) else { break }
            let diffInput = pendingEdits.end(session: key, tool: diffTool, input: AgentEdits.toolInput(payload))
            // Antigravity reports a failed call here, with its error.
            if let error = payload["error"] as? String, !error.isEmpty {
                step("⚠ failed")
                break
            }
            let diffs = AgentEdits.diffs(tool: diffTool, input: diffInput)
            LiveCodeFeed.shared.edited(diffs, input: diffInput, payload: payload,
                                       session: key, pill: agentId, cwd: cwd)
            for diff in diffs {
                let idx = state.appendSessionDiff(diff, for: agentId)
                step(String.makeDiffStep(filename: diff.name, added: diff.added, removed: diff.removed, diffId: idx))
                RecapStore.shared.recordFileDiff(sessionId: recapSessionId, path: diff.name, added: diff.added, removed: diff.removed)
            }

        case "PostToolUseFailure":
            sessions.note(pill: agentId, display: display, working: true)
            _ = pendingEdits.end(session: key, tool: payload["tool_name"] as? String ?? "", input: AgentEdits.toolInput(payload))
            note {
                $0.state = .working
                $0.appendStep("⚠ failed")
            }

        case "Notification":
            sessions.note(pill: agentId, display: display, working: false)
            let message = payload["message"] as? String ?? ""
            let lower = message.lowercased()
            let kind = (payload["notification_type"] as? String ?? "").lowercased()
            if let agent = validAgent, kind.contains("permission"),
               !["claude-desktop", "codex", "copilot", "muse"].contains(agent) {
                // Gemini CLI: it only says that it asks, its own window takes the answer.
                announceWaiting(agent: agent, session: sessionId, cwd: cwd, text: message)
            } else if lower.contains("rate limit") || lower.contains("limite d") {
                note { $0.state = .ratelimit }
                AgentAlerts.shared.post(.rateLimit, pill: agentId, detail: message, host: hostApp ?? bundleId)
                if AgentAlerts.shared.opensNotch(.rateLimit) && state.mode != .expanded {
                    NotificationCenter.default.post(name: .hookExpand, object: IslandView.liveCode)
                }
            } else if message.hasSuffix("?") {
                note {
                    $0.state = .question
                    $0.appendStep(message)
                }
                if !terminalInFront { AgentAlerts.shared.post(.question, pill: agentId, detail: message, host: hostApp ?? bundleId) }
            }

        case "Stop":
            // Each session finishes on its own: its sound, its "finished", its last message,
            // even while a sibling behind the same pill is still working. For a moment the pill
            // shows the session that finished (SessionBoard.finishMoment), then the busy one again.
            _ = sessions.endTurn(pill: agentId, session: sessionId)
            pendingEdits.clear(session: key)
            let rawFinal = (payload["last_assistant_message"] as? String)
                ?? (payload["message"] as? String) ?? ""
            let finalText = DiffEngine.toOneLine(rawFinal)
            note {
                $0.state = .finished
                $0.endedAt = now
                if !finalText.isEmpty {
                    $0.finalLine = finalText
                    $0.appendStep(finalText)
                }
            }
            RecapStore.shared.stop(sessionId: recapSessionId)
            let working = sessions.workingCount(pill: agentId)
            if working > 0 { nbLog("Stop \(sessionId.prefix(8)) — \(working) other session(s) still working on \(agentId)") }
            syncPill(agentId)
            let finished = board.poppedPill(pill: agentId, session: key) ?? agentId
            AgentAlerts.shared.heard(.finished, pill: agentId)
            if !terminalInFront {
                AgentAlerts.shared.post(.finished, pill: agentId,
                                        detail: [isExternalAgent ? "" : projectName, finalText].filter { !$0.isEmpty }.joined(separator: " · "),
                                        host: hostApp ?? bundleId)
            }
            AppReview.noteFinished()
            // Shown on the side or not at all: the notch itself does not open.
            if !terminalInFront && AgentAlerts.shared.opensNotch(.finished) && showsAlert(for: finished, focused: state.focusId == finished) {
                expandIfNeeded(to: .finished)
            } else {
                setPillBadge(id: finished, badge: .finished)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + SessionBoard.finishMoment) {
                // The session (or a sibling) may have started a new turn meanwhile.
                self.board.amend(pill: agentId, session: key) { if $0.state == .finished && $0.endedAt == now { $0.state = .idle } }
                self.syncPill(agentId)
                guard self.sessions.workingCount(pill: agentId) == 0 else { return }
                if isExternalAgent {
                    AppState.shared.removeTask(id: agentId)
                } else {
                    self.clearPillBadge(id: agentId)
                }
            }

        case "StopFailure":
            RecapStore.shared.stop(sessionId: recapSessionId)
            _ = sessions.endTurn(pill: agentId, session: sessionId)
            nbLog("StopFailure \(sessionId.prefix(8)) — \(payload.keys.sorted().joined(separator: ", ")): \(Self.stopFailureDetail(payload) ?? "no detail")")
            // The error view shows what went wrong (finalLine), not the last thing said before it.
            note {
                $0.state = .error
                $0.endedAt = now
                $0.finalLine = Self.stopFailureDetail(payload)
            }
            syncPill(agentId)
            let failed = board.poppedPill(pill: agentId, session: key) ?? agentId
            if !terminalInFront {
                AgentAlerts.shared.post(.error, pill: agentId, detail: Self.stopFailureDetail(payload) ?? projectName, host: hostApp ?? bundleId)
            }
            if !terminalInFront && AgentAlerts.shared.opensNotch(.error) && showsAlert(for: failed, focused: state.focusId == failed) {
                expandIfNeeded(to: .error)
            } else {
                setPillBadge(id: failed, badge: .error)
            }
            // After the error moment a sibling's work takes the pill again.
            DispatchQueue.main.asyncAfter(deadline: .now() + SessionBoard.errorMoment + 0.1) { self.syncPill(agentId) }

        case "Interrupt":
            // Codex: user stopped the turn
            RecapStore.shared.stop(sessionId: recapSessionId)
            let interruptScope = sessions.endTurn(pill: agentId, session: sessionId)
            note { $0.state = .idle }
            guard interruptScope == .pill else { break }
            activeSessionId = nil
            clearPillBadge(id: agentId)

        case "SessionEnd":
            pendingEdits.clear(session: key)
            // A popped-out session that ends takes its own pill down; the client's pill goes
            // only with the last session behind it.
            if let popped = board.remove(pill: agentId, session: key),
               state.tasks.contains(where: { $0.id == popped }) {
                if state.focusId == popped { state.focusId = agentId }
                withAnimation(.spring(response: 0.5, dampingFraction: 0.72)) { state.removeTask(id: popped) }
            }
            guard sessions.endSession(pill: agentId, session: sessionId) == .pill else {
                RecapStore.shared.sessionEnd(sessionId: recapSessionId)
                nbLog("SessionEnd \(sessionId.prefix(8)) — \(sessions.liveCount(pill: agentId)) session(s) left on \(agentId)")
                break
            }
            activeSessionId = nil
            if let idx = state.tasks.firstIndex(where: { $0.id == agentId }) { state.tasks[idx].finalLine = nil }
            state.clearSessionDiffs(for: agentId)
            state.removeTask(id: agentId)
            RecapStore.shared.sessionEnd(sessionId: recapSessionId)

        case "SubagentStart":
            step("+ subagent")

        case "SubagentStop":
            step("• subagent done")

        default:
            break
        }
    }

    // MARK: - Agent validation + dynamic pill

    /// Validates a coucou_agent name: lowercase, digits and hyphens, 1–24 chars.
    /// "claude" is reserved and rejected so it cannot impersonate the Claude Code pill.
    /// Returns the name unchanged if valid, nil otherwise.
    static func validateAgent(_ raw: String) -> String? {
        guard !raw.isEmpty, raw.count <= 24, raw != "claude" else { return nil }
        for scalar in raw.unicodeScalars {
            let v = scalar.value
            let ok = (v >= 0x61 && v <= 0x7A)  // a-z
                  || (v >= 0x30 && v <= 0x39)   // 0-9
                  || v == 0x2D                   // -
            guard ok else { return nil }
        }
        return raw
    }

    /// Creates a dynamic pill for a third-party agent on first event, then no-ops.
    /// ID format: "agent_<name>" — never collides with "integration_*" pills.
    /// Inserted right after integration_claude so it appears in the visible prefix(4).
    @MainActor
    func upsertExternalAgent(id: String, name: String, bundleId: String) {
        let state = AppState.shared
        if let existingIdx = state.tasks.firstIndex(where: { $0.id == id }) {
            if !bundleId.isEmpty { state.tasks[existingIdx].sessionBundleId = bundleId }
            return
        }
        let color: String
        if let def = PillCatalog.definition(for: id) {
            color = def.color
        } else {
            color = IslandConst.colorForProject(name)
        }
        var task = AgentTask(id: id, name: name, color: color, state: .idle, steps: [], source: .agent)
        if !bundleId.isEmpty { task.sessionBundleId = bundleId }
        if let claudeIdx = state.tasks.firstIndex(where: { $0.id == "integration_claude" }) {
            state.tasks.insert(task, at: claudeIdx + 1)
        } else {
            state.tasks.append(task)
        }
        if state.focusId == nil { state.focusId = id }
        state.syncMode()
    }

    // MARK: - Helpers

    /// Whether a finish or an error opens the island. The pill shown always does; another pill
    /// does too with "Show alerts from every pill" (#683): it takes the focus for its card, and
    /// the pill that was shown comes back when the island closes. Never over an approval, a
    /// question, or a card the user is busy in (chat, mail, settings…).
    @MainActor
    func showsAlert(for pill: String, focused: Bool) -> Bool {
        if focused { return true }
        let state = AppState.shared
        guard state.alertsFromAllPills, state.pendingApproval == nil, state.pendingQuestion == nil else { return false }
        if state.mode == .expanded, ![IslandView.overview, .finished, .error, .empty].contains(state.view) { return false }
        if focusBeforeAlert == nil { focusBeforeAlert = state.focusId }
        alertPill = pill
        withAnimation(.spring(response: 0.5, dampingFraction: 0.72)) { state.focusId = pill }
        return true
    }

    /// The island closed: the pill that was shown before another pill's alert comes back.
    @MainActor
    func restoreAlertFocus() {
        guard let prev = focusBeforeAlert else { return }
        let borrowed = alertPill
        focusBeforeAlert = nil
        alertPill = nil
        let state = AppState.shared
        // Only if the alert's pill is still the one shown (the user may have picked another).
        guard state.pendingApproval == nil, state.focusId == borrowed, borrowed != prev,
              state.tasks.contains(where: { $0.id == prev }) else { return }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.72)) { state.focusId = prev }
    }

    @MainActor
    func expandIfNeeded(to view: IslandView) {
        let state = AppState.shared
        let isAlert: Bool
        switch view {
        case .approval, .question, .finished, .error, .confused: isAlert = true
        default: isAlert = false
        }
        if state.mode == .expanded {
            // Approval and question always win; other alerts are blocked while a card is showing
            if view == .approval || view == .question {
                state.view = view
            } else if isAlert && state.pendingApproval == nil {
                state.view = view
            }
        } else if isAlert {
            // Alerts always force-expand
            NotificationCenter.default.post(name: .hookExpand, object: view)
        } else if state.mode == .hidden {
            // Non-alert work events: reveal compact only, never force-expand
            NotificationCenter.default.post(name: .hookReveal, object: nil)
        }
        // Already compact and non-alert: Mochi state update is enough, no expand
    }

    // MARK: - Status line (plan gauge)

    @MainActor
    func processStatusLine(payload: [String: Any]) {
        guard let incoming = ClaudePlanGauge.parse(payload: payload) else { return }
        let usage = ClaudePlanGauge.merge(AppState.shared.claudePlanUsage, with: incoming)
        // Claude Code calls the status line several times a second: publish (and save to
        // UserDefaults) only when the numbers change, or every 30 s for "updated … ago".
        if let cur = AppState.shared.claudePlanUsage,
           cur.fiveHour == usage.fiveHour, cur.sevenDay == usage.sevenDay,
           usage.updatedAt.timeIntervalSince(cur.updatedAt) < 30 { return }
        AppState.shared.claudePlanUsage = usage
    }

    // MARK: - Permission request (blocking — Claude Code waits for decision)

    @MainActor
    func processPermissionRequest(fd: Int32, payload: [String: Any]) {
        let state = AppState.shared
        let sessionId = payload["session_id"] as? String
                     ?? payload["conversation_id"] as? String
                     ?? "unknown"
        let cwd       = payload["cwd"]        as? String ?? ""
        let projectName = sessionName(payload, cwd: cwd)

        let rawAgent = payload["nook_agent"] as? String ?? ""
        let termProgram = payload["term_program"] as? String ?? ""
        let bundleId    = payload["bundle_id"]    as? String ?? ""
        let isCursorEditor = bundleId.lowercased() == "com.todesktop.230313mzl4w4u92"
        let isVSCodeEditor = !isCursorEditor && (
            termProgram.lowercased().contains("vscode") ||
            bundleId.lowercased().contains("vscode"))

        // The Claude app, Codex, Copilot CLI and Muse Code get the same approval card as Claude
        // Code / Cursor. Other external agents cannot take an answer from a hook: they are told
        // "ask" at once, and the notch opens to say who waits.
        let isClaudeApp = rawAgent == "claude-desktop"
        #if !APPSTORE
        let isCodexRequest   = rawAgent == "codex"
        let isCopilotRequest = rawAgent == "copilot"
        let isMuseRequest    = rawAgent == "muse"
        // isHermesRequest is true only when the plugin sent nook_has_transport: true,
        // meaning register_approval_transport is wired and Hermes will honour our choice.
        // Without that flag the request falls through to "ask" so Hermes handles it natively.
        let isHermesRequest  = rawAgent == "hermes"
            && (UserDefaults.standard.object(forKey: "hermesApprovalsEnabled") as? Bool ?? true)
            && (payload["nook_has_transport"] as? Bool == true)
        #else
        let isCodexRequest   = false
        let isCopilotRequest = false
        let isMuseRequest    = false
        let isHermesRequest  = false
        #endif
        if !isClaudeApp && !isCodexRequest && !isCopilotRequest && !isMuseRequest && !isHermesRequest,
           let agent = Self.validateAgent(rawAgent) {
            announceWaiting(agent: agent, session: sessionId, cwd: cwd,
                            text: Self.approvalText(tool: payload["tool_name"] as? String ?? "",
                                                    input: AgentEdits.toolInput(payload)))
            Task.detached { [weak self] in
                self?.sendLine(fd: fd, text: #"{"permissionDecision":"ask"}"#)
                close(fd)
            }
            return
        }

        // The Claude app's access to the Mac (computer use: "allow these apps", "take full
        // control") is granted in its own dialog only: an "allow" from a hook is not enough.
        // The notch says so and opens on the way to the app, like CodeIsland does.
        if isClaudeApp, Self.answeredOnlyInClaudeApp(payload["tool_name"] as? String ?? "") {
            nbLog("PermissionRequest \(payload["tool_name"] as? String ?? "") [agent_claude-desktop]: answered in the Claude app only")
            announceWaiting(agent: "claude-desktop", session: sessionId, cwd: cwd,
                            text: tr("Claude demande l’accès à ton Mac."))
            Task.detached { [weak self] in
                self?.sendLine(fd: fd, text: #"{"permissionDecision":"ask"}"#)
                close(fd)
            }
            return
        }

        // Determine which workspace pill owns the request.
        let pillId: String
        if isClaudeApp {
            pillId = "agent_claude-desktop"
        } else if isCodexRequest {
            pillId = "agent_codex"
        } else if isCopilotRequest {
            pillId = "agent_copilot"
        } else if isMuseRequest {
            pillId = "agent_muse"
        } else if isHermesRequest {
            pillId = "agent_hermes"
        } else if isCursorEditor {
            pillId = "agent_cursor"
        } else {
            pillId = "integration_claude"
        }
        // Terminal sessions: only when turned on in Settings, else the terminal asks itself.
        let terminalHost = isClaudeApp || isCursorEditor || isVSCodeEditor ? nil
            : ClaudeHost.terminal(termProgram: termProgram, bundleId: bundleId)
        let isTerminal = terminalHost != nil && ClaudeHost.terminalCardsEnabled
        guard isClaudeApp || isCodexRequest || isCopilotRequest || isMuseRequest || isHermesRequest || isCursorEditor || isVSCodeEditor || isTerminal else {
            Task.detached { [weak self] in
                self?.sendLine(fd: fd, text: #"{"permissionDecision":"ask"}"#)
                close(fd)
            }
            return
        }

        let tool = payload["tool_name"] as? String ?? "Tool"
        let toolInput = AgentEdits.toolInput(payload)
        let inputKey = Self.approvalInputKey(payload["tool_input"] as? [String: Any] ?? [:])
        nbLog("PermissionRequest \(tool) [\(pillId)]")

        // AskUserQuestion is now handled via the dedicated --ask PreToolUse hook.
        // If it still arrives here as a PermissionRequest, reply "ask" so Claude Code
        // re-asks in the terminal — never show the question twice.
        if tool == "AskUserQuestion" {
            Task.detached { [weak self] in
                self?.sendLine(fd: fd, text: #"{"permissionDecision":"ask"}"#)
                close(fd)
            }
            return
        }

        // A plan is too long for the card: show its title.
        let command = tool == "ExitPlanMode"
            ? Self.planTitle(toolInput["plan"] as? String)
            : Self.approvalText(tool: tool, input: toolInput)

        // Several requests can wait at once (several sessions or agents): they queue, the
        // card shows the oldest. Past the cap, the newest goes back to its own terminal.
        // A session that shares its pill with another pops out into a pill of its own while
        // it waits (SessionBoard), so the request shows under its own title.
        var entry = QueuedApproval(id: UUID(), fd: fd, sessionId: sessionId, pillId: pillId,
                                   projectName: projectName, cwd: cwd, tool: tool,
                                   command: command, inputKey: inputKey,
                                   changes: AgentEdits.diffs(tool: tool, input: toolInput),
                                   hostApp: terminalHost?.bundleId, bundleId: bundleId)
        if !isClaudeApp, approvals.count < ApprovalQueue.maxPending {
            entry.shownPill = popOutIfShared(pill: pillId, session: Self.boardKey(sessionId, pill: pillId, cwd: cwd),
                                             raw: sessionId, title: projectName)
        }
        guard approvals.enqueue(entry) == .accepted else {
            nbLog("PermissionRequest \(tool): \(ApprovalQueue.maxPending) already waiting, asked in the terminal")
            Task.detached { [weak self] in
                self?.sendLine(fd: fd, text: #"{"permissionDecision":"ask"}"#)
                close(fd)
            }
            return
        }
        let boardSessionKey = Self.boardKey(sessionId, pill: pillId, cwd: cwd)
        approvals.clearTimedOut(pillId: pillId, sessionKey: boardSessionKey)
        activeSessionId = sessionId

        upsertTask(pill: pillId,
                   display: PillSessionRegistry.Display(session: sessionId,
                                                        projectName: isClaudeApp ? rawAgent : projectName,
                                                        cwd: isClaudeApp ? "" : cwd, hostApp: terminalHost?.bundleId,
                                                        bundleId: bundleId),
                   working: true, externalAgent: isClaudeApp ? rawAgent : nil)
        syncPill(pillId)
        AgentAlerts.shared.post(.approval, pill: pillId, detail: "")

        // Monitor fd: if the agent closes the connection (answered in its own UI), drop the
        // request. The cancel handler closes the fd — never close it anywhere else.
        let entryId = entry.id
        let capturedPillId = entry.displayPill
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in
            guard let self, self.approvals.contains(id: entryId) else { return }
            self.removeApproval(id: entryId, note: self.handledNote(pill: capturedPillId))
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        approvalSources[entryId] = source

        // Safety timeout — drop without a decision. nb-hook reads EOF from the cancel
        // handler's close and exits; the agent asks again itself.
        // Copilot/Muse use 110s (their relay waits 118s but their hook timeout is 120s, leaving little margin).
        let waitTimeout: Double = (isCopilotRequest || isMuseRequest) ? 110 : 115
        DispatchQueue.main.asyncAfter(deadline: .now() + waitTimeout) { [weak self] in
            guard let self, self.approvals.contains(id: entryId) else { return }
            self.removeApproval(id: entryId, note: self.waitingNote(pill: capturedPillId), timedOut: true)
        }

        showApprovalHead()
    }

    /// What a permission is asked for, as the card shows it: the command, else the tool and
    /// the file or address it is about.
    static func approvalText(tool: String, input: [String: Any]) -> String {
        for key in ["command", "cmd", "CommandLine"] {
            if let text = input[key] as? String, !text.isEmpty { return text }
            if let parts = input[key] as? [String], !parts.isEmpty { return parts.joined(separator: " ") }
        }
        var name = AgentEdits.canonicalTool(tool)
        if name.hasPrefix("mcp__") {
            name = LiveActivity.start(tool: name, input: input)?.title
                ?? name.dropFirst(5).replacingOccurrences(of: "__", with: " · ")
        }
        let about = AgentEdits.path(input) ?? input["url"] as? String ?? input["query"] as? String ?? input["pattern"] as? String
        guard let about, !about.isEmpty else { return name }
        return "\(name) · \((about as NSString).abbreviatingWithTildeInPath)"
    }

    /// An agent waits for a permission that only its own window can give: the notch opens on
    /// the code page and says so. It folds back on its own.
    @MainActor
    func announceWaiting(agent: String, session: String, cwd: String, text: String) {
        let pill = "agent_\(agent)"
        let name = PillCatalog.definition(for: pill)?.name ?? agent.capitalized
        nbLog("\(name) waits for a permission in its own window")
        LiveCodeFeed.shared.waiting(text, agent: name, session: Self.boardKey(session, pill: pill, cwd: cwd), pill: pill)
        AgentAlerts.shared.post(.approval, pill: pill, detail: "")
        let state = AppState.shared
        guard AgentAlerts.shared.opensNotch(.approval), state.pendingApproval == nil, state.pendingQuestion == nil, state.mode != .expanded else { return }
        NotificationCenter.default.post(name: .hookExpand, object: IslandView.liveCode)
    }

    // MARK: - Antigravity command approval (blocking — its PreToolUse hook waits)

    /// UserDefaults key of Settings → Antigravity → Approve commands from the notch.
    static let agyApprovalsKey = "agyApprovalsEnabled"

    /// Antigravity's PreToolUse hook needs this long (seconds) for a card to wait for a click:
    /// the hooks Coucou wrote before had 10 s and must be installed again.
    static let agyApprovalHookTimeout = 120

    /// The command to put on a card, and how long it may wait, when Antigravity is about to
    /// run a shell command it has no rule for; nil when Antigravity decides on its own.
    /// Runs on the socket's thread: reads UserDefaults and Antigravity's small config files.
    static func agyApprovalGate(_ payload: [String: Any]) -> (command: String, waitSeconds: Double)? {
        #if APPSTORE
        return nil
        #else
        guard UserDefaults.standard.object(forKey: agyApprovalsKey) as? Bool ?? true,
              payload["nook_agent"] as? String == "antigravity" else { return nil }
        let tool = payload["tool_name"] as? String ?? ""
        guard tool == "run_command" || tool.hasSuffix(":run_command") else { return nil }
        let input = payload["tool_input"] as? [String: Any] ?? [:]
        let command = (input["command"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty else { return nil }
        // Nook gives up 10 s before Antigravity stops waiting for the hook.
        guard let timeout = agyPreToolTimeout(), timeout >= agyApprovalHookTimeout else { return nil }
        let rules = AgyPermissionRules.load(cwd: payload["cwd"] as? String ?? "")
        guard rules.verdict(for: command) == .unknown else { return nil }
        return (command, min(Double(timeout - 10), 110))
        #endif
    }

    /// Antigravity is waiting on its PreToolUse hook for a command: puts it on the approval
    /// card. Allow and Deny answer the hook; Reply in terminal, the timeout or Antigravity
    /// giving up hand the choice back to Antigravity's own prompt.
    @MainActor
    func processAgyApproval(fd: Int32, payload: [String: Any], command: String, waitSeconds: Double) {
        let sessionId = payload["session_id"] as? String ?? "unknown"
        let cwd = payload["cwd"] as? String ?? ""
        let projectName = sessionName(payload, cwd: cwd)
        let pillId = "agent_antigravity"
        let tool = payload["tool_name"] as? String ?? "run_command"
        let inputKey = Self.approvalInputKey(payload["tool_input"] as? [String: Any] ?? [:])
        nbLog("Antigravity command waits for the notch [\(sessionId.prefix(8))]")

        let entry = QueuedApproval(id: UUID(), fd: fd, sessionId: sessionId, pillId: pillId,
                                   projectName: projectName, cwd: cwd, tool: tool,
                                   command: command, inputKey: inputKey)
        guard approvals.enqueue(entry) == .accepted else {
            nbLog("Antigravity command: \(ApprovalQueue.maxPending) already waiting, asked in Antigravity")
            Task.detached { [weak self] in
                self?.sendLine(fd: fd, text: #"{"permissionDecision":"ask"}"#)
                close(fd)
            }
            return
        }
        // Tells the hook the card is up, so it waits for a click instead of giving up after a
        // few seconds. Written before anything else can answer or close this fd.
        sendLine(fd: fd, text: #"{"pending":true}"#)
        let boardSessionKey = Self.boardKey(sessionId, pill: pillId, cwd: cwd)
        approvals.clearTimedOut(pillId: pillId, sessionKey: boardSessionKey)
        activeSessionId = sessionId

        // Same display as the session's other events (processEvent: an external agent pill).
        upsertTask(pill: pillId,
                   display: PillSessionRegistry.Display(session: sessionId, projectName: "antigravity",
                                                        cwd: "", hostApp: nil,
                                                        bundleId: payload["bundle_id"] as? String ?? ""),
                   working: true, externalAgent: "antigravity")
        AppState.shared.updateTask(id: pillId, state: .approval)
        AgentAlerts.shared.post(.approval, pill: pillId, detail: "")

        // The hook hung up (Antigravity stopped waiting, or the turn was cancelled): drop the
        // card. The cancel handler closes the fd — never close it anywhere else.
        let entryId = entry.id
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in
            guard let self, self.approvals.contains(id: entryId) else { return }
            self.removeApproval(id: entryId, note: self.handledNote(pill: pillId))
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        approvalSources[entryId] = source

        // Give up before Antigravity does: the hook then answers "ask" and Antigravity asks itself.
        DispatchQueue.main.asyncAfter(deadline: .now() + waitSeconds) { [weak self] in
            guard let self, self.approvals.contains(id: entryId) else { return }
            self.removeApproval(id: entryId, note: self.waitingNote(pill: pillId), timedOut: true)
        }

        showApprovalHead()
    }

    #if !APPSTORE
    /// Timeout (seconds) of Coucou's PreToolUse hook in ~/.gemini/config/hooks.json, nil if absent.
    static func agyPreToolTimeout() -> Int? {
        guard let data = try? Data(contentsOf: agyHooksURL),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let coucou = root["coucou"] as? [String: Any],
              let groups = coucou["PreToolUse"] as? [[String: Any]] else { return nil }
        for group in groups {
            for hook in group["hooks"] as? [[String: Any]] ?? [] {
                guard let cmd = hook["command"] as? String, cmd.contains("nb-hook") else { continue }
                // Antigravity's default when no timeout is written is 30 s.
                return (hook["timeout"] as? NSNumber)?.intValue ?? 30
            }
        }
        return nil
    }
    #endif

    /// Called by ApprovalView buttons and the iPhone. Writes the decision to the waiting
    /// nb-hook of request `id` — the one that was on screen. A click that lands after the
    /// card moved on to another request is ignored, so it can never answer the wrong one.
    @MainActor
    func sendApprovalDecision(_ decision: String, for id: UUID? = nil) {
        #if !APPSTORE
        // The onboarding's « try it » card: nothing waits behind it, the onboarding hears the click.
        if AppState.shared.pendingApproval?.sessionId == OnboardingCenter.pretendSession, approvals.isEmpty {
            OnboardingCenter.shared.clearPretendApproval()
            OnboardingCenter.shared.pretendApprovalAnswered(decision)
            return
        }
        #endif
        // Only intercept a demo card — a real card has a queued request behind it.
        if DemoEngine.shared.isActive,
           AppState.shared.pendingApproval?.sessionId == "demo_session",
           approvals.isEmpty {
            let s = AppState.shared
            s.pendingApproval = nil
            s.isPinned = false
            s.view = s.lastUserView
            DemoEngine.shared.handleApprovalDecision(decision)
            return
        }
        guard let head = approvals.head else {
            // A card with nothing behind it any more: just close it.
            let s = AppState.shared
            s.pendingApproval = nil
            s.isPinned = false
            s.view = s.lastUserView
            return
        }
        if let id, id != head.id {
            nbLog("Approval decision for a request no longer on the card, ignored")
            return
        }

        let json: String
        switch decision {
        case "allow":  json = #"{"permissionDecision":"allow"}"#
        case "always": json = #"{"permissionDecision":"always"}"#
        case "ask":    json = #"{"permissionDecision":"ask"}"#
        // Plan approval (ExitPlanMode): the hook turns "mode" into a setMode permission update.
        case "plan_auto":    json = #"{"permissionDecision":"allow","mode":"auto"}"#
        case "plan_default": json = #"{"permissionDecision":"allow","mode":"default"}"#
        // Reject the plan and stop Claude, so the change can be typed in the terminal.
        case "plan_change":  json = #"{"permissionDecision":"change_plan"}"#
        default:       json = #"{"permissionDecision":"deny"}"#
        }
        // The recap only counts allow / always / deny ("ask" hands the choice back to the agent).
        let recapDecision = ["plan_auto": "allow", "plan_default": "allow", "plan_change": "deny"][decision] ?? decision
        if decision != "ask" { RecapStore.shared.recordDecision(pillId: head.pillId, decision: recapDecision) }
        removeApproval(id: head.id, answer: json)
        if decision == "plan_change" { ClaudeHost.activate(head.hostApp) }
    }

    /// The plan's first non-empty line without its Markdown heading marks, for the card.
    static func planTitle(_ plan: String?) -> String {
        let firstLine = plan?.split(separator: "\n")
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let title = firstLine.map { String($0.drop { $0 == "#" || $0 == " " }) } ?? ""
        return title.isEmpty ? "Plan" : title
    }

    // MARK: - Question request

    @MainActor
    func processQuestionRequest(fd: Int32, parsed: AskQuestion, payload: [String: Any]) {
        let state = AppState.shared
        let sessionId = payload["session_id"] as? String
                     ?? payload["conversation_id"] as? String
                     ?? "unknown"
        let cwd       = payload["cwd"]        as? String ?? ""
        let projectName = sessionName(payload, cwd: cwd)

        let rawAgent    = payload["nook_agent"] as? String ?? ""
        let termProgram = payload["term_program"]  as? String ?? ""
        let bundleId    = payload["bundle_id"]     as? String ?? ""
        let isCursorEditor = bundleId.lowercased() == "com.todesktop.230313mzl4w4u92"
        let isVSCodeEditor = !isCursorEditor && (
            termProgram.lowercased().contains("vscode") ||
            bundleId.lowercased().contains("vscode"))
        #if !APPSTORE
        let isCodexRequest = rawAgent == "codex"
        #else
        let isCodexRequest = false
        #endif
        let pillId: String
        if isCodexRequest {
            pillId = "agent_codex"
        } else if isCursorEditor {
            pillId = "agent_cursor"
        } else {
            pillId = "integration_claude"
        }
        // Terminal sessions: only when turned on in Settings, else the terminal asks itself.
        let terminalHost = isCursorEditor || isVSCodeEditor ? nil
            : ClaudeHost.terminal(termProgram: termProgram, bundleId: bundleId)
        let isTerminal = terminalHost != nil && ClaudeHost.terminalCardsEnabled
        guard isCodexRequest || isCursorEditor || isVSCodeEditor || isTerminal else {
            Task.detached { [weak self] in
                self?.sendLine(fd: fd, text: #"{"permissionDecision":"ask"}"#)
                close(fd)
            }
            return
        }

        // Several sessions can wait on a question at once: they queue, the card shows the
        // oldest, and each answer goes back to the session that asked. A session asking again
        // replaces its own older question; past the cap, the newest goes back to its terminal.
        // A session that shares its pill with another pops out into a pill of its own while
        // it waits (SessionBoard), so the question shows under its own title.
        let key = Self.boardKey(sessionId, pill: pillId, cwd: cwd)
        approvals.clearTimedOut(pillId: pillId, sessionKey: key)
        var entry = QueuedQuestion(id: UUID(), fd: fd, sessionId: key,
                                   pillId: pillId, projectName: projectName, cwd: cwd, question: parsed)
        if questions.count < QuestionQueue.maxPending
            || questions.entries.contains(where: { $0.sessionId == key && $0.pillId == pillId }) {
            entry.shownPill = popOutIfShared(pill: pillId, session: key, raw: sessionId, title: projectName)
        }
        switch questions.enqueue(entry) {
        case .rejectedFull:
            nbLog("Question: \(QuestionQueue.maxPending) already waiting, asked in the terminal")
            Task.detached { [weak self] in
                self?.sendLine(fd: fd, text: #"{"permissionDecision":"ask"}"#)
                close(fd)
            }
            return
        case .accepted(let replaced?):
            let oldSource = questionSources.removeValue(forKey: replaced.id)
            let oldFD = replaced.fd
            Task.detached { [weak self] in
                self?.sendLine(fd: oldFD, text: #"{"permissionDecision":"ask"}"#)
                DispatchQueue.main.async { oldSource?.cancel() }
            }
        case .accepted(nil):
            break
        }
        activeSessionId = sessionId

        upsertTask(pill: pillId,
                   display: PillSessionRegistry.Display(session: sessionId, projectName: projectName,
                                                        cwd: cwd, hostApp: terminalHost?.bundleId,
                                                        bundleId: bundleId),
                   working: true, externalAgent: nil)
        syncPill(pillId)
        AgentAlerts.shared.post(.question, pill: pillId, detail: "")

        // Monitor fd: if the agent closes the connection (stopped or answered in its own UI),
        // drop the question. The cancel handler closes the fd — never close it anywhere else.
        let entryId = entry.id
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in
            guard let self, self.questions.contains(id: entryId) else { return }
            self.removeQuestion(id: entryId)
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        questionSources[entryId] = source

        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            guard let self, self.questions.contains(id: entryId) else { return }
            // Send "ask" so nb-hook exits cleanly; Claude Code re-asks in terminal.
            self.removeQuestion(id: entryId, answer: #"{"permissionDecision":"ask"}"#)
        }

        showQuestionHead()
    }

    /// "VS Code", "Warp"… — where the session behind a Claude Code pill runs.
    @MainActor
    func claudeHostName(pill: String) -> String {
        if PillCatalog.basePillId(pill) == "agent_claude-desktop" { return "Claude" }
        return ClaudeHost.name(for: AppState.shared.tasks.first { $0.id == pill }?.hostApp)
    }

    /// Requests of the Claude app that only its own dialog can grant: the computer-use access
    /// to apps and to the whole screen.
    nonisolated static func answeredOnlyInClaudeApp(_ tool: String) -> Bool {
        let name = tool.lowercased()
        return name.hasSuffix("request_access") || name.hasSuffix("request_full_control")
    }

    /// Records the session an event came from, then refreshes its card.
    /// `externalAgent` is the validated `coucou_agent` name for a third-party agent pill,
    /// nil for a workspace pill.
    @MainActor
    func upsertTask(pill: String, display: PillSessionRegistry.Display,
                            working: Bool, externalAgent: String?) {
        sessions.note(pill: pill, display: display, working: working)
        if let externalAgent {
            upsertExternalAgent(id: pill, name: externalAgent, bundleId: display.bundleId)
        } else {
            upsertWorkspaceTask(id: pill, projectName: display.projectName, cwd: display.cwd,
                                hostApp: display.hostApp, bundleId: display.bundleId,
                                session: display.session)
        }
    }

    /// Updates or transiently creates a workspace pill (VS Code or Cursor) task, or a session's
    /// own pill. If the task already exists (persistent), just updates name/cwd.
    /// If missing (transient), creates it and inserts after the main pill (a session's own
    /// pill: after its client's).
    /// Name, cwd and terminal belong to the session that owns the pill (the oldest one
    /// still running), so a second session under the same client cannot rename the card,
    /// or send "Open terminal" elsewhere, out from under the first.
    @MainActor
    func upsertWorkspaceTask(id: String, projectName: String, cwd: String = "", hostApp: String? = nil, bundleId: String = "", session: String) {
        let state = AppState.shared
        if let idx = state.tasks.firstIndex(where: { $0.id == id }) {
            guard sessions.ownsDisplay(pill: id, session: session) else { return }
            state.tasks[idx].name = projectName
            if !cwd.isEmpty { state.tasks[idx].sessionCwd = cwd }
            if !session.isEmpty { state.tasks[idx].sessionId = session }
            if PillCatalog.basePillId(id) == "integration_claude" { state.tasks[idx].hostApp = hostApp }
            if !bundleId.isEmpty { state.tasks[idx].sessionBundleId = bundleId }
            return
        }
        // Transient: create and insert after the main pill
        let def = PillCatalog.definition(for: id)
        let color = def?.color ?? "#C0C4CC"
        let source = def?.source ?? .agent
        var task = AgentTask(id: id, name: projectName, color: color,
                             state: .idle, steps: [], source: source, isIntegration: true)
        if task.pill == "integration_claude" { task.hostApp = hostApp }
        if !bundleId.isEmpty { task.sessionBundleId = bundleId }
        if !session.isEmpty { task.sessionId = session }
        // A session's own pill goes after its client's other pills, so they stay together.
        if let sibling = state.tasks.lastIndex(where: { $0.pill == task.pill }) {
            state.tasks.insert(task, at: sibling + 1)
        } else if let mainIdx = state.tasks.firstIndex(where: { $0.id == state.mainPillId }) {
            state.tasks.insert(task, at: mainIdx + 1)
        } else {
            state.tasks.insert(task, at: 0)
        }
        if state.focusId == nil { state.focusId = id }
        state.syncMode()
    }

    // MARK: - Badge helpers

    @MainActor
    func setPillBadge(id: String, badge: PillBadge) {
        let state = AppState.shared
        guard let idx = state.tasks.firstIndex(where: { $0.id == id }) else { return }
        state.tasks[idx].pillBadge = badge
    }

    @MainActor
    func clearPillBadge(id: String) {
        let state = AppState.shared
        guard let idx = state.tasks.firstIndex(where: { $0.id == id }) else { return }
        state.tasks[idx].pillBadge = nil
    }

    // MARK: - Project name alias mapping

    /// The pill's name: the session's /rename title, else the folder the session started
    /// in (the hook reads both from the transcript), else the current cwd's folder.
    func sessionName(_ payload: [String: Any], cwd: String) -> String {
        if let title = payload["session_title"] as? String, !title.isEmpty { return title }
        let root = payload["session_root"] as? String ?? ""
        let rawName = URL(fileURLWithPath: root.isEmpty ? cwd : root).lastPathComponent
        return aliasProjectName(rawName.isEmpty ? "Session" : rawName)
    }

    func aliasProjectName(_ name: String) -> String {
        let aliases: [String: String] = [
            "nook": "Nook",
        ]
        return aliases[name.lowercased()] ?? name
    }

    // MARK: - Localized step labels

    func localizedStep(tool rawTool: String, input: [String: Any]) -> String {
        let tool = AgentEdits.canonicalTool(rawTool)
        let labels: [String: String] = [
            "Bash":         String(localized: "step.runs",       defaultValue: "Runs"),
            "Read":         String(localized: "step.reads",      defaultValue: "Reads"),
            "Write":        String(localized: "step.writes",     defaultValue: "Writes"),
            "Edit":         String(localized: "step.edits",      defaultValue: "Edits"),
            "Glob":         String(localized: "step.searches",   defaultValue: "Searches"),
            "Grep":         String(localized: "step.searches",   defaultValue: "Searches"),
            "WebSearch":    String(localized: "step.web-search", defaultValue: "Searches the web"),
            "WebFetch":     String(localized: "step.fetches",    defaultValue: "Fetches"),
            "TodoWrite":    String(localized: "step.tasks",      defaultValue: "Tasks"),
            "Task":         String(localized: "step.agent",      defaultValue: "Agent"),
            "LS":           String(localized: "step.lists",      defaultValue: "Lists"),
            "MultiEdit":    String(localized: "step.edits",      defaultValue: "Edits"),
            "NotebookEdit": String(localized: "step.notebook",   defaultValue: "Notebook"),
            // Codex tools
            "apply_patch":  String(localized: "step.edits",     defaultValue: "Edits"),
            "update_plan":  String(localized: "step.tasks",     defaultValue: "Tasks"),
            "spawn_agent":  String(localized: "step.agent",     defaultValue: "Agent"),
            // Antigravity tools
            "ask_question": String(localized: "step.needs-input", defaultValue: "Needs input"),
        ]
        let labelTool = tool == "ask_question" || tool.hasSuffix(":ask_question") ? "ask_question" : tool
        var label = labels[labelTool] ?? tool

        // Codex MCP tools arrive as mcp__server__tool — show "server · tool"
        if tool.hasPrefix("mcp__") {
            let rest = String(tool.dropFirst(5))
            let parts = rest.components(separatedBy: "__")
            label = parts.count >= 2 ? "\(parts[0]) · \(parts.dropFirst().joined(separator: "__"))" : rest
        }

        // Bash: infer a more precise verb from the command
        if tool == "Bash", let cmd = (input["command"] ?? input["cmd"] ?? input["CommandLine"]) as? String {
            return "\(bashVerb(cmd)) · \(oneLine(cmd))"
        }

        // apply_patch: extract the first file name from the patch
        if tool == "apply_patch", let patch = (input["command"] ?? input["patch"] ?? input["patchText"] ?? input["input"]) as? String {
            for line in patch.split(separator: "\n") {
                for prefix in ["*** Update File: ", "*** Add File: ", "*** Delete File: "] {
                    if line.hasPrefix(prefix) {
                        let path = String(line.dropFirst(prefix.count))
                        return "\(label) · \(URL(fileURLWithPath: path).lastPathComponent)"
                    }
                }
            }
            return AgentEdits.path(input).map { "\(label) · \(URL(fileURLWithPath: $0).lastPathComponent)" } ?? label
        }

        // ask_question: extract the question string
        if (tool == "ask_question" || tool.hasSuffix(":ask_question")),
           let questions = input["questions"] as? [[String: Any]],
           let firstQ = questions.first?["question"] as? String,
           !firstQ.trimmingCharacters(in: .whitespaces).isEmpty {
            return "\(label) · \(oneLine(firstQ))"
        }

        if let file = AgentEdits.path(input), AgentEdits.isEditTool(tool) {
            return "\(label) · \(URL(fileURLWithPath: file).lastPathComponent)"
        } else if let cmd = input["command"] as? String {
            return "\(label) · \(oneLine(cmd))"
        } else if let file = AgentEdits.path(input) {
            return "\(label) · \(URL(fileURLWithPath: file).lastPathComponent)"
        } else if let query = input["query"] as? String {
            return "\(label) · \(oneLine(query))"
        }
        return label
    }

    /// Infers a localized verb from a shell command's first word.
    func bashVerb(_ command: String) -> String {
        let first = command.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
        switch first {
        case "cat", "bat", "head", "tail", "less", "more", "nl": return String(localized: "step.reads",    defaultValue: "Reads")
        case "rg", "grep", "find", "fd", "ls", "tree", "wc":    return String(localized: "step.searches", defaultValue: "Searches")
        default: break
        }
        let testRunners = ["pytest", "vitest", "jest", "npm test", "npm run test",
                           "cargo test", "go test", "swift test", "make test",
                           "xcodebuild test", "unittest"]
        if testRunners.contains(where: { command.contains($0) }) { return String(localized: "step.tests", defaultValue: "Tests") }
        return String(localized: "step.runs", defaultValue: "Runs")
    }

    /// Collapses whitespace so a multi-line command stays one ticker row.
    func oneLine(_ text: String, limit: Int = 60) -> String {
        let collapsed = text.split(whereSeparator: { $0.isNewline || $0 == "\t" })
                            .joined(separator: " ")
        return collapsed.count > limit ? String(collapsed.prefix(limit)) + "…" : collapsed
    }

    // MARK: - Logging

    func nbLog(_ message: String) {
        appendAppLog("nb.log", message)
    }

    func sendLine(fd: Int32, text: String) {
        let bytes = Array((text + "\n").utf8)
        bytes.withUnsafeBytes { buffer in
            var sent = 0
            while sent < buffer.count {
                let n = Darwin.send(fd, buffer.baseAddress! + sent, buffer.count - sent, 0)
                if n <= 0 { break }
                sent += n
            }
        }
    }


    // Stored staging buffers used across HookServer installer extensions
    var _pendingHooksData: Data?
    var _pendingHooksOriginal: Data?
    var _pendingStatusLineData: Data?
    var _pendingStatusLineOriginal: Data?
    var _pendingPreviousData: Data?
    var _pendingDeletePrevious: Bool = false
    #if !APPSTORE
    var _pendingGeminiData: Data?
    var _pendingGeminiFingerprint: String?
    var _pendingAgyData: Data?
    var _pendingAgyFingerprint: String?
    var _pendingCodexData: Data?
    var _pendingCodexFingerprint: String?
    var _pendingCopilotData: Data?
    var _pendingCopilotFingerprint: String?
    var _pendingMuseData: Data?
    var _pendingMuseFingerprint: String?
    var _pendingOpenCodeContent: String?
    var _pendingOpenCodeFingerprint: String?
    var _pendingAmpContent: String?
    var _pendingAmpFingerprint: String?
    var _pendingHermesPluginContent: String?
    var _pendingHermesPluginFingerprint: String?
    var _pendingHermesConfigContent: String?
    var _pendingHermesConfigFingerprint: String?
    #endif

}

// MARK: - Notification names for hook server → controller communication

extension Notification.Name {
    static let hookExpand = Notification.Name("nook.hookExpand")
}


// MARK: - Bundled hook relay scripts (Resources/Hooks/)

func loadBundledHookScript(name: String, ext: String) -> String {
    guard let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Hooks")
            ?? Bundle.main.url(forResource: name, withExtension: ext),
          let text = try? String(contentsOf: url, encoding: .utf8) else {
        appendAppLog("nb.log", "Missing bundled hook script: \(name).\(ext)")
        return ""
    }
    return text
}

var nbHookShellWrapper: String { loadBundledHookScript(name: "nb-hook", ext: "sh") }
var nbHookPythonGitHub: String { loadBundledHookScript(name: "nb-hook-github", ext: "py") }
var nbHookPythonAppStore: String { loadBundledHookScript(name: "nb-hook-appstore", ext: "py") }

extension HookServer {
    /// What stopped a Claude Code turn, from its StopFailure hook: Claude Code's own message when
    /// it sends one, else a sentence for the kind of error. nil when nothing says.
    static func stopFailureDetail(_ payload: [String: Any]) -> String? {
        for key in ["error_message", "error_details", "message"] {
            if let text = payload[key] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return DiffEngine.toOneLine(text)
            }
        }
        if let error = payload["error"] as? [String: Any], let text = error["message"] as? String, !text.isEmpty {
            return DiffEngine.toOneLine(text)
        }
        let kind = (payload["error_type"] as? String) ?? (payload["error"] as? String) ?? ""
        switch kind {
        case "rate_limit":            return String(localized: "Claude's rate limit is reached. Try again in a moment.")
        case "overloaded":            return String(localized: "Claude is overloaded. Try again in a moment.")
        case "authentication_failed", "oauth_org_not_allowed":
                                      return String(localized: "Claude Code is not signed in, or its key is no longer valid.")
        case "billing_error":         return String(localized: "Billing problem on the Claude account.")
        case "server_error":          return String(localized: "Claude's servers had a problem. Try again.")
        case "max_output_tokens":     return String(localized: "The answer was too long and was cut.")
        case "model_not_found":       return String(localized: "This model is not available.")
        default:
            // Claude Code often sends only `error: "unknown"`: its last message then usually
            // carries the API's own words ("API Error: 529 Overloaded…").
            if let last = payload["last_assistant_message"] as? String,
               last.range(of: "error", options: .caseInsensitive) != nil {
                return DiffEngine.toOneLine(last)
            }
            // A readable error is shown as it is; "unknown" or a bare status code says nothing.
            return kind.count > 3 && Int(kind) == nil && kind != "unknown" ? kind : nil
        }
    }
}
