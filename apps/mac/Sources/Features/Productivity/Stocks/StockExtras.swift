import Foundation
import SwiftUI

// MARK: - Price alerts, the portfolio, the converter and the token checks
// All of it reads prices: nothing here buys, sells or advises.

/// "Tell me when Bitcoin passes 50 000 €" or "when this token gains 20 % in 5 minutes".
struct PriceAlert: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case above, below, rise, fall
        var id: String { rawValue }
        var title: String {
            switch self {
            case .above: return tr("Passe au-dessus de")
            case .below: return tr("Passe sous")
            case .rise:  return tr("Monte de")
            case .fall:  return tr("Baisse de")
            }
        }
        var isMove: Bool { self == .rise || self == .fall }
    }

    enum Window: String, Codable, CaseIterable, Identifiable {
        case minutes5, hour, day
        var id: String { rawValue }
        var title: String {
            switch self {
            case .minutes5: return tr("en 5 min")
            case .hour:     return tr("en 1 h")
            case .day:      return tr("sur la journée")
            }
        }
        var seconds: TimeInterval { self == .minutes5 ? 300 : self == .hour ? 3600 : 86_400 }
        fileprivate var dexKey: String { self == .minutes5 ? "m5" : self == .hour ? "h1" : "h24" }
    }

    var id = UUID()
    var symbol: String
    var kind: Kind
    /// A price for above and below, a percentage for rise and fall.
    var value: Double
    var window: Window
    /// Kept after it rings, to ring again the next time.
    var repeats: Bool
    var sound: Bool
}

/// What the user owns of one share or token, and what they paid.
struct Position: Codable, Identifiable, Equatable {
    var id = UUID()
    var symbol: String
    var amount: Double
    /// The price paid for one, in the share's currency. Unknown: no gain shown.
    var cost: Double?
}

/// What a token's contract allows, from RugCheck (Solana) or GoPlus (the other chains).
struct Safety: Equatable {
    enum Level: Int { case low, medium, high }
    struct Check: Equatable, Identifiable {
        var id: String { title }
        var title: String
        /// True: fine, false: a risk, nil: only to know.
        var ok: Bool?
        var detail: String = ""
    }
    var level: Level
    var checks: [Check]
    var holders: Int?
    var source: String
    var at: Date

    var title: String {
        switch level {
        case .low:    return tr("Risque faible")
        case .medium: return tr("Risque moyen")
        case .high:   return tr("Risque élevé")
        }
    }
    var color: Color {
        switch level {
        case .low:    return Color(hex: "#30D158")
        case .medium: return Color(hex: "#FF9F0A")
        case .high:   return Color(hex: "#FF453A")
        }
    }
}

extension StockWatch {
    static let portfolioID = "portfolio"
    /// The currencies the portfolio and the converter know.
    static let currencies = ["EUR", "USD", "GBP", "CHF", "JPY", "CAD"]

    // MARK: Exchange rates

    /// One unit of each currency in dollars, from Yahoo's "USDEUR=X" and the like.
    static func fetchRates() async -> [String: Double]? {
        let codes = currencies.filter { $0 != "USD" }
        var parts = URLComponents(string: "https://query1.finance.yahoo.com/v7/finance/spark")!
        parts.queryItems = [URLQueryItem(name: "symbols", value: codes.map { "USD\($0)=X" }.joined(separator: ",")),
                            URLQueryItem(name: "range", value: "1d"), URLQueryItem(name: "interval", value: "1d")]
        guard let url = parts.url, let root = await get(url) as? [String: Any],
              let list = (root["spark"] as? [String: Any])?["result"] as? [[String: Any]] else { return nil }
        var rates: [String: Double] = ["USD": 1]
        for item in list {
            guard let symbol = item["symbol"] as? String, symbol.hasPrefix("USD"),
                  let meta = (item["response"] as? [[String: Any]])?.first?["meta"] as? [String: Any],
                  let perDollar = number(meta["regularMarketPrice"]), perDollar > 0 else { continue }
            rates[String(symbol.dropFirst(3).prefix(3))] = 1 / perDollar
        }
        return rates.count > 1 ? rates : nil
    }

    /// What one unit of a currency is worth in dollars ("GBp" is the penny).
    func dollars(per currency: String) -> Double? {
        if currency == "GBp" { return usd["GBP"].map { $0 / 100 } }
        return usd[currency.isEmpty ? "USD" : currency]
    }

