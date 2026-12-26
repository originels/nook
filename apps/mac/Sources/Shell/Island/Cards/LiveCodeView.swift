import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Code en direct
// Left: the usage counter and how far the turn is. Right: what the agent is doing, as an
// editor shows it: the file it changes (the new lines write themselves), the command it runs
// and its result, what it reads or searches. When an agent asks for a permission, what it wants
// to do is there with the buttons to answer. Empty when no agent works.

struct LiveCodeView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var feed = LiveCodeFeed.shared
    @ObservedObject private var usage = AIUsageManager.shared

    /// The action clicked at the top of the block; nil while the page follows the work.
    @State private var picked: Int?

    @Environment(\.notchSize) private var notchSize
    private var narrow: Bool { notchSize != .large }

    /// The session that asks, else the one at work.
    private var session: LiveSession? {
        guard let asking = state.pendingApproval else { return feed.shown }
        return feed.sessions.first { $0.id.hasSuffix("|\(asking.sessionId)") }
    }

    var body: some View {
        let session = session
        Group {
            if narrow {
                VStack(spacing: 6) {
                    // A request takes the whole page: what it would do must be easy to read.
                    if state.pendingApproval == nil { line(session).frame(height: 24) }
                    block(session)
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 6)
            } else {
                HStack(spacing: 0) {
                    side(session)
                        .frame(width: 126)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .offset(x: centering)
                    block(session)
                        .padding([.top, .trailing, .bottom], 8)
                }
                .padding(.vertical, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: picked) { feed.heldItem = picked }
        .onChange(of: session?.id) { picked = nil }
        .onChange(of: session?.items.first?.id) {
            if let id = picked, session?.items.contains(where: { $0.id == id }) != true { picked = nil }
        }
        .onDisappear { feed.heldItem = nil }
    }

    private func pickedItem(_ session: LiveSession?) -> LiveItem? {
        picked.flatMap { id in session?.items.first { $0.id == id } }
    }

    @ViewBuilder private func block(_ session: LiveSession?) -> some View {
        if let approval = state.pendingApproval {
            ApprovalBlock(approval: approval).id(approval.id)
        } else {
            LiveEditor(items: session?.items ?? [], isWorking: session?.isWorking == true, pill: session?.pill ?? "", picked: $picked)
                .id(session?.id)
        }
    }

    /// The column, on one line above the block: the narrow notch has no room beside it.
    private func line(_ session: LiveSession?) -> some View {
        let quota = quota(of: session)
        return HStack(spacing: 7) {
            if let quota {
                AIProviderLogoView(provider: quota.id, size: 14).frame(width: 18)
                if quota.isQuotaKnown {
                    Text(quota.percentageLabel).font(.system(size: 12, weight: .bold).monospacedDigit())
                    QuotaReset(snapshot: quota, inline: true)
                }
            } else if let app = session?.app {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app)).resizable().scaledToFit().frame(width: 18, height: 18)
                Text(appName(app)).font(.system(size: 12, weight: .bold)).lineLimit(1)
            } else if session != nil {
                Image(systemName: "terminal.fill").font(.system(size: 13)).frame(width: 18)
            }
            Spacer(minLength: 4)
            if let item = pickedItem(session) { LiveActionRow(item: item) }
            else if let session, !session.plan.isEmpty { PlanLine(plan: session.plan) }
            else if let session, !session.isPlainCommand, let step = session.step { LiveStepRow(step: step, session: session) }
            others
        }
        .foregroundColor(Color(hex: "#F5F6F8"))
        .padding(.horizontal, 2)
    }

    private func appName(_ path: String) -> String {
        FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
    }

    /// The column is centred between the visible edge of the island and the editor. The page starts
    /// 18 points in, and the notch's black starts after its flared corner.
    private var centering: CGFloat {
        let edge = state.islandPlacement == .edge ? (IslandPlacement.spot.isSide ? 0 : IslandPlacement.edgeFlare)
            : state.hasNotch && !state.islandPlacement.isCorner ? IslandConst.openedTopCorner : 0
        return (edge - 18) / 2
    }

    // MARK: Left

    private func side(_ session: LiveSession?) -> some View {
        let quota = quota(of: session)
        // The steps of this turn only, in the order of the page: none when nothing runs.
        let steps = LiveStep.allCases.filter { session?.step == $0 || session?.passed.contains($0) == true }
        let item = pickedItem(session)
        return VStack(spacing: 0) {
            counter(session, quota)
                .frame(width: 76, height: 66)
                .padding(.top, 9)
                .overlay(alignment: .topTrailing) { others.offset(x: 18, y: 9) }

            // A command no agent started has no steps: where it comes from says it all.
            if let session, session.isPlainCommand {
                Text(session.app.map(appName) ?? "Terminal")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(Color(hex: "#F5F6F8"))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(width: 84)
                    .padding(.top, 6)
            } else {
                if let quota { QuotaReset(snapshot: quota) }
                if let item {
                    // What the clicked action does, instead of where the turn is.
                    VStack(spacing: 4) {
                        LiveActionRow(item: item)
                        if !item.statusText.isEmpty {
                            Text(item.statusText)
                                .font(.system(size: 10.5))
                                .foregroundColor(Color(hex: item.failed ? "#F4505E" : "#8E939C"))
                                .lineLimit(1)
                        }
                    }
                    .frame(width: 104)
                    .padding(.top, 8)
                } else if let session, !session.plan.isEmpty {
                    // The AI's own list of steps, rather than the four of every turn.
                    PlanList(plan: session.plan)
                        .frame(width: 112, alignment: .leading)
                        .padding(.top, 8)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(steps, id: \.self) { LiveStepRow(step: $0, session: session) }
                    }
                    .frame(width: 54, alignment: .leading)
                    .padding(.top, 8)
                }
            }
        }
    }

    /// The usage to show: the agent's at work, else the one the closed notch follows, if it is known.
    private func quota(of session: LiveSession?) -> AIProviderSnapshot? {
        guard let session else {
            if let asking = state.pendingApproval {
                return LiveCodeFeed.provider(for: asking.pillId).map { usage.snapshots[$0] ?? .placeholder($0) }
            }
            return [usage.compactActiveSnapshot, usage.snapshots[.claude]].compactMap { $0 }.first(where: \.isQuotaKnown)
        }
        guard !session.isPlainCommand else { return nil }
        return session.provider.map { usage.snapshots[$0] ?? .placeholder($0) }
    }

    /// Only when several sessions work at once: a click shows the next one.
    @ViewBuilder private var others: some View {
        if feed.othersWorking > 0 {
            Button { feed.showNext() } label: {
                Text("+\(feed.othersWorking)")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Color(hex: "#8E939C"))
                    .padding(.horizontal, 6)
                    .frame(height: 16)
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(tr("Afficher la session suivante"))
        }
    }

    @ViewBuilder private func counter(_ session: LiveSession?, _ quota: AIProviderSnapshot?) -> some View {
        if let quota {
            CompactNotchSpeedometerView(snapshot: quota, showValue: true, scale: 2.5, showsActivity: false)
        } else if let app = session?.app {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app)).resizable().scaledToFit().frame(width: 52, height: 52)
        } else if let session {
            // A terminal, or an agent whose usage Nook cannot read: no number rather than a wrong one.
            Image(systemName: "terminal.fill").font(.system(size: 36)).foregroundColor(.white)
                .help(session.isPlainCommand ? "" : tr("Nook ne peut pas lire l’usage de cette IA."))
        }
    }
}

