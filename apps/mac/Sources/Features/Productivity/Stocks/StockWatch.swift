import AppKit
import Foundation
import SwiftUI

// MARK: - Stocks and tokens
// The prices of the shares, indices, currencies and crypto tokens (pump.fun and the other Solana or EVM
// exchanges) the user follows, for the notch's Bourse page and its card on Home.
// Shares: Yahoo Finance's public chart service, every symbol in one request. Tokens: DexScreener for the
// price and the trading figures, GeckoTerminal for their charts. No account, no key. Prices are only
// asked for while a page or a card that shows them is on screen, so Nook stays quiet otherwise.
// Nothing here buys or sells: it only shows.

@MainActor
final class StockWatch: ObservableObject {
    static let shared = StockWatch()

    /// The time a chart covers, and the change shown beside each price.
    enum Period: String, CaseIterable, Identifiable, Codable {
        /// The last half hour, sliding as new prices come in.
        case live
        case day, week, month, halfYear, year, fiveYears

        var id: String { rawValue }
        var title: String {
            switch self {
            case .live:      return tr("Direct")
            case .day:       return tr("1 jour")
            case .week:      return tr("5 jours")
            case .month:     return tr("1 mois")
            case .halfYear:  return tr("6 mois")
            case .year:      return tr("1 an")
            case .fiveYears: return tr("5 ans")
            }
        }
        var short: String {
            switch self {
            case .live:      return tr("Direct")
            case .day:       return tr("1J")
            case .week:      return tr("5J")
            case .month:     return tr("1M")
            case .halfYear:  return tr("6M")
            case .year:      return tr("1A")
            case .fiveYears: return tr("5A")
            }
        }
        /// What the live chart shows: the last half hour.
        static let liveWindow: TimeInterval = 30 * 60

        fileprivate var yahoo: (range: String, interval: String) {
            switch self {
            case .live:      return ("1d", "1m")
            case .day:       return ("1d", "5m")
            case .week:      return ("5d", "30m")
            case .month:     return ("1mo", "1d")
            case .halfYear:  return ("6mo", "1d")
            case .year:      return ("1y", "1wk")
            case .fiveYears: return ("5y", "1mo")
            }
        }
        fileprivate var gecko: (frame: String, aggregate: Int, limit: Int) {
            switch self {
            case .live:      return ("minute", 1, 40)
            case .day:       return ("minute", 15, 96)
            case .week:      return ("hour", 2, 60)
            case .month:     return ("hour", 12, 60)
            case .halfYear:  return ("day", 1, 180)
            case .year:      return ("day", 1, 365)
            case .fiveYears: return ("day", 1, 1000)
            }
        }
    }

    /// What is written beside each price.
    enum ChangeStyle: String, CaseIterable, Identifiable, Codable {
        case percent, value, both, none
        var id: String { rawValue }
        var title: String {
            switch self {
            case .percent: return tr("En %")
            case .value:   return tr("En valeur")
            case .both:    return tr("Les deux")
            case .none:    return tr("Rien")
            }
        }
    }

    /// Green and red, or only white and grey like the rest of Nook.
    enum Tint: String, CaseIterable, Identifiable, Codable {
        case colors, mono
        var id: String { rawValue }
        var title: String { self == .colors ? tr("Vert et rouge") : tr("Noir et blanc") }
    }

    struct Point: Equatable {
        var time: Date
        var value: Double
    }

    /// The trading figures of a crypto token, from DexScreener.
    struct Token: Equatable {
        var chain: String
        var address: String
        var pool: String
        var dex: String
        var marketCap: Double?
        var liquidity: Double?
        var volume: Double?
        var buys: Int?
        var sells: Int?
        /// By "m5", "h1", "h6" and "h24", in percent.
        var changes: [String: Double]
        var page: URL?
        var created: Date?

