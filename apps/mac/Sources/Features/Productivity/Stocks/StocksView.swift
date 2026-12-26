import SwiftUI

// MARK: - The Bourse page of the notch, and its card on Home

/// A price chart. In "Direct" the time runs: the curve slides to the left and each new price comes in
/// at the right edge, where a dot breathes. Otherwise it is drawn once, from the start of the period to now.
struct StockChart: View {
    let points: [StockWatch.Point]
    let live: Bool
    let color: Color
    var lineWidth: CGFloat = 1.4
    var fill = false
    var dot = true

    var body: some View {
        if live {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                canvas(now: context.date)
            }
        } else {
            canvas(now: nil)
        }
    }

    private func canvas(now: Date?) -> some View {
        Canvas { context, size in
            guard let shape = Self.positions(points, size: size, now: now), shape.count > 0 else { return }
            var line = Path()
            for (index, point) in shape.enumerated() {
                if index == 0 { line.move(to: point) } else { line.addLine(to: point) }
            }
            if fill, let first = shape.first, let last = shape.last {
                var area = line
                area.addLine(to: CGPoint(x: last.x, y: size.height))
                area.addLine(to: CGPoint(x: first.x, y: size.height))
                area.closeSubpath()
                context.fill(area, with: .linearGradient(Gradient(colors: [color.opacity(0.28), color.opacity(0)]),
                                                         startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            }
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            if live, dot, let end = shape.last, let now {
                let breath = 0.5 + 0.5 * sin(now.timeIntervalSinceReferenceDate * 3)
                let halo = lineWidth * (3 + 3 * breath)
                context.fill(Path(ellipseIn: CGRect(x: end.x - halo, y: end.y - halo, width: halo * 2, height: halo * 2)),
                             with: .color(color.opacity(0.25 * (1 - breath) + 0.1)))
                let core = lineWidth * 1.6
                context.fill(Path(ellipseIn: CGRect(x: end.x - core, y: end.y - core, width: core * 2, height: core * 2)), with: .color(color))
            }
        }
    }

    /// Where each price goes. Live: by time over the last half hour, the last price held up to now.
    private static func positions(_ points: [StockWatch.Point], size: CGSize, now: Date?) -> [CGPoint]? {
        guard !points.isEmpty, size.width > 4, size.height > 2 else { return nil }
        let inset = min(3, size.height / 6)
        let height = size.height - inset * 2
        if let now {
            let window = StockWatch.Period.liveWindow
            let start = now.addingTimeInterval(-window)
            let before = points.last { $0.time < start }
            var shown = points.filter { $0.time >= start }
            // The line starts at the left edge: with the price it had then, or its first one.
            if let first = before ?? shown.first ?? points.last { shown.insert(StockWatch.Point(time: start, value: first.value), at: 0) }
            if let last = shown.last { shown.append(StockWatch.Point(time: now, value: last.value)) }
            let values = shown.map(\.value)
            guard let low = values.min(), let high = values.max() else { return nil }
            let flat = high - low < abs(high) * 0.0002
            let span = max(high - low, abs(high) * 0.0004, 1e-12)
            return shown.map { point in
                CGPoint(x: size.width * CGFloat(point.time.timeIntervalSince(start) / window),
                        y: flat ? size.height / 2 : inset + height - height * CGFloat((point.value - low) / span))
            }
        }
        let values = points.map(\.value)
        guard values.count > 1, let low = values.min(), let high = values.max() else { return nil }
        let flat = high - low < abs(high) * 0.0002
        let span = max(high - low, abs(high) * 0.0004, 1e-12)
        return values.enumerated().map { index, value in
            CGPoint(x: size.width * CGFloat(index) / CGFloat(values.count - 1),
                    y: flat ? size.height / 2 : inset + height - height * CGFloat((value - low) / span))
        }
    }
}

/// Starts asking for prices while the view is on screen.
private struct WatchesStocks: ViewModifier {
    func body(content: Content) -> some View {
        content
            .onAppear { StockWatch.shared.start() }
            .onDisappear { StockWatch.shared.stop() }
    }
}

extension View {
    func watchesStocks() -> some View { modifier(WatchesStocks()) }
}

/// No share followed yet: a word and the way to the Hub.
private struct StocksEmpty: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.line.uptrend.xyaxis").font(.system(size: 18, weight: .semibold)).foregroundColor(.white.opacity(0.5))
            Text(tr("Aucune action suivie")).font(.system(size: 11.5, weight: .medium)).foregroundColor(.white.opacity(0.6))
            Button(tr("Choisir dans le Hub")) { StocksView.openSettings() }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 10).frame(height: 22)
                .background(Capsule().fill(Color.white.opacity(0.12)))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A small mark for the tokens born on pump.fun.