/// Under the percentage: the limit it measures and when it starts again from zero.
private struct QuotaReset: View {
    let snapshot: AIProviderSnapshot
    /// On the line of the narrow notch: only when it starts again.
    var inline = false

    var body: some View {
        if snapshot.isQuotaKnown {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(spacing: 1) {
                    if !inline {
                        Text(snapshot.cycleFraction != nil ? tr("Limite du mois") : tr("Limite %1$@", snapshot.dominantWindowLabel))
                            .foregroundColor(Color(hex: "#8E939C"))
                    }
                    if let text = Self.text(snapshot.resetDate, now: context.date) {
                        Text(text).foregroundColor(Color(hex: inline ? "#8E939C" : "#E5E7EB"))
                    }
                }
                .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: inline ? nil : 100)
            }
            .padding(.top, inline ? 0 : 4)
        }
    }

    /// Nothing once the date is past: the next reading of the usage brings the new one.
    private static func text(_ date: Date?, now: Date) -> String? {
        guard let date, date > now, let left = AICostPricing.formatCountdown(until: date, now: now) else { return nil }
        return date.timeIntervalSince(now) < 86_400 ? tr("Reset dans %1$@", left) : "Reset \(left)"
    }
}

/// What one action does, in a word.
private struct LiveActionRow: View {
    let item: LiveItem

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: item.failed ? "exclamationmark.triangle" : symbol)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 14)
            Text(title).font(.system(size: 11.5, weight: .bold)).lineLimit(1)
        }
        .foregroundColor(Color(hex: "#F5F6F8"))
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        switch item.kind {
        case .edit:      "Edit"
        case .read:      "Read"
        case .command:   "Bash"
        case .search:    "Search"
        case .web:       "Web"
        case .connector: "Outil"
        case .agent:     "Agent"
        case .prompt:    tr("Demande")
        case .answer:    "Done"
        case .waiting:   tr("En attente")
        case .error:     tr("Erreur")
        }
    }
    private var symbol: String { item.kind == .edit ? "pencil" : item.kind == .answer ? "checkmark.circle.fill" : item.symbol }
}

