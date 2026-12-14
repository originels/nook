import Darwin
import Foundation

#if !APPSTORE
// MARK: - ServiceWatcher
// Sees the commands of online services start on this Mac, whoever starts them: a terminal, an
// editor, a script. It looks at the list of processes four times a second (0.03 ms each) and
// reads the arguments of the new ones that bear a known name. Nothing is kept, nothing leaves
// the Mac, and at most two plain words of a command are shown, never its options or keys.

final class ServiceWatcher: @unchecked Sendable {
    static let shared = ServiceWatcher()

    // Touched on `queue` only.
    private let queue = DispatchQueue(label: "nook.service-watcher", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var known: Set<pid_t> = []
    private var buffer = [pid_t](repeating: 0, count: 4096)
    /// A process just forked still bears its shell's name: it is looked at again.
    private var young: [pid_t: Int] = [:]
    private var running: [Key: Run] = [:]

    private struct Key: Hashable { let service: LiveService; let title: String }
    private struct Run { var operation: LiveService.Operation; var pids: Set<pid_t> }

    func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            known = list()   // what runs already is not news
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 1, repeating: 0.25, leeway: .milliseconds(80))
            timer.setEventHandler { [weak self] in self?.look() }
            timer.resume()
            self.timer = timer
        }
    }

    private func list() -> Set<pid_t> {
        var count = Int(proc_listallpids(&buffer, Int32(buffer.count * MemoryLayout<pid_t>.size)))
        if count >= buffer.count {
            buffer = [pid_t](repeating: 0, count: buffer.count * 2)
            count = Int(proc_listallpids(&buffer, Int32(buffer.count * MemoryLayout<pid_t>.size)))
        }
        return Set(buffer.prefix(max(0, count)))
    }

    private func look() {
        let now = list()
        guard !now.isEmpty else { return }
        let fresh = now.subtracting(known)
        known = now
        for (key, run) in running {
            let left = run.pids.intersection(now)
            if left.isEmpty {
                running[key] = nil
                let operation = run.operation
                Task { @MainActor in LiveCodeFeed.shared.serviceEnded(operation) }
            } else if left != run.pids { running[key]?.pids = left }
        }
        guard !fresh.isEmpty || !young.isEmpty else { return }
        for pid in fresh { young[pid] = 3 }
        for (pid, tries) in young {
            if !now.contains(pid) || inspect(pid) || tries <= 1 { young[pid] = nil } else { young[pid] = tries - 1 }
        }
    }

    /// True once the process is known for what it is.
    private func inspect(_ pid: pid_t) -> Bool {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        guard info.pbi_uid == getuid(), info.pbi_ppid != UInt32(getpid()) else { return true }
        let name = withUnsafeBytes(of: &info.pbi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }.lowercased()
        guard LiveService.isTool(name) || ["node", "bun", "deno", "ruby"].contains(name) || name.hasPrefix("python")
                || name.hasPrefix("npm ") || name.hasPrefix("docker") else { return false }
        let arguments = Self.arguments(pid)
        guard !arguments.isEmpty else { return false }
        let words = LiveService.words(ofProcess: arguments)
        guard let operation = LiveService.operation(words: words) else { return true }
        let folder = Self.folder(pid)
        if operation.service == .github, Self.isBackstage(folder: folder, words: words) { return true }

        let key = Key(service: operation.service, title: operation.title)
        if running[key] != nil {
            running[key]?.pids.insert(pid)   // npx, then the tool it starts
            return true
        }
        running[key] = Run(operation: operation, pids: [pid])
        let command = Self.shownCommand(words, operation)
        let origin = Self.origin(of: pid_t(info.pbi_ppid))
        let shortFolder = (folder as NSString).abbreviatingWithTildeInPath
        Task { @MainActor in
            guard !LiveCodeFeed.shared.alreadyShows(operation) else { return }
            appendAppLog("nb.log", "Service command: \(operation.service.rawValue) \(operation.title) · \(origin.logName)")
            LiveCodeFeed.shared.serviceStarted(operation, command: command, folder: shortFolder, origin: origin)
        }
        return true
    }

    /// The tool and its plain words: "wrangler deploy", without options nor values.
    private static func shownCommand(_ words: [String], _ operation: LiveService.Operation) -> String {
        let skips: Set<String> = ["npx", "bunx", "pnpx", "npm", "exec", "sudo"]
        let plain = words.map { ($0 as NSString).lastPathComponent.components(separatedBy: "@")[0] }
            .drop { skips.contains($0) || $0.hasPrefix("-") }
        guard let tool = plain.first else { return operation.title }
        if tool == "curl" { return "curl (\(operation.service.name))" }
        if tool == "git" { return "git \(operation.title.lowercased())" }
        let verbs = plain.dropFirst().filter { $0.count <= 24 && $0.range(of: "^[a-z][a-z:-]*$", options: .regularExpression) != nil }
        return ([tool] + verbs.prefix(2)).joined(separator: " ")
    }

    /// Package managers and agents update their own copies of repositories: not the user's work.
    private static func isBackstage(folder: String, words: [String]) -> Bool {
        let home = NSHomeDirectory()
        let places = [folder] + words.filter { $0.hasPrefix("/") }
        return places.contains { place in
            ["/opt/homebrew", "/usr/local", "/private/var", "/var/folders", home + "/Library", home + "/."].contains { place.hasPrefix($0) }
                || place.contains("/.build/") || place.contains("/SourcePackages/") || place.contains("/node_modules/")
        }
    }

    // MARK: Who started it

    /// Goes up from a process to the agent or the app it belongs to.
    private static func origin(of parent: pid_t) -> ServiceOrigin {
        var pid = parent, app: String? = nil
        for _ in 0..<24 where pid > 1 {
            let path = path(pid)
            if let agent = agent(path: path, pid: pid) { return .agent(agent) }
            // The outermost app: "Code Helper.app" is inside "Visual Studio Code.app", and some
            // tools live in an app they do not come from (Xcode's git, Python.app).
            if let range = path.range(of: ".app/Contents/") { app = path[..<range.lowerBound] + ".app" }
            // `login`, between Terminal and its shell, belongs to the system: only the short form can be read.
            var info = proc_bsdshortinfo()
            let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { break }
            pid = pid_t(info.pbsi_ppid)
        }
        return app.map { .app($0) } ?? .unknown
    }

    private static func agent(path: String, pid: pid_t) -> String? {
        if path.contains("/claude/versions/") || path.contains("/claude-code/") { return "integration_claude" }
        let named = ["claude": "integration_claude", "codex": "agent_codex", "gemini": "agent_gemini",
                     "copilot": "agent_copilot", "opencode": "agent_opencode", "cursor-agent": "agent_cursor"]
        let name = (path as NSString).lastPathComponent
        if let agent = named[name] { return agent }
        guard name == "node" || name == "bun" else { return nil }
        let script = arguments(pid).dropFirst().first { !$0.hasPrefix("-") } ?? ""
        let packages = ["@anthropic-ai/claude-code": "integration_claude", "@openai/codex": "agent_codex",
                        "@google/gemini-cli": "agent_gemini", "@github/copilot": "agent_copilot"]
        return packages.first { script.contains($0.key) }?.value ?? named[(script as NSString).lastPathComponent]
    }

    private static func path(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
    }

    // MARK: The system

    private static func arguments(_ pid: pid_t) -> [String] {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = min(40, Int(bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }))
        var at = 4
        while at < size, bytes[at] != 0 { at += 1 }   // the program's path
        while at < size, bytes[at] == 0 { at += 1 }
        var out: [String] = []
        // Stops at the last argument: what follows is the environment, which is never read.
        while out.count < count, at < size {
            var end = at
            while end < size, bytes[end] != 0 { end += 1 }
            out.append(String(decoding: bytes[at..<end], as: UTF8.self))
            at = end + 1
        }
        return out
    }

    private static func folder(_ pid: pid_t) -> String {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return "" }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
#endif