    /// A share's or a token's price in dollars, or a currency's (`cur:EUR`).
    func dollarValue(of id: String) -> Double? {
        if id.hasPrefix("cur:") { return dollars(per: String(id.dropFirst(4))) }
        guard let quote = quotes[id], let rate = dollars(per: quote.currency) else { return nil }
        return quote.price * rate
    }

    func convert(_ amount: Double, from: String, to: String) -> Double? {
        guard let a = dollarValue(of: from), let b = dollarValue(of: to), b > 0 else { return nil }
        return amount * a / b
    }

    /// "1 234,56 €".
    static func money(_ value: Double, _ currency: String) -> String {
        let sign = currency == "EUR" ? "€" : currency == "USD" ? "$" : currency == "GBP" ? "£" : currency == "JPY" ? "¥" : currency
        return "\(amount(value)) \(sign)"
    }

    // MARK: Portfolio

    struct Summary: Equatable {
        var value: Double
        /// Since bought, when every price paid is known.
        var gain: Double?
        var gainPercent: Double?
        var day: Double
        var dayPercent: Double
        var currency: String
    }

    func addPosition(_ found: Found, amount: Double, cost: Double?) {
        add(found)
        let id = Self.token(found.id) == nil ? found.id.uppercased() : found.id
        positions.append(Position(symbol: id, amount: amount, cost: cost))
    }

    /// The whole portfolio in the chosen currency, once the prices are in.
    var summary: Summary? {
        let list = positions
        guard !list.isEmpty, let home = dollars(per: homeCurrency) else { return nil }
        var value = 0.0, paid = 0.0, before = 0.0
        var allPaid = true, any = false
        for position in list {
            guard let quote = quotes[position.symbol], let rate = dollars(per: quote.currency) else { continue }
            any = true
            let factor = position.amount * rate / home
            value += quote.price * factor
            before += (quote.dayReference ?? quote.price) * factor
            if let cost = position.cost { paid += cost * factor } else { allPaid = false }
        }
        guard any else { return nil }
        let gain = allPaid && paid > 0 ? value - paid : nil
        return Summary(value: value, gain: gain, gainPercent: gain.map { $0 / paid * 100 },
                       day: value - before, dayPercent: before > 0 ? (value - before) / before * 100 : 0, currency: homeCurrency)
    }

    // MARK: Alerts

    /// How much a price moved over a while, in percent.
    func move(of id: String, over window: PriceAlert.Window) -> Double? {
        guard let quote = quotes[id] else { return nil }
        if let token = quote.token, let change = token.changes[window.dexKey] { return change }
        if window == .day {
            guard let reference = quote.dayReference, reference > 0 else { return nil }
            return (quote.price - reference) / reference * 100
        }
        // Shares: the prices seen since watching started.
        let history = (live[id] ?? []) + quote.points
        let target = Date().addingTimeInterval(-window.seconds)
        guard let old = history.filter({ $0.time <= target.addingTimeInterval(window.seconds * 0.2) })
            .max(by: { $0.time < $1.time }), old.value > 0 else { return nil }
        return (quote.price - old.value) / old.value * 100
    }

    private func isMet(_ alert: PriceAlert) -> Bool? {
        guard let quote = quotes[alert.symbol] else { return nil }
        switch alert.kind {
        case .above: return quote.price >= alert.value
        case .below: return quote.price <= alert.value
        case .rise:  return move(of: alert.symbol, over: alert.window).map { $0 >= alert.value }
        case .fall:  return move(of: alert.symbol, over: alert.window).map { $0 <= -alert.value }
        }
    }

    /// Rings each alert whose condition has just become true.
    func checkAlerts() {
        var list = alerts
        var changed = false
        for alert in list {
            guard let met = isMet(alert) else { continue }
            let was = alertWasMet[alert.id]
            alertWasMet[alert.id] = met
            // The first look only learns where the price stands; then it rings when the line is crossed.
            guard met, was == false else { continue }
            if let last = alertFiredAt[alert.id], Date().timeIntervalSince(last) < 600 { continue }
            alertFiredAt[alert.id] = .now
            ring(alert)
            if !alert.repeats { list.removeAll { $0.id == alert.id }; changed = true }
        }
        if changed { alerts = list }
    }