// MARK: - The AI's steps

/// The list of steps the AI keeps: how far it is, then a few of them around the one it is on.
private struct PlanList: View {
    let plan: [PlanStep]
    private let shown = 4

    var body: some View {
        let done = plan.filter { $0.status == .done }.count
        let at = plan.firstIndex { $0.status == .running } ?? plan.firstIndex { $0.status == .pending } ?? plan.count - 1
        let start = max(0, min(at - 1, plan.count - shown))
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(tr("Étapes")).font(.system(size: 10.5, weight: .semibold)).foregroundColor(Color(hex: "#8E939C"))
                Spacer(minLength: 2)
                Text("\(done)/\(plan.count)").font(.system(size: 10.5, weight: .bold).monospacedDigit()).foregroundColor(Color(hex: "#F5F6F8"))
            }
            PlanBar(done: done, total: plan.count)
            ForEach(plan[start..<min(plan.count, start + shown)]) { PlanRow(step: $0) }
        }
        .animation(.easeOut(duration: 0.25), value: plan)
        .help(plan.enumerated().map { "\($0.offset + 1). \($0.element.title)" }.joined(separator: "\n"))
    }
}

/// On one line, for the narrow notch: how far it is and the step it is on.
private struct PlanLine: View {
    let plan: [PlanStep]

    var body: some View {
        let done = plan.filter { $0.status == .done }.count
        let current = plan.first { $0.status == .running } ?? plan.first { $0.status == .pending }
        HStack(spacing: 6) {
            Text("\(done)/\(plan.count)").font(.system(size: 11, weight: .bold).monospacedDigit())
            if let current {
                Text(current.title).font(.system(size: 11.5, weight: .medium)).lineLimit(1).truncationMode(.tail)
            } else {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundColor(Color(hex: "#22C58B"))
            }
        }
        .foregroundColor(Color(hex: "#F5F6F8"))
        .help(plan.enumerated().map { "\($0.offset + 1). \($0.element.title)" }.joined(separator: "\n"))
    }
}

private struct PlanBar: View {
    let done: Int
    let total: Int

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1))
                Capsule().fill(Color(hex: "#22C58B"))
                    .frame(width: total == 0 ? 0 : geo.size.width * CGFloat(done) / CGFloat(total))
            }
        }
        .frame(height: 3)
    }
}

private struct PlanRow: View {
    let step: PlanStep