struct PumpBadge: View {
    var body: some View {
        Text("pump")
            .font(.system(size: 7.5, weight: .heavy))
            .foregroundColor(.black)
            .padding(.horizontal, 3.5).frame(height: 11)
            .background(Capsule().fill(Color(hex: "#86EFAC")))
    }
}

/// The red dot of "Direct".
private struct LiveMark: View {
    @State private var on = false
    var body: some View {
        HStack(spacing: 3) {
            Circle().fill(Color(hex: "#FF453A")).frame(width: 5, height: 5).opacity(on ? 1 : 0.35)
            Text(tr("Direct")).font(.system(size: 9, weight: .bold))
        }
        .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { on = true } }
    }
}

// MARK: Page

struct StocksView: View {
    @ObservedObject private var watch = StockWatch.shared
    @State private var selected: String?

    static func openSettings() {
        FlowHubController.shared.show(.stocks)
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 470
            VStack(spacing: 7) {
                header
                if watch.symbols.isEmpty {
                    StocksEmpty()
                } else if wide {
                    HStack(alignment: .top, spacing: 12) {
                        list(compact: true).frame(width: 240)
                        detail(current)
                    }
                } else {
                    list(compact: false)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .watchesStocks()
    }

    private var current: String? {
        if let selected, watch.symbols.contains(selected) { return selected }
        return watch.symbols.first
    }

    private var header: some View {
        HStack(spacing: 4) {
            ForEach(StockWatch.Period.allCases) { period in
                let on = watch.period == period
                Button { watch.period = period } label: {
                    Text(period.short)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(on ? .black : .white.opacity(0.7))
                        .padding(.horizontal, period == .live ? 8 : 0)
                        .frame(minWidth: 30, minHeight: 20)
                        .background(Capsule().fill(on ? Color.white : Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help(period.title)
            }
            Spacer(minLength: 6)
            if watch.isLoading { ProgressView().controlSize(.mini).scaleEffect(0.8) }
            NotchIconPill(symbol: "slider.horizontal.3", help: tr("Choisir les actions")) { Self.openSettings() }
        }
    }

    private func list(compact: Bool) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 3) {
                if !watch.positions.isEmpty {
                    PortfolioRow()
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.07)))
                }
                ForEach(watch.symbols, id: \.self) { id in
                    Button { selected = id } label: {
                        StockRow(id: id, chart: !compact)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(compact && id == current ? Color.white.opacity(0.10) : Color.white.opacity(0.035)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.bottom, 2)
        }
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
    }

    @ViewBuilder private func detail(_ id: String?) -> some View {
        if let id, let quote = watch.quotes[id] {
            let color = watch.color(quote)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(quote.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    Text(quote.ticker).font(.system(size: 9.5, weight: .medium).monospaced()).foregroundColor(.white.opacity(0.45)).lineLimit(1)
                    if quote.token?.isPump == true { PumpBadge() }
                    Spacer(minLength: 4)
                    if watch.period == .live { LiveMark().foregroundColor(.white.opacity(0.7)) }
                    else { Text(watch.period.title).font(.system(size: 9.5)).foregroundColor(.white.opacity(0.45)) }
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(StockWatch.price(quote))
                        .font(.system(size: 20, weight: .semibold).monospacedDigit())
                        .contentTransition(.numericText(value: quote.price))
                        .animation(.smooth(duration: 0.35), value: quote.price)
                    if let change = watch.changeText(quote) {
                        Text(change).font(.system(size: 11.5, weight: .semibold).monospacedDigit()).foregroundColor(color)
                            .contentTransition(.numericText(value: quote.changePercent))
                            .animation(.smooth(duration: 0.35), value: quote.changePercent)
                    }
                }
                HStack(alignment: .top, spacing: 10) {
                    StockChart(points: quote.points, live: watch.period == .live, color: color, lineWidth: 1.7, fill: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if let token = quote.token { TokenFacts(token: token).frame(width: 150) }
                }
            }
        } else if let id, watch.failed.contains(id) {
            Text(tr("Cours introuvable pour %1$@", watch.name(of: id))).font(.system(size: 11)).foregroundColor(.white.opacity(0.5))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The trading figures of a token, and its links.
private struct TokenFacts: View {
    @ObservedObject private var watch = StockWatch.shared
    let token: StockWatch.Token

    var body: some View {
        VStack(alignment: .leading, spacing: 3.5) {
            HStack(spacing: 3) {
                ForEach([("m5", tr("5 min")), ("h1", tr("1 h")), ("h6", tr("6 h")), ("h24", tr("24 h"))], id: \.0) { key, label in
                    let value = token.changes[key]
                    VStack(spacing: 0) {
                        Text(label).font(.system(size: 7.5, weight: .medium)).foregroundColor(.white.opacity(0.45))
                        Text(value.map { ($0 >= 0 ? "+" : "−") + abs($0).formatted(.number.precision(.fractionLength(abs($0) >= 100 ? 0 : 1))) } ?? "—")
                            .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                            .foregroundColor(value.map { watch.color(up: $0 >= 0) } ?? .white.opacity(0.4))
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white.opacity(0.05)))
                }
            }
            fact(tr("Cap. marché"), StockWatch.compact(token.marketCap))
            fact(tr("Liquidité"), StockWatch.compact(token.liquidity))
            fact(tr("Volume 24 h"), StockWatch.compact(token.volume))
            if let buys = token.buys, let sells = token.sells {
                fact(tr("Achats / ventes"), "\(StockWatch.compact(Double(buys), dollars: false)) / \(StockWatch.compact(Double(sells), dollars: false))")
            }
            Spacer(minLength: 0)
            SafetyBadge(id: StockWatch.tokenID(chain: token.chain, address: token.address))
            HStack(spacing: 4) {
                if token.isPump, let page = token.pumpPage { link("pump.fun") { StockWatch.open(page) } }
                link("DEX") { StockWatch.open(token.page) }
                link("", symbol: "doc.on.doc") { StockWatch.copy(token.address) }.help(tr("Copier l’adresse"))
            }
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.system(size: 9)).foregroundColor(.white.opacity(0.5))
            Spacer(minLength: 4)
            Text(value).font(.system(size: 9.5, weight: .semibold).monospacedDigit()).lineLimit(1)
        }
    }

    private func link(_ title: String, symbol: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 2) {
                if let symbol { Image(systemName: symbol).font(.system(size: 7.5, weight: .bold)) }
                if !title.isEmpty { Text(title).font(.system(size: 8.5, weight: .semibold)) }
            }
            .padding(.horizontal, 5).frame(height: 17)
            .background(Capsule().fill(Color.white.opacity(0.09)))
        }
        .buttonStyle(.plain)
    }
}

/// One line: the name, the small chart, the price and its change.
struct StockRow: View {
    @ObservedObject private var watch = StockWatch.shared
    let id: String
    var chart = true
    var small = false