    func describe(_ alert: PriceAlert) -> String {
        let currency = quotes[alert.symbol]?.currency ?? ""
        switch alert.kind {
        case .above, .below:
            return "\(alert.kind.title) \(Self.money(alert.value, currency))"
        case .rise, .fall:
            return "\(alert.kind.title) \(alert.value.formatted(.number.precision(.fractionLength(0...1)))) % \(alert.window.title)"
        }
    }

    private func ring(_ alert: PriceAlert) {
        guard let quote = quotes[alert.symbol] else { return }
        let name = quote.name
        let title: String
        switch alert.kind {
        case .above: title = tr("%1$@ a passé %2$@", name, Self.money(alert.value, quote.currency))
        case .below: title = tr("%1$@ est passé sous %2$@", name, Self.money(alert.value, quote.currency))
        case .rise, .fall:
            let moved = move(of: alert.symbol, over: alert.window) ?? 0
            title = "\(name) : \(Self.percent(moved)) \(alert.window.title)"
        }
        let up = alert.kind == .above || alert.kind == .rise
        if alert.sound { SoundEngine.shared.play(up ? "proud" : "rate") }
        AgentAlerts.shared.announce(icon: up ? "arrow.up.right.circle.fill" : "arrow.down.right.circle.fill",
                                    title: title, detail: tr("Prix : %1$@", Self.price(quote)), provider: nil) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                NotificationCenter.default.post(name: .hookExpand, object: IslandView.stocks)
            }
        }
    }

    // MARK: Token checks

    /// Checks a token's contract, at most every ten minutes.
    func checkSafety(_ id: String, force: Bool = false) async {
        guard let token = Self.token(id) else { return }
        if !force, let old = safety[id], Date().timeIntervalSince(old.at) < 600 { return }
        let result = token.chain == "solana" ? await Self.rugCheck(token.address) : await Self.goPlus(chain: token.chain, address: token.address)
        if let result { safety[id] = result }
    }

    private static func percentText(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(value < 10 ? 1 : 0))) + " %"
    }

    private static func rugCheck(_ mint: String) async -> Safety? {
        guard let url = URL(string: "https://api.rugcheck.xyz/v1/tokens/\(mint)/report"),
              let report = await get(url) as? [String: Any] else { return nil }
        var checks: [Safety.Check] = []
        var level = Safety.Level.low
        func raise(_ to: Safety.Level) { if to.rawValue > level.rawValue { level = to } }

        if (report["rugged"] as? Bool) == true {
            checks.append(.init(title: tr("Signalé comme arnaque (rug pull)"), ok: false)); raise(.high)
        }
        let canMint = !(report["mintAuthority"] is NSNull) && report["mintAuthority"] != nil
        checks.append(.init(title: canMint ? tr("Le créateur peut encore créer des jetons") : tr("Plus personne ne peut créer de jetons"), ok: !canMint))
        if canMint { raise(.high) }
        let canFreeze = !(report["freezeAuthority"] is NSNull) && report["freezeAuthority"] != nil
        checks.append(.init(title: canFreeze ? tr("Le créateur peut bloquer des portefeuilles") : tr("Personne ne peut bloquer les ventes"), ok: !canFreeze))
        if canFreeze { raise(.high) }

        // The biggest holders, leaving out the exchanges' own pools.
        let known = (report["knownAccounts"] as? [String: Any]) ?? [:]
        let holders = ((report["topHolders"] as? [[String: Any]]) ?? []).filter { holder in
            known[(holder["owner"] as? String) ?? ""] == nil && known[(holder["address"] as? String) ?? ""] == nil
        }
        let top = holders.prefix(10).compactMap { number($0["pct"]) }.reduce(0, +)
        if !holders.isEmpty {
            checks.append(.init(title: tr("Les 10 plus gros portefeuilles"), ok: top < 30, detail: percentText(top)))
            if top >= 30 { raise(.medium) }
        }
        let locked = ((report["markets"] as? [[String: Any]]) ?? []).compactMap { number(($0["lp"] as? [String: Any])?["lpLockedPct"]) }.max()
        if let locked {
            checks.append(.init(title: tr("Liquidité verrouillée"), ok: locked >= 90, detail: percentText(locked)))
            if locked < 50 { raise(.medium) }
        }
        if let insiders = number(report["graphInsidersDetected"]), insiders > 0 {
            checks.append(.init(title: tr("Portefeuilles liés entre eux"), ok: nil, detail: "\(Int(insiders))"))
        }
        if let fee = number((report["transferFee"] as? [String: Any])?["pct"]), fee > 0 {
            checks.append(.init(title: tr("Frais à chaque transfert"), ok: false, detail: percentText(fee))); raise(.medium)
        }
        for risk in (report["risks"] as? [[String: Any]]) ?? [] {
            guard let name = risk["name"] as? String else { continue }
            let danger = (risk["level"] as? String) == "danger"
            checks.append(.init(title: name, ok: false, detail: (risk["value"] as? String) ?? ""))
            raise(danger ? .high : .medium)
        }
        return Safety(level: level, checks: checks, holders: (report["totalHolders"] as? NSNumber)?.intValue, source: "RugCheck", at: .now)
    }

    private static let goPlusChains = ["ethereum": "1", "bsc": "56", "base": "8453", "arbitrum": "42161", "polygon": "137",
                                       "avalanche": "43114", "optimism": "10", "linea": "59144", "blast": "81457"]

    private static func goPlus(chain: String, address: String) async -> Safety? {
        guard let code = goPlusChains[chain],
              let url = URL(string: "https://api.gopluslabs.io/api/v1/token_security/\(code)?contract_addresses=\(address)"),
              let root = await get(url) as? [String: Any],
              let result = (root["result"] as? [String: Any])?.values.first as? [String: Any] else { return nil }
        var checks: [Safety.Check] = []
        var level = Safety.Level.low
        func raise(_ to: Safety.Level) { if to.rawValue > level.rawValue { level = to } }
        func flag(_ key: String) -> Bool? { (result[key] as? String).map { $0 == "1" } }
        func bad(_ key: String, _ yes: String, _ no: String, _ risk: Safety.Level) {
            guard let on = flag(key) else { return }
            checks.append(.init(title: on ? yes : no, ok: !on))
            if on { raise(risk) }
        }
        bad("is_honeypot", tr("Impossible de revendre (honeypot)"), tr("Peut être revendu"), .high)
        bad("cannot_sell_all", tr("Ne peut pas tout revendre"), tr("Peut tout revendre"), .high)
        bad("is_mintable", tr("Le créateur peut encore créer des jetons"), tr("Plus personne ne peut créer de jetons"), .high)
        bad("can_take_back_ownership", tr("Le créateur peut reprendre le contrôle"), tr("Le contrôle ne peut pas être repris"), .high)
        bad("hidden_owner", tr("Propriétaire caché"), tr("Pas de propriétaire caché"), .high)
        bad("transfer_pausable", tr("Les échanges peuvent être mis en pause"), tr("Les échanges ne peuvent pas être bloqués"), .medium)
        bad("is_blacklisted", tr("Liste noire de portefeuilles"), tr("Pas de liste noire"), .medium)
        if let open = flag("is_open_source") {
            checks.append(.init(title: open ? tr("Code du contrat public") : tr("Code du contrat caché"), ok: open))
            if !open { raise(.medium) }
        }
        for (key, title) in [("buy_tax", tr("Taxe à l’achat")), ("sell_tax", tr("Taxe à la vente"))] {
            guard let tax = number(result[key]) else { continue }
            checks.append(.init(title: title, ok: tax <= 0.05, detail: percentText(tax * 100)))
            if tax > 0.10 { raise(.high) } else if tax > 0.05 { raise(.medium) }
        }
        let holders = ((result["holders"] as? [[String: Any]]) ?? []).filter { ($0["is_contract"] as? NSNumber)?.intValue != 1 && ($0["is_locked"] as? NSNumber)?.intValue != 1 }
        if !holders.isEmpty {
            let top = holders.prefix(10).compactMap { number($0["percent"]) }.reduce(0, +) * 100
            checks.append(.init(title: tr("Les 10 plus gros portefeuilles"), ok: top < 30, detail: percentText(top)))
            if top >= 30 { raise(.medium) }
        }
        let lp = ((result["lp_holders"] as? [[String: Any]]) ?? []).filter { ($0["is_locked"] as? NSNumber)?.intValue == 1 }
            .compactMap { number($0["percent"]) }.reduce(0, +) * 100
        if result["lp_holders"] != nil {
            checks.append(.init(title: tr("Liquidité verrouillée"), ok: lp >= 90, detail: percentText(lp)))
        }
        return Safety(level: level, checks: checks, holders: number(result["holder_count"]).map { Int($0) }, source: "GoPlus", at: .now)
    }
}