    var body: some View {
        let running = step.status == .running, done = step.status == .done
        HStack(spacing: 6) {
            Group {
                if running { ProgressView().controlSize(.mini).scaleEffect(0.7) }
                else { Image(systemName: done ? "checkmark.circle.fill" : "circle") }
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(Color(hex: done ? "#22C58B" : "#4B4F57"))
            .frame(width: 12, height: 12)
            Text(step.title)
                .font(.system(size: 10.5, weight: running ? .bold : .medium))
                .foregroundColor(Color(hex: running ? "#F5F6F8" : done ? "#8E939C" : "#5C616A"))
                .strikethrough(done, color: Color(hex: "#5C616A"))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct LiveStepRow: View {
    let step: LiveStep
    let session: LiveSession?

    var body: some View {
        let isCurrent = session?.step == step
        let isPassed = session?.passed.contains(step) == true && !isCurrent || (isCurrent && step == .done)
        HStack(spacing: 8) {
            Image(systemName: isPassed ? "checkmark.circle.fill" : icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color(hex: isPassed ? "#22C58B" : isCurrent ? "#F5F6F8" : "#4B4F57"))
                .frame(width: 14)
            Text(step.title)
                .font(.system(size: 11.5, weight: isCurrent ? .bold : .medium))
                .foregroundColor(Color(hex: isCurrent ? "#F5F6F8" : isPassed ? "#8E939C" : "#4B4F57"))
        }
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch step {
        case .read: return "doc.text"
        case .edit: return "pencil"
        case .bash: return "terminal"
        case .done: return "checkmark.circle.fill"
        }
    }
}

// MARK: - A permission to give

/// What the agent wants to do, in the editor's place, and the buttons to answer.
private struct ApprovalBlock: View {
    let approval: ApprovalInfo
    @Environment(\.notchSize) private var notchSize
    private var narrow: Bool { notchSize != .large }

    @State private var lines: [CodeLine] = []

    private var isPlan: Bool { approval.tool == "ExitPlanMode" }
    private var agent: String { PillCatalog.basePillId(approval.pillId) }

    /// The lines it would change, file after file: from the request, never from an earlier edit.
    /// Their place in the file is not known yet, so they have no number.
    private var changes: [CodeLine] {
        var out: [CodeLine] = []
        func add(_ lines: [CodeLine]) {
            for var line in lines {
                line.id = out.count
                line.number = nil
                out.append(line)
            }
        }
        for diff in approval.changes {
            if approval.changes.count > 1 { add(LiveActivity.lines(diff.path, kind: .comment)) }
            if LiveActivity.isPrivate(diff.path) {
                add(LiveActivity.lines(tr("Contenu masqué : ce fichier peut contenir des secrets."), kind: .comment))
                continue
            }
            let lines = CodeLines.lines(of: diff)
            add(lines)
            if diff.tooLarge || lines.count >= CodeLines.maxLines {
                add(LiveActivity.lines(tr("Trop long pour tout afficher : la suite est dans %1$@.", diff.name), kind: .error))
            }
        }
        return out
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                if narrow, let provider = LiveCodeFeed.provider(for: approval.pillId) {
                    AIProviderLogoView(provider: provider, size: 12)
                } else {
                    Image(systemName: "hand.raised.fill").font(.system(size: 10)).foregroundColor(.white)
                }
                Text(isPlan ? tr("Plan prêt") : tr("Demande d’autorisation")).font(.system(size: 11, weight: .semibold)).lineLimit(1).fixedSize()
                Spacer(minLength: 6)
                Text([approval.tool, approval.queueCount > 1 ? "1/\(approval.queueCount)" : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(Color(hex: "#8E939C"))
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Color(hex: "#141416"))

            // All of it can be read before it is allowed.
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: approval.command.isEmpty ? approval.tool : approval.command)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Color(hex: "#D6DAE3"))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { line in
                            LiveCodeRow(row: .init(line: line, tokens: line.tokens, hasCursor: false), numbered: false)
                        }
                    }
                    .padding(.bottom, lines.isEmpty ? 0 : 8)
                }
            }
            .frame(maxHeight: .infinity)
            .onAppear { lines = changes }

            HStack(spacing: 8) { refuse; other; accept }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .foregroundColor(Color(hex: "#F5F6F8"))
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
    }

    // A plan has the choices of the terminal's plan dialog, not those of a tool permission.

    private var refuse: some View {
        isPlan ? button(tr("Modifier"), "plan_change") : button(tr("Refuser"), "deny")
    }

    private var accept: some View {
        isPlan ? button(narrow ? "Auto" : tr("Accepter en auto"), "plan_auto", primary: true) : button(tr("Accepter"), "allow", primary: true)
    }

    @ViewBuilder private var other: some View {
        if isPlan {
            button(narrow ? tr("Manuel") : tr("Valider chaque étape"), "plan_default")
        } else if agent == "agent_antigravity" {
            // Its "always" lives in its own prompt.
            button(narrow ? "Terminal" : tr("Répondre dans le terminal"), "ask")
        } else if !["agent_codex", "agent_copilot", "agent_muse"].contains(agent) {
            button(tr("Toujours"), "always")
        }
    }