    var body: some View {
        let quote = watch.quotes[id]
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(watch.name(of: id)).font(.system(size: small ? 10.5 : 11.5, weight: .semibold)).lineLimit(1)
                    if quote?.token?.isPump == true { PumpBadge() }
                }
                Text(quote?.ticker ?? StockWatch.ticker(of: id))
                    .font(.system(size: small ? 8.5 : 9, weight: .medium).monospaced()).foregroundColor(.white.opacity(0.4)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if chart {
                Group {
                    if let quote, !quote.points.isEmpty {
                        StockChart(points: quote.points, live: watch.period == .live, color: watch.color(quote), lineWidth: small ? 1.1 : 1.3)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: small ? 42 : 64, height: small ? 18 : 22)
            }
            VStack(alignment: .trailing, spacing: 1) {
                if let quote {
                    Text(StockWatch.price(quote))
                        .font(.system(size: small ? 10.5 : 11.5, weight: .semibold).monospacedDigit()).lineLimit(1)
                        .contentTransition(.numericText(value: quote.price))
                        .animation(.smooth(duration: 0.35), value: quote.price)
                    if let change = watch.changeText(quote) {
                        Text(change).font(.system(size: small ? 9 : 9.5, weight: .semibold).monospacedDigit())
                            .foregroundColor(watch.color(quote)).lineLimit(1)
                    }
                } else {
                    Text(watch.failed.contains(id) ? "—" : "…").font(.system(size: 11)).foregroundColor(.white.opacity(0.4))
                }
            }
            .frame(minWidth: small ? 70 : 78, alignment: .trailing)
            .fixedSize()
        }
    }
}

/// A small round button of the page's top line.
private struct NotchIconPill: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                .frame(width: 22, height: 20)
                .background(Capsule().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

// MARK: Card on Home

/// Beside the music, in the same height: the lines spread over the whole card, the title at the top.
struct StocksHomeCard: View {
    @ObservedObject private var watch = StockWatch.shared

    var body: some View {
        Group {
            if watch.symbols.isEmpty {
                StocksEmpty()
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 5) {
                        Image(systemName: "chart.line.uptrend.xyaxis").font(.system(size: 9.5, weight: .semibold))
                        Text(tr("Bourse")).font(.system(size: 10, weight: .semibold))
                        Spacer(minLength: 4)
                        if watch.period == .live { LiveMark() } else {
                            Text(watch.period.short).font(.system(size: 9, weight: .semibold)).foregroundColor(.white.opacity(0.4))
                        }
                    }
                    .foregroundColor(.white.opacity(0.6))
                    .padding(.bottom, 4)
                    let withPortfolio = !watch.positions.isEmpty
                    if withPortfolio { PortfolioRow(small: true).frame(maxHeight: .infinity) }
                    let lines = max(0, watch.cardCount - (withPortfolio ? 1 : 0))
                    ForEach(watch.symbols.prefix(lines), id: \.self) { id in
                        StockRow(id: id, chart: watch.cardCharts, small: true)
                            .frame(maxHeight: .infinity)
                    }
                    if min(watch.symbols.count, lines) + (withPortfolio ? 1 : 0) < watch.cardCount { Spacer(minLength: 0) }
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
                .onTapGesture {
                    let state = AppState.shared
                    state.lastActivity = .now
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) { state.view = .stocks }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .watchesStocks()
    }
}

// MARK: Closed notch

/// On the right of the closed notch: a followed price, or the portfolio, in two small lines.
/// The line flashes green or red for a moment each time the price moves.
struct NotchTickerView: View {
    @ObservedObject private var watch = StockWatch.shared
    let id: String
    var height: CGFloat = 32
    @State private var flash: Bool?

    var body: some View {
        let shown = values
        VStack(spacing: 0) {
            Text(shown.label)
                .font(.system(size: 7.5, weight: .bold))
                .foregroundColor(.white.opacity(0.5))
            Text(shown.main)
                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundColor(shown.mainColor)
                .contentTransition(.numericText(value: shown.value))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.55)
        .padding(.horizontal, 3)
        .padding(.vertical, 1)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill((flash.map { watch.color(up: $0) } ?? .clear).opacity(flash == nil ? 0 : 0.28)))
        .animation(.smooth(duration: 0.35), value: shown.value)
        .onChange(of: shown.value) { old, new in
            guard old != 0, new != old else { return }
            withAnimation(.easeOut(duration: 0.15)) { flash = new > old }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { withAnimation(.easeIn(duration: 0.5)) { flash = nil } }
        }
        .help(watch.name(of: id))
        .onTapGesture {
            AppState.shared.lastActivity = .now
            NotificationCenter.default.post(name: .hookExpand, object: IslandView.stocks)
        }
    }

    private var values: (label: String, main: String, mainColor: Color, value: Double) {
        if id == StockWatch.portfolioID {
            guard let sum = watch.summary else { return (tr("Portef."), "…", .white, 0) }
            if watch.notchShowsChange {
                return (tr("Portef."), StockWatch.percent(sum.dayPercent), watch.color(up: sum.day >= 0), sum.dayPercent)
            }
            return (tr("Portef."), StockWatch.compact(sum.value, dollars: false), watch.color(up: sum.day >= 0), sum.value)
        }
        guard let quote = watch.quotes[id] else { return (Self.short(StockWatch.ticker(of: id)), "…", .white, 0) }
        let label = Self.short(quote.ticker)
        if watch.notchShowsChange {
            return (label, StockWatch.percent(quote.changePercent), watch.color(quote), quote.changePercent)
        }
        let price = quote.price >= 10_000 ? StockWatch.compact(quote.price, dollars: false) : StockWatch.amount(quote.price)
        return (label, price, watch.color(quote), quote.price)
    }

    /// "BTC-EUR" → "BTC", "^FCHI" → "FCHI", "$PUMP" → "PUMP".
    static func short(_ ticker: String) -> String {
        var text = ticker.trimmingCharacters(in: CharacterSet(charactersIn: "^$"))
        if let dash = text.firstIndex(of: "-") { text = String(text[..<dash]) }
        if let dot = text.firstIndex(of: ".") { text = String(text[..<dot]) }
        return String(text.prefix(6))
    }
}

// MARK: Portfolio line and token risk

/// The whole portfolio, as a line of the page or of the card.
struct PortfolioRow: View {
    @ObservedObject private var watch = StockWatch.shared
    var small = false

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(tr("Mon portefeuille")).font(.system(size: small ? 10.5 : 11.5, weight: .semibold)).lineLimit(1)
                if let gain = watch.summary?.gain, let percent = watch.summary?.gainPercent {
                    Text(tr("Depuis l’achat %1$@", StockWatch.percent(percent)))
                        .font(.system(size: small ? 8.5 : 9, weight: .medium)).foregroundColor(watch.color(up: gain >= 0)).lineLimit(1)
                } else {
                    Text(tr("%1$@ lignes", "\(watch.positions.count)")).font(.system(size: small ? 8.5 : 9)).foregroundColor(.white.opacity(0.4))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 1) {
                if let sum = watch.summary {
                    Text(StockWatch.money(sum.value, sum.currency))
                        .font(.system(size: small ? 10.5 : 11.5, weight: .semibold).monospacedDigit()).lineLimit(1)
                        .contentTransition(.numericText(value: sum.value))
                        .animation(.smooth(duration: 0.35), value: sum.value)
                    Text(StockWatch.percent(sum.dayPercent))
                        .font(.system(size: small ? 9 : 9.5, weight: .semibold).monospacedDigit()).foregroundColor(watch.color(up: sum.day >= 0))
                } else {
                    Text("…").font(.system(size: 11)).foregroundColor(.white.opacity(0.4))
                }
            }
            .fixedSize()
        }
    }
}

/// "Risque faible", "moyen" or "élevé", once the token has been checked.
struct SafetyBadge: View {
    @ObservedObject private var watch = StockWatch.shared
    let id: String

    var body: some View {
        Group {
            if let safety = watch.safety[id] {
                HStack(spacing: 3) {
                    Image(systemName: safety.level == .low ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                        .font(.system(size: 8, weight: .bold))
                    Text(safety.title).font(.system(size: 8.5, weight: .bold))
                }
                .foregroundColor(safety.color)
                .padding(.horizontal, 5).frame(height: 15)
                .background(Capsule().fill(safety.color.opacity(0.15)))
                .help(safety.checks.map { ($0.ok == false ? "⚠︎ " : "· ") + $0.title + ($0.detail.isEmpty ? "" : " : \($0.detail)") }.joined(separator: "\n"))
            } else {
                ProgressView().controlSize(.mini).scaleEffect(0.6).frame(height: 15)
            }
        }
        .task(id: id) { await watch.checkSafety(id) }
    }
}
