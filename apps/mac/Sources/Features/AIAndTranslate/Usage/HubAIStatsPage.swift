#if !APPSTORE
import SwiftUI
import Charts

/// The Hub's "Stats IA" page: tokens, cost, sessions and limits of Claude Code and Codex, read on this Mac.
struct HubAIStatsPage: View {
    @ObservedObject private var stats = AIStatsEngine.shared
    @ObservedObject private var usage = AIUsageManager.shared
    @State private var hoveredDay: Date?
    @State private var showAllSessions = false

    /// Validated on pure black (dataviz check): two hues, one per tool, never swapped.
    static let claudeColor = Color(hex: "#E76624")
    static let codexColor = Color(hex: "#338CED")

    private var summary: AIStatsEngine.Summary { stats.summary }

    var body: some View {
        HubPageScaffold(title: tr("Stats IA"),
                        subtitle: tr("Jetons, coût, sessions et limites de Claude Code et Codex. Lu sur ce Mac, rien n’est envoyé.")) {
            HStack(spacing: 8) {
                Picker("", selection: $stats.periodDays) {
                    Text(tr("7 jours")).tag(7)
                    Text(tr("30 jours")).tag(30)
                    Text(tr("90 jours")).tag(90)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 230)
                Button {
                    stats.refresh()
                    Task { await usage.refreshNow() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(HubButtonStyle())
                .help(tr("Relire"))
            }
        } content: {
            if stats.isLoading {
                HubCard(padding: 20) {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(tr("Lecture des fichiers de Claude Code et Codex…"))
                            .font(.system(size: 12.5)).foregroundColor(HubTheme.secondary)
                    }
                }
            } else {
                tiles
                dailyCard
                heatCard
                HStack(alignment: .top, spacing: 12) {
                    modelsCard
                    projectsCard
                }
                forecastCard
                sessionsCard
                accountsCard
            }
        }
        .onAppear { stats.refresh() }
    }

    // MARK: Tiles

    private var tiles: some View {
        HStack(spacing: 12) {
            HubStatCard(label: tr("Jetons"), value: Self.tokens(summary.tokens),
                        note: tr("%1$@ jours", String(stats.periodDays)))
            HubStatCard(label: tr("Coût API estimé"), value: Self.money(summary.cost),
                        note: summary.uncostedTokens > 0 ? tr("Sans les modèles au prix inconnu") : tr("Claude, au prix de l’API"))
            HubStatCard(label: tr("Lu depuis le cache"), value: summary.cacheShare.map { Self.percent($0) } ?? "—",
                        note: tr("des jetons d’entrée"))
            HubStatCard(label: tr("Sessions"), value: String(summary.sessions.count),
                        note: summary.projects.isEmpty ? nil : tr("%1$@ projets", String(summary.projects.count)))
        }
    }

    // MARK: Per day

    private var dailyCard: some View {
        HubCard(padding: 16) {
            HStack {
                HubLabel(tr("Par jour"))
                Spacer()
                legend
            }
            Chart {
                ForEach(summary.days) { day in
                    ForEach(AIStatsEngine.Provider.allCases) { provider in
                        BarMark(x: .value(tr("Jour"), day.date, unit: .day),
                                y: .value(tr("Jetons"), day.tokens[provider] ?? 0),
                                width: .ratio(0.72))
                            .foregroundStyle(by: .value(tr("Outil"), provider.name))
                            .cornerRadius(3)
                            .opacity(hoveredDay == nil || hoveredDay == day.date ? 1 : 0.45)
                    }
                }
                if let hoveredDay, let day = summary.days.first(where: { $0.date == hoveredDay }) {
                    RuleMark(x: .value(tr("Jour"), hoveredDay, unit: .day))
                        .foregroundStyle(Color.white.opacity(0.18))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .annotation(position: .top, spacing: 4,
                                    overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            dayTooltip(day)
                        }
                }
            }
            .chartForegroundStyleScale([AIStatsEngine.Provider.claude.name: Self.claudeColor,
                                        AIStatsEngine.Provider.codex.name: Self.codexColor])
            .chartLegend(.hidden)
            .chartXSelection(value: $hoveredDay)
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
                    AxisValueLabel {
                        if let v = value.as(Int.self) { Text(Self.tokens(v)).foregroundStyle(HubTheme.muted) }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 7)) { _ in
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                        .foregroundStyle(HubTheme.muted)
                }
            }
            .frame(height: 190)
            .padding(.top, 6)
        }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            ForEach(AIStatsEngine.Provider.allCases) { provider in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(provider == .claude ? Self.claudeColor : Self.codexColor)
                        .frame(width: 9, height: 9)
                    Text(provider.name).font(.system(size: 11)).foregroundColor(HubTheme.secondary)
                }
            }
        }
    }

    private func dayTooltip(_ day: AIStatsEngine.Day) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(day.date, format: .dateTime.weekday(.wide).day().month(.wide))
                .font(.system(size: 11, weight: .semibold)).foregroundColor(HubTheme.text)
            ForEach(AIStatsEngine.Provider.allCases) { provider in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(provider == .claude ? Self.claudeColor : Self.codexColor)
                        .frame(width: 7, height: 7)
                    Text("\(provider.name)  \(Self.tokens(day.tokens[provider] ?? 0))")
                        .font(.system(size: 11)).foregroundColor(HubTheme.body).monospacedDigit()
                }
            }
            if day.cost > 0 {
                Text(tr("Coût API : %1$@", Self.money(day.cost)))
                    .font(.system(size: 11)).foregroundColor(HubTheme.secondary).monospacedDigit()
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(hex: "#111214")))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75))
    }

    // MARK: Activity grid

    private var heatCard: some View {
        HubCard(padding: 16) {
            HStack {
                HubLabel(tr("Activité sur 26 semaines"))
                Spacer()
                HStack(spacing: 4) {
                    Text(tr("Moins")).font(.system(size: 10.5)).foregroundColor(HubTheme.muted)
                    ForEach(0..<5) { level in
                        RoundedRectangle(cornerRadius: 2).fill(Self.heatColor(level)).frame(width: 10, height: 10)
                    }
                    Text(tr("Plus")).font(.system(size: 10.5)).foregroundColor(HubTheme.muted)
                }
            }
            ActivityGrid(heat: summary.heat)
                .padding(.top, 4)
        }
    }

    static func heatColor(_ level: Int) -> Color {
        // One hue (white), light to dark on black: empty days stay almost invisible.
        [Color.white.opacity(0.06), Color.white.opacity(0.22), Color.white.opacity(0.42),
         Color.white.opacity(0.66), Color.white.opacity(0.92)][max(0, min(4, level))]
    }

    // MARK: Models & projects

    private var modelsCard: some View {
        HubCard(padding: 16) {
            HubLabel(tr("Par modèle"))
            let rows = Array(summary.models.prefix(8))
            let top = max(1, rows.first?.tokens ?? 1)
            if rows.isEmpty { emptyLine }
            ForEach(rows) { row in
                BarRow(title: row.name,
                       detail: row.cost.map { Self.money($0) } ?? tr("jetons seulement"),
                       value: Self.tokens(row.tokens),
                       fraction: Double(row.tokens) / Double(top),
                       color: row.provider == .claude ? Self.claudeColor : Self.codexColor)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var projectsCard: some View {
        HubCard(padding: 16) {
            HubLabel(tr("Par projet"))
            let rows = Array(summary.projects.prefix(8))
            let top = max(1, rows.first?.tokens ?? 1)
            if rows.isEmpty { emptyLine }
            ForEach(rows) { row in
                BarRow(title: row.name,
                       detail: row.cost > 0 ? Self.money(row.cost) : tr("%1$@ sessions", String(row.sessions)),
                       value: Self.tokens(row.tokens),
                       fraction: Double(row.tokens) / Double(top),
                       color: Color.white.opacity(0.75))
                    .help(row.path)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var emptyLine: some View {
        Text(tr("Rien sur cette période.")).font(.system(size: 12)).foregroundColor(HubTheme.secondary)
    }

    // MARK: Forecast

    private var forecastCard: some View {
        HubCard(padding: 16) {
            HubLabel(tr("Prévision des limites"))
            Text(tr("Au rythme actuel, quand la limite sera atteinte avant sa remise à zéro."))
                .font(.system(size: 11.5)).foregroundColor(HubTheme.secondary)
            let providers: [AIProviderID] = [.claude, .codex]
            let rows = providers.compactMap { usage.snapshots[$0] }.filter(\.isQuotaKnown)
            if rows.isEmpty {
                Text(tr("Nook ne connaît pas encore tes limites. Elles s’affichent après une session de Claude Code ou de Codex."))
                    .font(.system(size: 12)).foregroundColor(HubTheme.secondary)
            }
            ForEach(rows, id: \.id) { snap in
                VStack(alignment: .leading, spacing: 8) {
                    Text(snap.id.displayName).font(.system(size: 12.5, weight: .semibold)).foregroundColor(HubTheme.text)
                    if let used = snap.fiveHourFraction {
                        LimitMeter(title: tr("5 heures"), used: used,
                                   outcome: snap.reset5hDate.flatMap { LimitForecast.outcome(used: used, reset: $0, window: 5 * 3600) })
                    }
                    if let used = snap.sevenDayFraction {
                        LimitMeter(title: tr("7 jours"), used: used,
                                   outcome: snap.reset7dDate.flatMap { LimitForecast.outcome(used: used, reset: $0, window: 7 * 86_400) })
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    // MARK: Sessions

    private var sessionsCard: some View {
        HubCard(padding: 16) {
            HStack {
                HubLabel(tr("Sessions"))
                Spacer()
                if summary.sessions.count > 10 {
                    Button(showAllSessions ? tr("Moins") : tr("Tout voir (%1$@)", String(summary.sessions.count))) {
                        showAllSessions.toggle()
                    }
                    .buttonStyle(HubButtonStyle())
                }
            }
            if summary.sessions.isEmpty { emptyLine }
            let rows = showAllSessions ? Array(summary.sessions.prefix(100)) : Array(summary.sessions.prefix(10))
            ForEach(rows) { session in
                SessionRow(session: session)
                if session.id != rows.last?.id { HubDivider() }
            }
        }
    }

    // MARK: Accounts

    private var accountsCard: some View {
        HubCard(padding: 16) {
            HubLabel(tr("Comptes IA"))
            Text(tr("Les IA que Nook suit, leur compte et ce que l’encoche en montre."))
                .font(.system(size: 11.5)).foregroundColor(HubTheme.secondary)
            ForEach(usage.orderedHubSnapshots.filter { $0.installed || $0.hasActivity }, id: \.id) { snap in
                HStack(spacing: 10) {
                    Circle().fill(snap.sessionState.isLive ? HubTheme.text : Color.white.opacity(0.18))
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snap.id.displayName).font(.system(size: 12.5, weight: .medium)).foregroundColor(HubTheme.text)
                        Text(accountLine(snap)).font(.system(size: 11)).foregroundColor(HubTheme.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if snap.isQuotaKnown {
                        Text(snap.percentageLabel).font(.system(size: 12, weight: .semibold))
                            .foregroundColor(HubTheme.body).monospacedDigit()
                    }
                    Toggle(tr("Encoche"), isOn: Binding(get: { usage.isProviderVisible(snap.id) },
                                                         set: { _ in usage.toggleProviderVisibility(snap.id) }))
                        .toggleStyle(.switch).controlSize(.mini)
                        .help(tr("Montrer cette IA dans l’encoche"))
                    Button(tr("Ouvrir")) { usage.focusApp(for: snap.id) }
                        .buttonStyle(HubButtonStyle())
                }
                .padding(.vertical, 3)
            }
            HubDivider()
            HubRow(title: tr("Prévenir avant la limite"), detail: tr("Une alerte quand une IA approche de sa limite.")) {
                Toggle("", isOn: $usage.alertsEnabled).toggleStyle(.switch).labelsHidden()
            }
        }
    }

    private func accountLine(_ snap: AIProviderSnapshot) -> String {
        var parts: [String] = []
        if !snap.accountLabel.isEmpty { parts.append(snap.accountLabel) }
        if let plan = snap.planName, !plan.isEmpty { parts.append(plan) }
        if parts.isEmpty { parts.append(snap.installed ? tr("Installé") : tr("Pas installé")) }
        return parts.joined(separator: " · ")
    }

    // MARK: Formatting

    static func tokens(_ n: Int) -> String {
        let v = Double(n)
        switch v {
        case 1_000_000_000...: return tr("%1$@ Md", String(format: "%.1f", v / 1_000_000_000))
        case 1_000_000...:     return String(format: "%.1f M", v / 1_000_000)
        case 10_000...:        return String(format: "%.0f k", v / 1_000)
        case 1_000...:         return String(format: "%.1f k", v / 1_000)
        default:               return String(n)
        }
    }

    static func money(_ usd: Double) -> String {
        usd.formatted(.currency(code: "USD").precision(.fractionLength(usd >= 100 ? 0 : 2)))
    }

    static func percent(_ f: Double) -> String {
        f.formatted(.percent.precision(.fractionLength(0)))
    }
}

// MARK: - Pieces

/// A label, a thin bar for its share, its value: one row of "Par modèle" / "Par projet".
private struct BarRow: View {
    let title: String
    let detail: String
    let value: String
    let fraction: Double
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 12, weight: .medium)).foregroundColor(HubTheme.text).lineLimit(1)
                Spacer(minLength: 6)
                Text(detail).font(.system(size: 11)).foregroundColor(HubTheme.secondary).monospacedDigit()
                Text(value).font(.system(size: 12, weight: .semibold)).foregroundColor(HubTheme.body)
                    .monospacedDigit().frame(minWidth: 52, alignment: .trailing)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.06))
                    Capsule().fill(color).frame(width: max(4, geo.size.width * fraction))
                }
            }
            .frame(height: 4)
        }
        .padding(.vertical, 2)
    }
}

private struct LimitMeter: View {
    let title: String
    let used: Double
    let outcome: LimitForecast.Outcome?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 11.5)).foregroundColor(HubTheme.secondary)
                Spacer()
                Text(HubAIStatsPage.percent(min(1, used))).font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(HubTheme.body).monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule().fill(Color.white.opacity(0.85)).frame(width: max(4, geo.size.width * min(1, used)))
                }
            }
            .frame(height: 5)
            if let outcome {
                HStack(spacing: 5) {
                    Image(systemName: icon(outcome)).font(.system(size: 10, weight: .semibold))
                    Text(text(outcome)).font(.system(size: 11.5))
                }
                .foregroundColor(isWarning(outcome) ? HubTheme.red : HubTheme.secondary)
            }
        }
    }

    private func isWarning(_ o: LimitForecast.Outcome) -> Bool {
        if case .holds = o { return false }
        return true
    }

    private func icon(_ o: LimitForecast.Outcome) -> String {
        isWarning(o) ? "exclamationmark.triangle.fill" : "checkmark.circle"
    }

    private func text(_ o: LimitForecast.Outcome) -> String {
        switch o {
        case .full:             return tr("Limite atteinte.")
        case .reached(let d):   return tr("Limite atteinte vers %1$@ à ce rythme.", Self.when(d))
        case .holds(let d):     return tr("Tu tiens jusqu’à la remise à zéro (%1$@).", Self.when(d))
        }
    }

    static func when(_ d: Date) -> String {
        Calendar.current.isDateInToday(d)
            ? d.formatted(date: .omitted, time: .shortened)
            : d.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

private struct SessionRow: View {
    let session: AIStatsEngine.Session

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(session.provider == .claude ? HubAIStatsPage.claudeColor : HubAIStatsPage.codexColor)
                .frame(width: 3, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title ?? session.projectName)
                    .font(.system(size: 12.5, weight: .medium)).foregroundColor(HubTheme.text).lineLimit(1)
                Text("\(session.provider.name) · \(session.projectName) · \(session.model) · \(session.end.formatted(.relative(presentation: .named)))")
                    .font(.system(size: 11)).foregroundColor(HubTheme.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(HubAIStatsPage.tokens(session.tokens)).font(.system(size: 12, weight: .semibold))
                    .foregroundColor(HubTheme.body).monospacedDigit()
                Text(duration + (session.cost > 0 ? " · " + HubAIStatsPage.money(session.cost) : ""))
                    .font(.system(size: 11)).foregroundColor(HubTheme.secondary).monospacedDigit()
            }
            Button(tr("Reprendre")) { SessionResume.open(session) }
                .buttonStyle(HubButtonStyle())
                .disabled(!SessionResume.canOpen(session))
                .help(tr("Rouvre cette session dans le Terminal"))
        }
        .padding(.vertical, 3)
    }

    private var duration: String {
        let minutes = Int(session.duration / 60)
        if minutes < 1 { return tr("< 1 min") }
        if minutes < 60 { return tr("%1$@ min", String(minutes)) }
        return tr("%1$@ h %2$@", String(minutes / 60), String(format: "%02d", minutes % 60))
    }
}