    /// Answers the request on screen, never the next one that would have taken its place.
    private func button(_ title: String, _ decision: String, primary: Bool = false) -> some View {
        Button { HookServer.shared.sendApprovalDecision(decision, for: approval.id) } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .foregroundColor(primary ? .black : .white)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(primary ? Color(hex: "#F5F6F8") : Color.white.opacity(0.1)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - The editor

private struct LiveEditor: View {
    let items: [LiveItem]
    let isWorking: Bool
    /// The agent at work: the Claude app's requests are answered in its own window.
    var pill: String = ""
    /// The action clicked at the top; nil to follow the work.
    @Binding var picked: Int?

    @State private var shownId: Int? = nil
    @State private var waiting: [Int] = []
    /// What is shown must stay a moment before the next one takes its place.
    @State private var isBusy = false
    /// When the shown change started writing itself; nil once written.
    @State private var startedAt: Date? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.islandViewActive) private var viewActive

    var body: some View {
        VStack(spacing: 0) {
            if let shown = items.first(where: { $0.id == picked }) ?? items.first(where: { $0.id == shownId }) ?? items.last {
                LiveEditorTabs(items: items, shown: shown) { id in
                    // The last one again: back to following the work.
                    picked = id == items.last?.id ? nil : id
                    if picked == nil { waiting = []; shownId = id; next() }
                }
                content(shown).id(shown.id)
            } else {
                Text(isWorking ? "" : tr("Rien en cours"))
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(hex: "#6B7079"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.white.opacity(hasItem ? 0.08 : 0), lineWidth: 0.75))
        .onAppear {
            // Opened after the fact: the last thing done, already written.
            guard shownId == nil, let last = items.last else { return }
            shownId = last.id
            if Date().timeIntervalSince(last.date) < 2 { show(last) }
        }
        .onChange(of: items.last?.id) { _, _ in
            let seen = max(shownId ?? 0, waiting.last ?? 0)
            waiting = (waiting + items.filter { $0.id > seen }.map(\.id)).filter { id in items.contains { $0.id == id } }
            // Too much at once: the changed files are kept first.
            while waiting.count > 3 {
                waiting.remove(at: waiting.dropLast().firstIndex { id in items.first { $0.id == id }?.kind != .edit } ?? 0)
            }
            if !isBusy || !items.contains(where: { $0.id == shownId }) { next() }
        }
    }

    /// No frame around nothing.
    private var hasItem: Bool { items.contains { $0.id == shownId } }

    private func next() {
        isBusy = false
        startedAt = nil
        while !waiting.isEmpty {
            let id = waiting.removeFirst()
            if let item = items.first(where: { $0.id == id }) { return show(item) }
        }
    }

    private func show(_ item: LiveItem) {
        shownId = item.id
        isBusy = true
        let time = item.kind == .edit && !reduceMotion ? LiveWriting.duration(item.lines) : 0
        startedAt = time > 0 ? Date() : nil
        let writing = time > 0 ? LiveWriting.delay + time : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + writing) {
            if shownId == item.id { startedAt = nil }
        }
        // Long enough to read it before the next one takes the place.
        DispatchQueue.main.asyncAfter(deadline: .now() + writing + 0.8) {
            if shownId == item.id { next() }
        }
    }

    @ViewBuilder private func content(_ item: LiveItem) -> some View {
        if item.kind == .edit || item.kind == .read {
            code(item)
        } else if item.kind == .waiting && PillCatalog.basePillId(pill) == "agent_claude-desktop" {
            // Only the Claude app's own window grants it: one click brings that window forward.
            VStack(alignment: .leading, spacing: 0) {
                text(item)
                PrimaryButton("Open Claude") {
                    openClaudeDesktopApp()
                    NotificationCenter.default.post(name: .islandCollapse, object: nil)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }
        } else {
            text(item)
        }
    }

    private func code(_ item: LiveItem) -> some View {
        let start = item.id == shownId ? startedAt : nil
        return TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: start == nil || !viewActive)) { timeline in
            let written = start.map { LiveWriting.written(item.lines, elapsed: timeline.date.timeIntervalSince($0)) }
            let rows = LiveWriting.rows(item.lines, written: written)
            ScrollViewReader { scroll in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { LiveCodeRow(row: $0).id($0.id) }
                    }
                    .padding(.vertical, 8)
                }
                .onAppear { follow(rows, scroll) }
                .onChange(of: rows.first(where: \.hasCursor)?.id) { _, _ in follow(rows, scroll) }
            }
        }
    }

    /// Keeps the line being written, else the first change, in sight.
    private func follow(_ rows: [LiveWriting.Row], _ scroll: ScrollViewProxy) {
        guard let row = rows.first(where: \.hasCursor) ?? rows.first(where: { $0.line.kind != .context }) else { return }
        scroll.scrollTo(row.id, anchor: .center)
    }

    /// Anything but code: no line numbers, long lines wrap.
    private func text(_ item: LiveItem) -> some View {
        let isProse = [.prompt, .answer, .waiting, .agent].contains(item.kind)
        return ScrollViewReader { scroll in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: isProse ? 4 : 2) {
                    ForEach(item.lines) { line in
                        LiveCodeRow.text(line.kind == .gap ? [CodeToken(text: "⋯", kind: .comment)] : line.tokens)
                            .font(isProse ? .system(size: 12) : .system(size: 10.5, design: .monospaced))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            .onAppear { toEnd(item, scroll) }
            .onChange(of: item.lines.count) { _, _ in toEnd(item, scroll) }
        }
    }

    /// A command's result is read from its end.
    private func toEnd(_ item: LiveItem, _ scroll: ScrollViewProxy) {
        guard item.kind == .command, item.operation == nil, let last = item.lines.last else { return }
        scroll.scrollTo(last.id, anchor: .bottom)
    }
}

