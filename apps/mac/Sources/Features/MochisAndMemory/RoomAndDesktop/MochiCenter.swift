#if !APPSTORE
import AppKit
import CoreServices
import SwiftUI

// When a Mochi finishes on its own (its scheduled run, started by launchd while Coucou may be
// anywhere), Mochi says so in the notch: who finished, the first line of what it wrote, Read.
// Watching costs nothing at rest: FSEvents wakes Coucou only when brain writes in
// ~/CoucouBrain/.state/agents/ or a Mochi's file changes in ~/CoucouBrain/agents/.
//

@MainActor
final class MochiCenter: ObservableObject {
    static let shared = MochiCenter()

    struct Finished: Equatable {
        let id: String
        let name: String
        let preview: String
        let file: String
        /// Its skin: the Mochi in the notch takes its colour and outfit, the card its light.
        let color: String
        let outfit: String
        /// A repo Mochi's work, waiting for the click: its run (brain's key for it) and what it proposes
        var runT: String? = nil
        var proposal: BrainMochiProposal? = nil
        /// Done in Coucou Cloud: the card says so
        var cloud = false
        /// An autonomous Mochi already did it: the card says what, with a link, and asks nothing
        var autoDone = false
        var autoURL: String? = nil
    }

    /// The click on a proposal is being done (push, PR, post): the card shows it.
    @Published private(set) var applying = false
    @Published private(set) var applyError: String?

    /// The Mochis, as brain lists them (reloaded when a Mochi's file changes).
    @Published private(set) var mochis: [BrainMochi] = []

    /// The finished run the notch card shows.
    @Published private(set) var finished: Finished?

    private var stream: FSEventStreamRef?
    private static let lastSeenKey = "mochiLastSeenRun"
    private static var brain: URL { URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("CoucouBrain") }
    private static var runsDir: URL { agentsFolder(in: brain.appendingPathComponent(".state")) }

    /// `<parent>/agents`, moved over from the `mochis` folder older versions wrote.
    private static func agentsFolder(in parent: URL) -> URL {
        let dir = parent.appendingPathComponent("agents")
        let legacy = parent.appendingPathComponent("mochis")
        let files = FileManager.default
        if !files.fileExists(atPath: dir.path), files.fileExists(atPath: legacy.path) {
            do { try files.moveItem(at: legacy, to: dir) } catch { return legacy }
        }
        return dir
    }