        /// Born on pump.fun: its address ends with "pump", or it trades there.
        var isPump: Bool { address.hasSuffix("pump") || dex.hasPrefix("pump") }
        var pumpPage: URL? { chain == "solana" ? URL(string: "https://pump.fun/coin/\(address)") : nil }
    }

    struct Quote: Equatable {
        var id: String
        var name: String
        var ticker: String
        var currency: String
        var price: Double
        /// The price at the start of the period.
        var reference: Double
        var points: [Point]
        var at: Date
        var token: Token?
        /// Yesterday's closing price, for the change of the day whatever the chart shows.
        var dayReference: Double?

        var change: Double { price - reference }
        var changePercent: Double { reference == 0 ? 0 : change / reference * 100 }
        var isUp: Bool { change >= 0 }
    }

    struct Found: Identifiable, Hashable {
        /// A Yahoo symbol ("AAPL", "^FCHI") or "dex:chain:address" for a token.
        var id: String
        var name: String
        var place: String
        var isPump = false
        var marketCap: Double?
    }

    private struct Saved: Codable {
        var symbols: [String]
        var names: [String: String] = [:]
        var period: Period = .day
        var changeStyle: ChangeStyle = .percent
        var tint: Tint = .colors
        var minutes: Int = 5
        var cardCount: Int = 3
        var cardCharts: Bool = true
        /// How often prices are asked for, in seconds (before: `minutes`).
        var seconds: Int?
        /// What the closed notch shows on its right: a followed id, `StockWatch.portfolioID`, or nothing.
        var notchTicker: String?
        var notchShowsChange: Bool?
        var alerts: [PriceAlert]?
        var positions: [Position]?
        var homeCurrency: String?
    }

    private static let starting = ["^FCHI", "^GSPC", "AAPL", "BTC-EUR"]

    @Published private var saved = Saved(symbols: StockWatch.starting, seconds: 5) { didSet { store() } }
    @Published private(set) var quotes: [String: Quote] = [:]
    @Published private(set) var failed: Set<String> = []
    /// Only while nothing was ever received: later updates come in quietly.
    @Published private(set) var isLoading = false