/// How far the new lines have written themselves.
enum LiveWriting {
    struct Row: Identifiable, Equatable {
        let line: CodeLine
        let tokens: [CodeToken]
        let hasCursor: Bool
        var id: Int { line.id }
    }

    /// The old line is read first, then the new one starts.
    static let delay: TimeInterval = 0.35
    private static let speed = 45.0        // characters a second
    private static let longest = 2.6       // seconds, however long the change

    private static func total(_ lines: [CodeLine]) -> Int {
        lines.reduce(0) { $0 + ($1.kind == .added ? $1.length + 1 : 0) }
    }

    static func duration(_ lines: [CodeLine]) -> TimeInterval {
        min(longest, Double(total(lines)) / speed)
    }

    static func written(_ lines: [CodeLine], elapsed: TimeInterval) -> Int {
        let time = duration(lines)
        guard time > 0 else { return total(lines) }
        return Int(Double(total(lines)) * min(1, max(0, (elapsed - delay) / time)))
    }

    /// The lines to show; `written` characters of the new ones, nil for all of them.
    static func rows(_ lines: [CodeLine], written: Int?) -> [Row] {
        guard var left = written else { return lines.map { Row(line: $0, tokens: $0.tokens, hasCursor: false) } }
        var out: [Row] = [], reached = false
        for line in lines {
            guard line.kind == .added else {
                out.append(Row(line: line, tokens: line.tokens, hasCursor: false))
                continue
            }
            if reached { continue }
            if left > line.length {
                out.append(Row(line: line, tokens: line.tokens, hasCursor: false))
                left -= line.length + 1
            } else {
                out.append(Row(line: line, tokens: line.prefix(left), hasCursor: true))
                reached = true
            }
        }
        return out
    }
}

private struct LiveCodeRow: View {
    let row: LiveWriting.Row
    var numbered = true

    var body: some View {
        let kind = row.line.kind
        let accent = Color(hex: kind == .removed ? "#F4505E" : "#2DD4A0")
        let changed = kind == .added || kind == .removed
        HStack(spacing: 0) {
            Rectangle()
                .fill(changed ? accent : .clear)
                .frame(width: 2.5)
            Text(kind == .gap ? "⋯" : row.line.number.map(String.init) ?? "")
                .foregroundColor(changed ? accent : Color(hex: "#4B4F57"))
                .frame(width: numbered || kind == .gap ? 32 : 0, alignment: .trailing)
            Text(kind == .added ? "+" : kind == .removed ? "-" : " ")
                .foregroundColor(accent)
                .frame(width: 24)
            code
                .strikethrough(kind == .removed, color: accent.opacity(0.8))
                .opacity(kind == .removed ? 0.6 : 1)
                .lineLimit(1)
                .truncationMode(.tail)
            if row.hasCursor {
                Rectangle().fill(Color.white).frame(width: 1.5, height: 12).padding(.leading, 1)
            }
            Spacer(minLength: 4)
        }
        .font(.system(size: 10.5, design: .monospaced))
        .frame(height: 16.5)
        .background(changed ? accent.opacity(0.15) : .clear)
    }

    private var code: Text { Self.text(row.tokens) }

    static func text(_ tokens: [CodeToken]) -> Text {
        tokens.reduce(Text("")) { $0 + Text($1.text).foregroundColor(Self.color($1.kind)) }
    }