    func start() {
        guard stream == nil else { return }
        let dir = Self.runsDir
        // brain creates it on the first run; created empty here so it can be watched from now on
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        check(announce: false)   // runs already there are not news
        reloadMochis()
        let callback: FSEventStreamCallback = { _, _, _, _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                MochiCenter.shared.check(announce: true)
                MochiCenter.shared.reloadMochis()
            } }
        }
        let files = Self.agentsFolder(in: Self.brain)
        try? FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        guard let s = FSEventStreamCreate(nil, callback, nil, [dir.path, files.path] as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 2.0,
                                          FSEventStreamCreateFlags(kFSEventStreamCreateFlagNoDefer)) else { return }
        FSEventStreamSetDispatchQueue(s, DispatchQueue.main)
        FSEventStreamStart(s)
        stream = s
    }

    /// The last run of each Mochi: a scheduled one that went well and wasn't seen yet → the card.
    func check(announce: Bool) {
        var seen = UserDefaults.standard.dictionary(forKey: Self.lastSeenKey) as? [String: String] ?? [:]
        let dirs = (try? FileManager.default.contentsOfDirectory(at: Self.runsDir, includingPropertiesForKeys: nil)) ?? []
        var fresh: (id: String, t: String, file: String, proposal: BrainMochiProposal?, cloud: Bool, auto: BrainMochiAuto?)?
        for dir in dirs {
            let id = dir.lastPathComponent
            guard let text = try? String(contentsOf: dir.appendingPathComponent("runs.jsonl"), encoding: .utf8),
                  let line = text.split(separator: "\n").last,
                  let run = try? JSONDecoder().decode(BrainMochiRun.self, from: Data(line.utf8)) else { continue }
            if let last = seen[id], last >= run.t { continue }
            seen[id] = run.t
            // its team's lead speaks for it
            if let m = mochis.first(where: { $0.id == id }), MochiVoice.spokenFor(m, among: mochis) { continue }
            // what a Mochi did on its own: its schedule, something on GitHub, a site that fell or came back
            if run.status == "ok", ["schedule", "github", "watch"].contains(run.trigger), let file = run.file, run.t > (fresh?.t ?? "") {
                fresh = (id, run.t, file, run.proposal, run.cloud != nil, run.auto)
            }
        }
        UserDefaults.standard.set(seen, forKey: Self.lastSeenKey)
        guard announce, let fresh else { return }
        // set not to report in the notch (its editor → Where it reports)
        if mochis.first(where: { $0.id == fresh.id })?.quiet?.contains("notch") == true { return }
        let fm = Self.frontmatter(of: fresh.id)
        finished = Finished(id: fresh.id, name: fm["name"] ?? fresh.id, preview: Self.preview(of: fresh.file), file: fresh.file,
                            color: fm["color"].flatMap { $0.range(of: #"^#[0-9a-fA-F]{6}$"#, options: .regularExpression) != nil ? $0 : nil } ?? "#22D3EE",
                            outfit: fm["outfit"] ?? "none", runT: fresh.t, proposal: fresh.proposal, cloud: fresh.cloud,
                            autoDone: fresh.auto?.state == "applied", autoURL: fresh.auto?.url)
        // it tried on its own and GitHub said no: the card says why, and the click is there
        applyError = fresh.auto?.state == "failed" ? (fresh.auto?.error ?? "") : nil
        tryShow(attempts: 20)
    }

    /// Not over an approval, a question or a card being used: it waits its turn.
    private func tryShow(attempts: Int) {
        let s = AppState.shared
        let busy = s.pendingApproval != nil || s.pendingQuestion != nil || s.view == .greeting
            || (s.mode == .expanded && s.view != .mochi)
        if busy {
            if attempts > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.tryShow(attempts: attempts - 1) }
            }
            return
        }
        NotificationCenter.default.post(name: .hookExpand, object: IslandView.mochi)
        NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.proud)
        SoundEngine.shared.play("pop")
    }

    /// Which Mochis exist and which are on.
    func reloadMochis() {
        Task {
            guard let list = try? await BrainRunner.shared.run(["mochi", "list", "--json"], as: BrainMochiList.self) else { return }
            mochis = list.mochis
        }
    }

    /// Opens this very result in Mochis › Results (with its button, when it waits for a click).
    func read() {
        let file = finished?.file
        close()
        MochiResultsFocus.show(file)
    }

    /// The click on a repo Mochi's work: brain pushes its branch and opens the draft PR, or posts
    /// the review or the reply, with the user's own git and gh. Only here, only on this click.
    func applyProposal() {
        guard let f = finished, let t = f.runT, f.proposal != nil, !f.autoDone, !applying else { return }
        applying = true
        applyError = nil
        Task {
            struct Reply: Decodable { let state: String; let url: String?; let error: String? }
            let r = try? await BrainRunner.shared.run(["mochi", "apply", f.id, t, "--json"], as: Reply.self)
            applying = false
            guard let r, r.state == "applied" else {
                applyError = r?.error ?? String(localized: "hub.mochis.error")
                return
            }
            if let url = r.url.flatMap(URL.init(string:)) { NSWorkspace.shared.open(url) }
            NotificationCenter.default.post(name: .triggerEmote, object: BotEmote.proud)
            close()
        }
    }

    func later() { close() }

    /// The island folds first; the card and Mochi's borrowed skin go once it is out of sight.
    private func close() {
        NotificationCenter.default.post(name: .islandCollapse, object: nil)
        let shown = finished
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            if self?.finished == shown { self?.finished = nil }
        }
    }

    // MARK: Reading brain's files

    /// The Mochi's settings, from its file's frontmatter (`name: …`, `color: …`, `outfit: …`).
    private static func frontmatter(of id: String) -> [String: String] {
        let file = agentsFolder(in: brain).appendingPathComponent("\(id).md")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [:] }
        var out: [String: String] = [:]
        for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if line.hasPrefix("---") { if i > 0 { break } else { continue } }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            out[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        return out
    }

    /// What the card says of the result: its first lines worth reading (no titles, no rules),
    /// without Markdown marks, joined until there is a sentence's worth (a lone "Botan" says nothing).
    static func preview(of file: String) -> String {
        guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return "" }
        var parts: [String] = []
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.allSatisfy({ "-*_=".contains($0) }) { continue }
            let clean = line
                .replacingOccurrences(of: #"^([-*+>]|\d+[.)])\s*"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"[*`]"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            guard clean.contains(where: \.isLetter) else { continue }
            parts.append(clean)
            if parts.joined(separator: " ").count >= 70 || parts.count == 3 { break }
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Notch card

struct MochiResultCardView: View {
    @ObservedObject private var center = MochiCenter.shared

    var body: some View {
        ZStack {
            CardBackground(wash: .custom(Color(hex: center.finished?.color ?? "#6366F1").opacity(0.5)))
            VStack(alignment: .leading, spacing: 6) {
                if let f = center.finished {
                    HStack(spacing: 6) {
                        if f.cloud {
                            Image(systemName: "cloud.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(CloudBadge.tint)
                                .help(String(localized: "hub.cloud.badge-help"))
                        }
                        Text(Self.title(f))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Color(hex: "#F1F2F4"))
                            .lineLimit(1)
                    }
                    Text(verbatim: center.applyError.map { String(format: String(localized: "mochi.proposal.failed %@"), $0) } ?? f.preview)
                        .font(.system(size: 11))
                        .foregroundColor(center.applyError == nil ? Color(hex: "#8E939C") : Color(hex: "#FF6B6B"))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        if f.autoDone {
                            if let u = f.autoURL.flatMap(URL.init(string:)) {
                                PrimaryButton(verbatim: String(localized: "hub.mochis.auto-open")) { NSWorkspace.shared.open(u); center.later() }
                                SecondaryButton(verbatim: String(localized: "mochi.card.read")) { center.read() }
                            } else {
                                PrimaryButton(verbatim: String(localized: "mochi.card.read")) { center.read() }
                            }
                        } else if let p = f.proposal {
                            PrimaryButton(verbatim: center.applying ? String(localized: "hub.mochis.running")
                                                                    : HubMochisTeamPage.applyLabel(p.type)) { center.applyProposal() }
                            SecondaryButton(verbatim: String(localized: "mochi.card.read")) { center.read() }
                            SecondaryButton(verbatim: String(localized: "mochi.card.read")) { center.read() }
                        } else {
                            PrimaryButton(verbatim: String(localized: "mochi.card.read")) { center.read() }
                        }
                        SecondaryButton(verbatim: String(localized: "mochi.card.later")) { center.later() }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.leading, 116)
            .padding(.trailing, 16)
            .padding(.top, 12)      // the title sat a little high with two lines under it
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private static func title(_ f: MochiCenter.Finished) -> String {
        if f.autoDone {
            switch f.proposal?.type {
            case "pr":     return String(format: String(localized: "mochi.card.auto-pr %@"), f.name)
            case "review": return String(format: String(localized: "mochi.card.auto-review %@ %lld"), f.name, f.proposal?.pr ?? 0)
            default:       return String(format: String(localized: "mochi.card.auto-reply %@ %lld"), f.name, f.proposal?.issue ?? 0)
            }
        }
        switch f.proposal?.type {
        case "pr":     return String(format: String(localized: "mochi.card.proposal-pr %@"), f.name)
        case "review": return String(format: String(localized: "mochi.card.proposal-review %@ %lld"), f.name, f.proposal?.pr ?? 0)
        case "issue-comment":
            return String(format: String(localized: "mochi.card.proposal-reply %@ %lld"), f.name, f.proposal?.issue ?? 0)
        case "close":
            return String(format: String(localized: "mochi.card.proposal-close %@ %lld"), f.name, f.proposal?.prs?.count ?? 0)
        default:       return String(format: String(localized: "mochi.card.title %@"), f.name)
        }
    }
}
#endif