    private static let key = "nook.stocks.v1"
    private var watchers = 0
    private var timer: Timer?
    private var busy = false
    /// The prices received since watching started: the live chart, and the alerts' moves.
    var live: [String: [Point]] = [:]
    /// What one unit of each currency is worth in dollars.
    @Published var usd: [String: Double] = ["USD": 1]
    var ratesAt = Date.distantPast
    /// The token checks already made, by id.
    @Published var safety: [String: Safety] = [:]
    /// Whether each alert's condition was met at the last look, to fire only when it becomes true.
    var alertWasMet: [UUID: Bool] = [:]
    var alertFiredAt: [UUID: Date] = [:]
    /// Token charts come from GeckoTerminal, which is asked less often.
    private var tokenCharts: [String: (period: Period, at: Date, points: [Point])] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key), let old = try? JSONDecoder().decode(Saved.self, from: data) { saved = old }
        // The closed notch or an alert may need prices with nothing open.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.needsBackground else { return }
            self.refresh()
            self.restartTimer()
        }
    }

    /// Prices are needed with no page open: for the closed notch, or to watch the alerts.
    private var needsBackground: Bool { saved.notchTicker != nil || !(saved.alerts ?? []).isEmpty }

    private func store() { UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.key) }

    // MARK: Choices

    var symbols: [String] { saved.symbols }
    var period: Period {
        get { saved.period }
        set { guard newValue != saved.period else { return }; saved.period = newValue; refresh() }
    }
    var changeStyle: ChangeStyle { get { saved.changeStyle } set { saved.changeStyle = newValue } }
    var tint: Tint { get { saved.tint } set { saved.tint = newValue } }
    /// How often prices are asked for while they are shown.
    var seconds: Int { get { saved.seconds ?? 5 } set { saved.seconds = min(900, max(2, newValue)); restartTimer() } }
    static let secondChoices = [2, 5, 10, 30, 60, 300]
    /// How many lines the card on Home shows.
    var cardCount: Int { get { saved.cardCount } set { saved.cardCount = min(4, max(1, newValue)) } }
    var cardCharts: Bool { get { saved.cardCharts } set { saved.cardCharts = newValue } }

    /// What the closed notch shows on its right: a followed id, `portfolioID`, or nothing.
    var notchTicker: String? {
        get { saved.notchTicker }
        set { saved.notchTicker = newValue; refresh(); restartTimer() }
    }
    /// The closed notch writes the change rather than the price.
    var notchShowsChange: Bool { get { saved.notchShowsChange ?? false } set { saved.notchShowsChange = newValue } }
    var alerts: [PriceAlert] {
        get { saved.alerts ?? [] }
        set { saved.alerts = newValue; restartTimer() }
    }
    var positions: [Position] { get { saved.positions ?? [] } set { saved.positions = newValue } }
    /// The currency the portfolio is counted in.
    var homeCurrency: String { get { saved.homeCurrency ?? "EUR" } set { saved.homeCurrency = newValue } }

    func name(of id: String) -> String { quotes[id]?.name ?? saved.names[id] ?? Self.ticker(of: id) }

    /// What is written under the name: the Yahoo symbol, or the start and end of a token's address.
    static func ticker(of id: String) -> String {
        guard let token = Self.token(id) else { return id }
        return token.address.count > 10 ? "\(token.address.prefix(4))…\(token.address.suffix(4))" : token.address
    }

    func add(_ found: Found) {
        let id = Self.token(found.id) == nil ? found.id.uppercased() : found.id
        guard !saved.symbols.contains(id) else { return }
        saved.symbols.append(id)
        if !found.name.isEmpty { saved.names[id] = found.name }
        if watchers > 0 { refresh() }
    }

    func remove(_ id: String) {
        saved.symbols.removeAll { $0 == id }
        if saved.notchTicker == id { saved.notchTicker = nil }
        saved.alerts?.removeAll { $0.symbol == id }
        safety[id] = nil
        saved.names[id] = nil
        quotes[id] = nil
        live[id] = nil
        tokenCharts[id] = nil
    }

    func move(_ id: String, by step: Int) {
        guard let from = saved.symbols.firstIndex(of: id) else { return }
        let to = min(saved.symbols.count - 1, max(0, from + step))
        guard to != from else { return }
        saved.symbols.swapAt(from, to)
    }

    func resetChoices() {
        // The portfolio and the alerts are the user's own: they stay.
        let kept = saved
        saved = Saved(symbols: Self.starting, seconds: 5)
        saved.positions = kept.positions
        saved.homeCurrency = kept.homeCurrency
        saved.symbols += (kept.positions ?? []).map(\.symbol).filter { !Self.starting.contains($0) }
        saved.alerts = kept.alerts?.filter { saved.symbols.contains($0.symbol) }
        quotes = [:]
        live = [:]
        tokenCharts = [:]
        refresh()
    }

    // MARK: Watching

    /// A view that shows prices calls this when it appears, and `stop` when it goes.
    func start() {
        watchers += 1
        guard watchers == 1 else { return }
        refresh()
        restartTimer()
    }

    func stop() {
        watchers = max(0, watchers - 1)
        guard watchers == 0 else { return }
        restartTimer()
    }

    var isWatching: Bool { watchers > 0 }

    func restartTimer() {
        timer?.invalidate()
        timer = nil
        // The Bourse plugin: removed, no price is asked for.
        guard PluginRegistry.shared.isInstalled("stocks") else { return }
        let every: TimeInterval
        if watchers > 0 || saved.notchTicker != nil {
            every = TimeInterval(seconds)
        } else if !(saved.alerts ?? []).isEmpty {
            // Only alerts to watch: every half minute is enough.
            every = max(30, TimeInterval(seconds))
        } else {
            return
        }
        timer = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { _ in
            MainActor.assumeIsolated { StockWatch.shared.refresh() }
        }
        timer?.tolerance = min(1, every / 5)
    }

    /// Asks for every price now: shares in one request, tokens in one per chain.
    func refresh() {
        guard !busy, PluginRegistry.shared.isInstalled("stocks") else { return }
        let ids = saved.symbols
        guard !ids.isEmpty else { return }
        busy = true
        if quotes.isEmpty { isLoading = true }
        let period = saved.period
        let wantsRates = Date().timeIntervalSince(ratesAt) > 300
        Task {
            if wantsRates, let got = await Self.fetchRates() { usd.merge(got) { $1 }; ratesAt = .now }
            let stocks = ids.filter { Self.token($0) == nil }
            let tokens = ids.compactMap { id in Self.token(id).map { (id, $0) } }
            async let shares = Self.fetchStocks(stocks, period: period)
            async let coins = Self.fetchTokens(tokens)
            let (got, gotTokens) = await (shares, coins)
            var fresh = got
            for (id, token) in gotTokens {
                fresh[id] = await tokenQuote(id: id, base: token, period: period)
            }
            apply(fresh, asked: ids, period: period)
            checkAlerts()
            busy = false
            isLoading = false
        }
    }

    private func apply(_ fresh: [String: Quote], asked: [String], period: Period) {
        guard period == saved.period else { return }
        let now = Date()
        for id in asked {
            guard saved.symbols.contains(id) else { continue }
            guard var quote = fresh[id] else { failed.insert(id); continue }
            failed.remove(id)
            // The prices seen since the page opened go on after the last minute the server gave.
            var seen = live[id] ?? []
            if seen.last?.value != quote.price || (seen.last.map { now.timeIntervalSince($0.time) > 20 } ?? true) {
                seen.append(Point(time: now, value: quote.price))
            }
            // Kept an hour: the chart shows the last half hour, the alerts look back up to an hour.
            seen.removeAll { now.timeIntervalSince($0.time) > 3700 }
            live[id] = seen
            if period == .live {
                let start = now.addingTimeInterval(-Period.liveWindow)
                let lastServer = quote.points.last?.time ?? .distantPast
                var points = quote.points.filter { $0.time >= start }
                points += seen.filter { $0.time > lastServer && $0.time >= start }
                if points.isEmpty { points = [Point(time: now, value: quote.price)] }
                quote.points = points
                quote.reference = points.first?.value ?? quote.price
            } else {
                quote.points.append(Point(time: now, value: quote.price))
            }
            if quotes[id] != quote { quotes[id] = quote }
            if saved.names[id] == nil { saved.names[id] = quote.name }
        }
    }

    // MARK: Yahoo Finance

    private static let agent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    static func get(_ url: URL) async -> Any? {
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text) }
        return nil
    }

    private static func fetchStocks(_ symbols: [String], period: Period) async -> [String: Quote] {
        guard !symbols.isEmpty else { return [:] }
        var result: [String: Quote] = [:]
        // Yahoo answers up to twenty symbols at a time.
        for chunk in stride(from: 0, to: symbols.count, by: 20).map({ Array(symbols[$0..<min($0 + 20, symbols.count)]) }) {
            var parts = URLComponents(string: "https://query1.finance.yahoo.com/v7/finance/spark")!
            parts.queryItems = [URLQueryItem(name: "symbols", value: chunk.joined(separator: ",")),
                                URLQueryItem(name: "range", value: period.yahoo.range),
                                URLQueryItem(name: "interval", value: period.yahoo.interval)]
            guard let url = parts.url, let root = await get(url) as? [String: Any],
                  let list = (root["spark"] as? [String: Any])?["result"] as? [[String: Any]] else { continue }
            for item in list {
                guard let symbol = item["symbol"] as? String,
                      let response = (item["response"] as? [[String: Any]])?.first,
                      let meta = response["meta"] as? [String: Any],
                      let price = number(meta["regularMarketPrice"]) else { continue }
                let times = (response["timestamp"] as? [Any])?.compactMap(number) ?? []
                let closes = (((response["indicators"] as? [String: Any])?["quote"] as? [[String: Any]])?.first?["close"] as? [Any]) ?? []
                var points: [Point] = []
                for (index, time) in times.enumerated() where index < closes.count {
                    if let value = number(closes[index]) { points.append(Point(time: Date(timeIntervalSince1970: time), value: value)) }
                }
                let reference = number(meta["chartPreviousClose"]) ?? number(meta["previousClose"]) ?? points.first?.value ?? price
                let name = (meta["shortName"] as? String) ?? (meta["longName"] as? String) ?? symbol
                let key = symbols.first { $0.caseInsensitiveCompare(symbol) == .orderedSame } ?? symbol
                result[key] = Quote(id: key, name: name, ticker: symbol, currency: (meta["currency"] as? String) ?? "",
                                    price: price, reference: reference, points: points, at: .now,
                                    dayReference: number(meta["previousClose"]) ?? (period == .day ? reference : nil))
            }
        }
        return result
    }

    // MARK: Tokens (DexScreener, GeckoTerminal)

    /// A token's chain and address, from its id ("dex:solana:…").
    static func token(_ id: String) -> (chain: String, address: String)? {
        let parts = id.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3, parts[0] == "dex" else { return nil }
        return (parts[1], parts[2])
    }

    static func tokenID(chain: String, address: String) -> String { "dex:\(chain):\(address)" }

    /// The pair of each token with the most money in it.
    private static func bestPairs(_ pairs: [[String: Any]]) -> [String: [String: Any]] {
        var best: [String: [String: Any]] = [:]
        for pair in pairs {
            guard let chain = pair["chainId"] as? String,
                  let address = (pair["baseToken"] as? [String: Any])?["address"] as? String else { continue }
            let id = tokenID(chain: chain, address: address)
            let money = number((pair["liquidity"] as? [String: Any])?["usd"]) ?? 0
            if let old = best[id], (number((old["liquidity"] as? [String: Any])?["usd"]) ?? 0) >= money { continue }
            best[id] = pair
        }
        return best
    }

    private static func quote(fromPair pair: [String: Any], id: String) -> Quote? {
        guard let base = pair["baseToken"] as? [String: Any], let price = number(pair["priceUsd"]),
              let chain = pair["chainId"] as? String, let address = base["address"] as? String else { return nil }
        var changes: [String: Double] = [:]
        for (key, value) in (pair["priceChange"] as? [String: Any]) ?? [:] { changes[key] = number(value) }
        let day = (pair["txns"] as? [String: Any])?["h24"] as? [String: Any]
        let token = Token(chain: chain, address: address, pool: (pair["pairAddress"] as? String) ?? "",
                          dex: (pair["dexId"] as? String) ?? "",
                          marketCap: number(pair["marketCap"]) ?? number(pair["fdv"]),
                          liquidity: number((pair["liquidity"] as? [String: Any])?["usd"]),
                          volume: number((pair["volume"] as? [String: Any])?["h24"]),
                          buys: (day?["buys"] as? NSNumber)?.intValue, sells: (day?["sells"] as? NSNumber)?.intValue,
                          changes: changes, page: (pair["url"] as? String).flatMap(URL.init(string:)),
                          created: number(pair["pairCreatedAt"]).map { Date(timeIntervalSince1970: $0 / 1000) })
        let dayChange = changes["h24"] ?? 0
        let reference = price / (1 + dayChange / 100)
        let symbol = (base["symbol"] as? String) ?? ""
        let name = (base["name"] as? String) ?? symbol
        return Quote(id: id, name: name, ticker: symbol.isEmpty ? ticker(of: id) : "$" + symbol, currency: "USD",
                     price: price, reference: reference, points: [], at: .now, token: token, dayReference: reference)
    }

    private static func fetchTokens(_ list: [(id: String, token: (chain: String, address: String))]) async -> [String: Quote] {
        guard !list.isEmpty else { return [:] }
        var result: [String: Quote] = [:]
        let chains = Dictionary(grouping: list, by: { $0.token.chain })
        for (chain, items) in chains {
            for start in stride(from: 0, to: items.count, by: 30) {
                let chunk = items[start..<min(start + 30, items.count)]
                let addresses = chunk.map(\.token.address).joined(separator: ",")
                guard let url = URL(string: "https://api.dexscreener.com/tokens/v1/\(chain)/\(addresses)"),
                      let pairs = await get(url) as? [[String: Any]] else { continue }
                for (id, pair) in bestPairs(pairs) {
                    if let quote = quote(fromPair: pair, id: id) { result[id] = quote }
                }
            }
        }
        return result
    }

    /// A token's quote with its chart: asked again from GeckoTerminal once a minute at most.
    private func tokenQuote(id: String, base: Quote, period: Period) async -> Quote {
        var quote = base
        guard let token = base.token, !token.pool.isEmpty else { return quote }
        let cached = tokenCharts[id]
        let stale = cached == nil || cached?.period != period || Date().timeIntervalSince(cached?.at ?? .distantPast) > (period == .live ? 60 : 300)
        if stale, let points = await Self.fetchTokenChart(chain: token.chain, pool: token.pool, period: period), !points.isEmpty {
            tokenCharts[id] = (period, .now, points)
        }
        if let points = tokenCharts[id]?.points, tokenCharts[id]?.period == period {
            quote.points = points
            if period != .day, period != .live, let first = points.first?.value, first > 0 { quote.reference = first }
        }
        return quote
    }

    private static func fetchTokenChart(chain: String, pool: String, period: Period) async -> [Point]? {
        let network = chain == "ethereum" ? "eth" : chain
        let (frame, aggregate, limit) = period.gecko
        guard let url = URL(string: "https://api.geckoterminal.com/api/v2/networks/\(network)/pools/\(pool)/ohlcv/\(frame)?aggregate=\(aggregate)&limit=\(limit)&currency=usd"),
              let root = await get(url) as? [String: Any],
              let list = ((root["data"] as? [String: Any])?["attributes"] as? [String: Any])?["ohlcv_list"] as? [[Any]] else { return nil }
        return list.compactMap { row -> Point? in
            guard row.count >= 5, let time = number(row[0]), let close = number(row[4]) else { return nil }
            return Point(time: Date(timeIntervalSince1970: time), value: close)
        }
        .sorted { $0.time < $1.time }
    }

    // MARK: Search

    /// Shares, indices, funds, currencies, and crypto tokens (by name, ticker or address).
    static func search(_ text: String) async -> [Found] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        async let shares = searchStocks(query)
        async let tokens = searchTokens(query)
        let (a, b) = await (shares, tokens)
        // An address pasted: the token first.
        return query.count > 25 ? b + a : a + b
    }

    private static func searchStocks(_ query: String) async -> [Found] {
        var parts = URLComponents(string: "https://query1.finance.yahoo.com/v1/finance/search")!
        parts.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "quotesCount", value: "6"),
                            URLQueryItem(name: "newsCount", value: "0")]
        guard let url = parts.url, let root = await get(url) as? [String: Any],
              let list = root["quotes"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let symbol = item["symbol"] as? String else { return nil }
            let name = (item["shortname"] as? String) ?? (item["longname"] as? String) ?? symbol
            return Found(id: symbol, name: name, place: [symbol, item["exchDisp"] as? String].compactMap { $0 }.joined(separator: " · "))
        }
    }

    private static func searchTokens(_ query: String) async -> [Found] {
        var parts = URLComponents(string: "https://api.dexscreener.com/latest/dex/search")!
        parts.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = parts.url, let root = await get(url) as? [String: Any],
              let pairs = root["pairs"] as? [[String: Any]] else { return [] }
        return foundTokens(bestPairs(pairs).values.map { $0 }, limit: 6)
    }

    private static func foundTokens(_ pairs: [[String: Any]], limit: Int) -> [Found] {
        pairs.compactMap { pair -> (Found, Double)? in
            guard let chain = pair["chainId"] as? String,
                  let base = pair["baseToken"] as? [String: Any], let address = base["address"] as? String else { return nil }
            let id = tokenID(chain: chain, address: address)
            guard let quote = quote(fromPair: pair, id: id), let token = quote.token else { return nil }
            let place = [quote.ticker, token.isPump ? "pump.fun" : token.dex, chain.capitalized].joined(separator: " · ")
            return (Found(id: id, name: quote.name, place: place, isPump: token.isPump, marketCap: token.marketCap), token.liquidity ?? 0)
        }
        .sorted { $0.1 > $1.1 }
        .prefix(limit)
        .map(\.0)
    }

    /// The pump.fun tokens most pushed on DexScreener right now.
    static func pumpTrending() async -> [Found] {
        guard let boosts = await get(URL(string: "https://api.dexscreener.com/token-boosts/top/v1")!) as? [[String: Any]] else { return [] }
        let addresses = boosts.compactMap { item -> String? in
            guard (item["chainId"] as? String) == "solana", let address = item["tokenAddress"] as? String, address.hasSuffix("pump") else { return nil }
            return address
        }
        guard !addresses.isEmpty,
              let url = URL(string: "https://api.dexscreener.com/tokens/v1/solana/\(addresses.prefix(30).joined(separator: ","))"),
              let pairs = await get(url) as? [[String: Any]] else { return [] }
        let best = bestPairs(pairs)
        return foundTokens(addresses.compactMap { best[tokenID(chain: "solana", address: $0)] }, limit: 12)
    }

    // MARK: Writing

    func color(_ quote: Quote) -> Color { color(up: quote.isUp) }

    func color(up: Bool) -> Color {
        switch saved.tint {
        case .colors: return up ? Color(hex: "#30D158") : Color(hex: "#FF453A")
        case .mono:   return up ? Color(hex: "#F5F6F8") : Color(hex: "#8E939C")
        }
    }

    /// Tiny token prices keep four meaningful digits (0,00001234).
    static func amount(_ value: Double) -> String {
        let size = abs(value)
        if size == 0 { return "0" }
        if size < 0.01 { return value.formatted(.number.precision(.significantDigits(2...4))) }
        return value.formatted(.number.precision(.fractionLength(size < 10 ? 3 : 2)))
    }

    static func price(_ quote: Quote) -> String {
        let sign = currencySign(quote.currency)
        return sign.isEmpty ? amount(quote.price) : "\(amount(quote.price)) \(sign)"
    }

    /// 1,09 Md $, 6,4 k $.
    static func compact(_ value: Double?, dollars: Bool = true) -> String {
        guard let value else { return "—" }
        let text = value.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
        return dollars ? "\(text) $" : text
    }

    static func percent(_ value: Double) -> String {
        (value >= 0 ? "+" : "−") + abs(value).formatted(.number.precision(.fractionLength(abs(value) >= 1000 ? 0 : 2))) + " %"
    }

    func changeText(_ quote: Quote) -> String? {
        let percent = Self.percent(quote.changePercent)
        let value = (quote.isUp ? "+" : "−") + Self.amount(abs(quote.change))
        switch saved.changeStyle {
        case .percent: return percent
        case .value:   return value
        case .both:    return "\(value)  \(percent)"
        case .none:    return nil
        }
    }

    private static func currencySign(_ code: String) -> String {
        switch code {
        case "EUR": return "€"
        case "USD": return "$"
        case "GBP": return "£"
        case "GBp": return "p"
        case "JPY": return "¥"
        case "":    return ""
        default:    return code
        }
    }

    static func open(_ url: URL?) {
        guard let url else { return }
        NSWorkspace.shared.open(url)
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