    private static func color(_ kind: CodeToken.Kind) -> Color {
        switch kind {
        case .text:     return Color(hex: "#D6DAE3")
        case .keyword:  return Color(hex: "#C792EA")
        case .string:   return Color(hex: "#C3E88D")
        case .number:   return Color(hex: "#F78C6C")
        case .type:     return Color(hex: "#FFCB6B")
        case .function: return Color(hex: "#82AAFF")
        case .op:       return Color(hex: "#89DDFF")
        case .comment:  return Color(hex: "#7C828D")
        case .error:    return Color(hex: "#F4505E")
        }
    }
}

// MARK: - The actions

/// What the agent did, one tab each, the latest on the right: two fingers move along them, a click
/// shows one.
private struct LiveEditorTabs: View {
    let items: [LiveItem]
    let shown: LiveItem
    let pick: (Int) -> Void
    @Environment(\.notchSize) private var notchSize

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(items) { item in
                            Button { pick(item.id) } label: { tab(item) }
                                .buttonStyle(.plain)
                                .help(item.title)
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal, 7)
                    .frame(height: 28, alignment: .bottom)
                }
                .onAppear { scroll.scrollTo(shown.id, anchor: .trailing) }
                .onChange(of: shown.id) { _, id in withAnimation(.smooth(duration: 0.25)) { scroll.scrollTo(id) } }
            }
            trailing
        }
        .frame(height: 28, alignment: .bottom)
        .background(Color(hex: "#141416"))
    }

    private func tab(_ item: LiveItem) -> some View {
        let isShown = item.id == shown.id
        return HStack(spacing: 6) {
            if let service = item.service {
                ServiceLogo(service: service)
            } else if item.path.isEmpty {
                Image(systemName: item.symbol)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(Color(hex: item.failed ? "#F4505E" : "#B4B9C2"))
                    .frame(width: 15)
            } else {
                LanguageLogo(fileName: item.title)
            }
            Text(item.tabTitle)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(Color(hex: isShown ? "#E5E7EB" : "#7C828D"))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: isShown ? 170 : 110)
                .fixedSize()
            if item.kind == .edit {
                Circle().fill(Color(hex: "#E5A54B")).frame(width: 5.5, height: 5.5)
            }
        }
        .opacity(isShown ? 1 : 0.75)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(isShown ? Color.black : .clear)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 7, topTrailingRadius: 7))
        .contentShape(Rectangle())
    }

    /// About the one shown: its place in the project or how it went, and what opens it.
    private var trailing: some View {
        HStack(spacing: 8) {
            if let link = shown.link {
                Button { NSWorkspace.shared.open(link) } label: { Label(tr("Ouvrir"), systemImage: "arrow.up.right").contentShape(Rectangle()) }
                    .foregroundColor(Color(hex: "#E5E7EB"))
                    .help(link.absoluteString)
            } else if !shown.path.isEmpty {
                Button { openInEditor(shown) } label: {
                    Image(systemName: "arrow.up.right").frame(width: 16, height: 20).contentShape(Rectangle())
                }
                .foregroundColor(Color(hex: "#7C828D"))
                .help(tr("Ouvrir %1$@ dans l’éditeur", shown.detail))
            } else if notchSize == .large, !shown.statusText.isEmpty {
                Text(shown.statusText).foregroundColor(Color(hex: shown.failed ? "#F4505E" : "#7C828D"))
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 10.5))
        .fixedSize()
        .padding(.horizontal, shown.path.isEmpty && shown.link == nil && (notchSize != .large || shown.statusText.isEmpty) ? 0 : 10)
        .frame(height: 24)
    }

    /// Always a text editor: a script must open, never run.
    private func openInEditor(_ item: LiveItem) {
        guard item.path.hasPrefix("/") else { return }
        let workspace = NSWorkspace.shared
        let code = ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92"]
            .compactMap { workspace.urlForApplication(withBundleIdentifier: $0) }.first
        guard let app = code ?? workspace.urlForApplication(toOpen: .plainText) else { return }
        workspace.open([URL(fileURLWithPath: item.path)], withApplicationAt: app,
                       configuration: NSWorkspace.OpenConfiguration())
    }
}

/// The logo of an online service, in white.
struct ServiceLogo: View {
    let service: LiveService
    var size: CGFloat = 13