/// GitHub-style grid: one column per week, one square per day, today at the bottom right.
private struct ActivityGrid: View {
    let heat: [Date: Int]
    private let weeks = 26
    private let cell: CGFloat = 12
    private let gap: CGFloat = 3

    var body: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let weekdayToday = (cal.component(.weekday, from: today) - cal.firstWeekday + 7) % 7
        let firstDay = cal.date(byAdding: .day, value: -((weeks - 1) * 7 + weekdayToday), to: today)!
        let values = heat.values.filter { $0 > 0 }.sorted()
        let cuts = [0.25, 0.5, 0.75].map { q in values.isEmpty ? 0 : values[min(values.count - 1, Int(Double(values.count) * q))] }

        HStack(alignment: .top, spacing: gap) {
            ForEach(0..<weeks, id: \.self) { week in
                VStack(spacing: gap) {
                    ForEach(0..<7, id: \.self) { weekday in
                        let day = cal.date(byAdding: .day, value: week * 7 + weekday, to: firstDay)!
                        if day > today {
                            Color.clear.frame(width: cell, height: cell)
                        } else {
                            let n = heat[day] ?? 0
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(HubAIStatsPage.heatColor(level(n, cuts)))
                                .frame(width: cell, height: cell)
                                .help("\(day.formatted(date: .abbreviated, time: .omitted)) · \(HubAIStatsPage.tokens(n)) \(tr("jetons"))")
                        }
                    }
                }
            }
        }
    }

    private func level(_ n: Int, _ cuts: [Int]) -> Int {
        guard n > 0 else { return 0 }
        if n <= cuts[0] { return 1 }
        if n <= cuts[1] { return 2 }
        if n <= cuts[2] { return 3 }
        return 4
    }
}

/// Reopens a session in Terminal: `claude --resume <id>` or `codex resume <id>`, in the session's folder.
enum SessionResume {
    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")

    static func canOpen(_ s: AIStatsEngine.Session) -> Bool {
        !s.id.isEmpty && s.id != "?" && s.id.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    static func open(_ s: AIStatsEngine.Session) {
        guard canOpen(s) else { return }
        let folder = s.cwd.replacingOccurrences(of: "'", with: "'\\''")
        let command = s.provider == .claude ? "claude --resume \(s.id)" : "codex resume \(s.id)"
        let script = """
        #!/bin/zsh -l
        cd '\(folder)' 2>/dev/null
        \(command)
        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nook-resume-\(s.id).command")
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            NSWorkspace.shared.open(url)
        } catch {
            NSLog("Nook stats: could not write the resume script: %@", error.localizedDescription)
        }
    }
}

#endif