    var body: some View {
        Group {
            if let image = WhiteLogos.image(file) {
                Image(nsImage: image).renderingMode(.template).resizable().scaledToFit()
            } else {
                Image(systemName: "cloud.fill").font(.system(size: size * 0.82, weight: .medium))
            }
        }
        .foregroundColor(.white)
        .frame(width: size + 2, height: size)
        .accessibilityLabel(service.name)
    }

    private var file: String {
        switch service {
        case .fly: return "flydotio"
        case .aws: return "amazonwebservices"
        case .gcloud: return "googlecloud"
        default: return service.rawValue
        }
    }
}

/// The one-colour logos of Resources/LangLogos, drawn in white.
@MainActor
enum WhiteLogos {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(_ name: String) -> NSImage? {
        if let known = cache.object(forKey: name as NSString) { return known }
        guard let url = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "LangLogos"),
              let image = NSImage(contentsOf: url) else { return nil }
        cache.setObject(image, forKey: name as NSString)
        return image
    }
}

/// The logo of a file's language (Resources/LangLogos), else its extension on a plain badge.
private struct LanguageLogo: View {
    let fileName: String

    var body: some View {
        if let logo = Self.logo(for: fileName) {
            Image(nsImage: logo)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .foregroundColor(.white)
                .frame(width: 13, height: 13)
        } else {
            let ext = (fileName as NSString).pathExtension
            Text(ext.isEmpty ? "•" : String(ext.prefix(3)).uppercased())
                .font(.system(size: 7.5, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 3)
                .frame(minWidth: 15, minHeight: 12)
                .background(RoundedRectangle(cornerRadius: 2.5).fill(Color(hex: "#4B5563")))
        }
    }

    private static let names: [String: String] = {
        let groups: [String: [String]] = [
            "swift": ["swift"], "typescript": ["ts", "mts", "cts"], "javascript": ["js", "mjs", "cjs"],
            "react": ["jsx", "tsx"], "vuedotjs": ["vue"], "svelte": ["svelte"],
            "python": ["py", "pyi", "ipynb"], "html5": ["html", "htm"], "css": ["css"],
            "sass": ["scss", "sass"], "json": ["json", "jsonc", "jsonl"], "yaml": ["yml", "yaml"],
            "toml": ["toml"], "xml": ["xml", "plist", "xib", "storyboard"], "markdown": ["md", "mdx"],
            "gnubash": ["sh", "bash", "zsh"], "powershell": ["ps1"], "go": ["go"], "rust": ["rs"],
            "openjdk": ["java"], "kotlin": ["kt", "kts"], "scala": ["scala"], "c": ["c", "h"],
            "cplusplus": ["cpp", "cc", "cxx", "hpp"], "csharp": ["cs"], "php": ["php"],
            "ruby": ["rb"], "dart": ["dart"], "lua": ["lua"], "r": ["r"],
            "sqlite": ["sqlite", "db"],
        ]
        var flat: [String: String] = [:]
        for (logo, extensions) in groups { for ext in extensions { flat[ext] = logo } }
        return flat
    }()

    private static func logo(for fileName: String) -> NSImage? {
        let lower = fileName.lowercased()
        let name = lower.hasPrefix("dockerfile") || lower.hasPrefix("docker-compose") ? "docker"
            : names[(lower as NSString).pathExtension]
        return name.flatMap(WhiteLogos.image)
    }
}

extension LiveItem {
    /// A command says what it is: several tabs named "Terminal" would all look the same.
    var tabTitle: String {
        guard kind == .command, service == nil, let first = lines.first else { return title }
        let text = first.tokens.map(\.text).joined().trimmingCharacters(in: CharacterSet(charactersIn: "$ "))
        return text.isEmpty ? title : String(text.prefix(40))
    }

    var statusText: String {
        switch kind {
        case .prompt, .answer, .waiting, .error, .edit, .read: ""
        default: isRunning ? tr("En cours") : !status.isEmpty ? status : failed ? tr("Erreur") : tr("Terminé")
        }
    }

    var symbol: String {
        switch kind {
        case .command:     "terminal"
        case .search:      "magnifyingglass"
        case .web:         "globe"
        case .connector:   "puzzlepiece.extension"
        case .agent:       "person.2"
        case .prompt:      "person.crop.circle"
        case .answer:      "text.bubble"
        case .waiting:     "hand.raised"
        case .error:       "exclamationmark.triangle"
        case .edit, .read: "doc.text"
        }
    }
}
