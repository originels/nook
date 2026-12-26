import SwiftUI

// MARK: - The Hub's Bourse page: the closed notch, alerts, portfolio, token checks and converter

/// Which price the closed notch shows on its right.
struct HubNotchTickerRows: View {
    @ObservedObject private var watch = StockWatch.shared

    var body: some View {
        HubRow(title: tr("Dans l’encoche fermée"), detail: tr("Un prix à droite de l’encoche fermée, à la place de l’usage IA ou de la musique. Il clignote quand il bouge.")) {
            Picker(tr("Dans l’encoche fermée"), selection: Binding(get: { watch.notchTicker ?? "" },
                                                                   set: { watch.notchTicker = $0.isEmpty ? nil : $0 })) {
                Text(tr("Rien")).tag("")
                if !watch.positions.isEmpty { Text(tr("Mon portefeuille")).tag(StockWatch.portfolioID) }
                ForEach(watch.symbols, id: \.self) { Text(watch.name(of: $0)).tag($0) }
            }
            .pickerStyle(.menu).labelsHidden().frame(width: 180)
        }
        if watch.notchTicker != nil {
            HubDivider()
            HubRow(title: tr("Ce qu’elle écrit"), detail: tr("Le prix, ou la variation de la période.")) {
                Picker(tr("Ce qu’elle écrit"), selection: Binding(get: { watch.notchShowsChange }, set: { watch.notchShowsChange = $0 })) {
                    Text(tr("Prix")).tag(false)
                    Text(tr("Variation")).tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 180)
            }
        }
    }
}

/// "Tell me when…": the list, and a line to add one.
struct HubPriceAlerts: View {
    @ObservedObject private var watch = StockWatch.shared
    @State private var symbol = ""
    @State private var kind = PriceAlert.Kind.above
    @State private var value = ""
    @State private var window = PriceAlert.Window.minutes5
    @State private var repeats = false
    @State private var sound = true

    var body: some View {
        HubCard {
            if watch.alerts.isEmpty {
                Text(tr("Aucune alerte. L’encoche s’ouvre avec une animation quand un prix franchit ta limite."))
                    .font(.system(size: 12)).foregroundColor(HubTheme.secondary)
            }
            ForEach(watch.alerts) { alert in
                HStack(spacing: 10) {
                    Image(systemName: alert.kind == .above || alert.kind == .rise ? "arrow.up.right" : "arrow.down.right")
                        .font(.system(size: 11, weight: .bold)).foregroundColor(HubTheme.secondary).frame(width: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(watch.name(of: alert.symbol)).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                        Text(watch.describe(alert) + (alert.repeats ? " · " + tr("à chaque fois") : ""))
                            .font(.system(size: 11)).foregroundColor(HubTheme.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    HubIconButton(symbol: alert.sound ? "speaker.wave.2" : "speaker.slash", help: tr("Son")) {
                        update(alert) { $0.sound.toggle() }
                    }
                    HubIconButton(symbol: "trash", help: tr("Supprimer")) { watch.alerts.removeAll { $0.id == alert.id } }
                }
            }
            if !watch.symbols.isEmpty {
                HubDivider()
                HStack(spacing: 8) {
                    Picker("", selection: $symbol) {
                        ForEach(watch.symbols, id: \.self) { Text(watch.name(of: $0)).tag($0) }
                    }
                    .labelsHidden().frame(width: 150)
                    Picker("", selection: $kind) {
                        ForEach(PriceAlert.Kind.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().frame(width: 150)
                    TextField(kind.isMove ? "10" : placeholder, text: $value)
                        .textFieldStyle(.roundedBorder).frame(width: 90)
                    Text(kind.isMove ? "%" : currencySign).font(.system(size: 12)).foregroundColor(HubTheme.secondary)
                    if kind.isMove {
                        Picker("", selection: $window) {
                            ForEach(PriceAlert.Window.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden().frame(width: 130)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 14) {
                    Toggle(tr("À chaque fois"), isOn: $repeats).toggleStyle(.checkbox)
                    Toggle(tr("Avec un son"), isOn: $sound).toggleStyle(.checkbox)
                    Spacer()
                    Button(tr("Ajouter l’alerte")) { addAlert() }
                        .buttonStyle(HubButtonStyle(primary: true))
                        .disabled(StockWatch.parse(value) == nil)
                }
                .font(.system(size: 12))
            }
        }
        .onAppear { if symbol.isEmpty || !watch.symbols.contains(symbol) { symbol = watch.symbols.first ?? "" } }
    }

    private var currencySign: String {
        let code = watch.quotes[symbol]?.currency ?? ""
        return code == "EUR" ? "€" : code == "USD" ? "$" : code
    }

    private var placeholder: String {
        watch.quotes[symbol].map { StockWatch.amount($0.price) } ?? ""
    }

    private func update(_ alert: PriceAlert, _ change: (inout PriceAlert) -> Void) {
        var list = watch.alerts
        guard let index = list.firstIndex(where: { $0.id == alert.id }) else { return }
        change(&list[index])
        watch.alerts = list
    }

    private func addAlert() {
        guard !symbol.isEmpty, let number = StockWatch.parse(value) else { return }
        watch.alerts.append(PriceAlert(symbol: symbol, kind: kind, value: abs(number), window: window, repeats: repeats, sound: sound))
        value = ""
    }
}

/// What the user owns: the total, each line, and a line to add one.
struct HubPortfolio: View {
    @ObservedObject private var watch = StockWatch.shared
    @State private var symbol = ""
    @State private var amount = ""
    @State private var cost = ""

    var body: some View {
        HubCard {
            if let sum = watch.summary {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tr("Valeur")).font(.system(size: 11)).foregroundColor(HubTheme.secondary)
                        Text(StockWatch.money(sum.value, sum.currency)).font(.system(size: 20, weight: .semibold).monospacedDigit())
                    }
                    figure(tr("Aujourd’hui"), sum.day, sum.dayPercent, sum.currency)
                    if let gain = sum.gain, let percent = sum.gainPercent {
                        figure(tr("Depuis l’achat"), gain, percent, sum.currency)
                    }
                    Spacer()
                    Picker("", selection: Binding(get: { watch.homeCurrency }, set: { watch.homeCurrency = $0 })) {
                        ForEach(StockWatch.currencies, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().frame(width: 80)
                }
                HubDivider()
            } else if watch.positions.isEmpty {
                Text(tr("Note ce que tu possèdes et à quel prix : Nook calcule la valeur et ton gain en direct. Rien n’est envoyé nulle part."))
                    .font(.system(size: 12)).foregroundColor(HubTheme.secondary)
            }
            ForEach(watch.positions) { position in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(watch.name(of: position.symbol)).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                        Text(line(position)).font(.system(size: 11).monospacedDigit()).foregroundColor(HubTheme.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if let quote = watch.quotes[position.symbol] {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(StockWatch.money(quote.price * position.amount, quote.currency)).font(.system(size: 12).monospacedDigit())
                            if let paid = position.cost, paid > 0 {
                                let percent = (quote.price - paid) / paid * 100
                                Text(StockWatch.percent(percent)).font(.system(size: 11).monospacedDigit()).foregroundColor(watch.color(up: percent >= 0))
                            }
                        }
                    }
                    HubIconButton(symbol: "trash", help: tr("Supprimer")) { watch.positions.removeAll { $0.id == position.id } }
                }
            }
            if !watch.symbols.isEmpty {
                HubDivider()
                HStack(spacing: 8) {
                    Picker("", selection: $symbol) {
                        ForEach(watch.symbols, id: \.self) { Text(watch.name(of: $0)).tag($0) }
                    }
                    .labelsHidden().frame(width: 160)
                    TextField(tr("Quantité"), text: $amount).textFieldStyle(.roundedBorder).frame(width: 100)
                    TextField(tr("Prix d’achat (facultatif)"), text: $cost).textFieldStyle(.roundedBorder).frame(width: 170)
                    Spacer(minLength: 0)
                    Button(tr("Ajouter")) { addPosition() }
                        .buttonStyle(HubButtonStyle(primary: true))
                        .disabled(StockWatch.parse(amount) == nil)
                }
                Text(tr("Le prix d’achat est celui d’une unité, dans la monnaie de l’action. Pour une action que tu ne suis pas encore, cherche-la d’abord plus haut."))
                    .font(.system(size: 11)).foregroundColor(HubTheme.muted)
            }
        }
        .onAppear { if symbol.isEmpty || !watch.symbols.contains(symbol) { symbol = watch.symbols.first ?? "" } }
    }

    private func figure(_ title: String, _ value: Double, _ percent: Double, _ currency: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11)).foregroundColor(HubTheme.secondary)
            Text("\(value >= 0 ? "+" : "−")\(StockWatch.money(abs(value), currency))  \(StockWatch.percent(percent))")
                .font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundColor(watch.color(up: value >= 0))
        }
    }

    private func line(_ position: Position) -> String {
        let count = position.amount.formatted(.number.precision(.fractionLength(0...8)))
        guard let paid = position.cost else { return count }
        return tr("%1$@ à %2$@", count, StockWatch.money(paid, watch.quotes[position.symbol]?.currency ?? ""))
    }

    private func addPosition() {
        guard !symbol.isEmpty, let count = StockWatch.parse(amount), count > 0 else { return }
        watch.positions.append(Position(symbol: symbol, amount: count, cost: StockWatch.parse(cost)))
        amount = ""
        cost = ""
    }
}

/// What a token's contract allows, for each token followed.
struct HubTokenSafety: View {
    @ObservedObject private var watch = StockWatch.shared
    @State private var open: String?

    private var tokens: [String] { watch.symbols.filter { StockWatch.token($0) != nil } }

    var body: some View {
        HubCard {
            if tokens.isEmpty {
                Text(tr("Ajoute un jeton crypto plus haut pour vérifier son contrat."))
                    .font(.system(size: 12)).foregroundColor(HubTheme.secondary)
            }
            ForEach(Array(tokens.enumerated()), id: \.element) { index, id in
                if index > 0 { HubDivider() }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        Text(watch.name(of: id)).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                        SafetyBadge(id: id)
                        Spacer(minLength: 8)
                        if let safety = watch.safety[id] {
                            if let holders = safety.holders {
                                Text(tr("%1$@ détenteurs", StockWatch.compact(Double(holders), dollars: false)))
                                    .font(.system(size: 11).monospacedDigit()).foregroundColor(HubTheme.secondary)
                            }
                            Button(open == id ? tr("Masquer") : tr("Détails")) { open = open == id ? nil : id }
                                .buttonStyle(HubButtonStyle())
                        }
                    }
                    if open == id, let safety = watch.safety[id] {
                        ForEach(safety.checks) { check in
                            HStack(spacing: 8) {
                                Image(systemName: check.ok == nil ? "info.circle" : check.ok! ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .font(.system(size: 11))
                                    .foregroundColor(check.ok == nil ? HubTheme.secondary : check.ok! ? Color(hex: "#30D158") : Color(hex: "#FF9F0A"))
                                    .frame(width: 16)
                                Text(check.title).font(.system(size: 12))
                                Spacer(minLength: 8)
                                Text(check.detail).font(.system(size: 11.5).monospacedDigit()).foregroundColor(HubTheme.secondary)
                            }
                        }
                        Text(tr("D’après %1$@. Un risque faible ne garantit rien : vérifie toujours avant d’acheter.", safety.source))
                            .font(.system(size: 11)).foregroundColor(HubTheme.muted)
                    }
                }
            }
        }
    }
}

/// An amount of a crypto, a share or a currency, in another one.
struct HubConverter: View {
    @ObservedObject private var watch = StockWatch.shared
    @State private var amount = "1"
    @State private var from = ""
    @State private var to = "cur:EUR"

    private var choices: [(id: String, name: String)] {
        watch.symbols.map { ($0, watch.name(of: $0)) } + StockWatch.currencies.map { ("cur:\($0)", $0) }
    }

    var body: some View {
        HubCard {
            HStack(spacing: 8) {
                TextField("1", text: $amount).textFieldStyle(.roundedBorder).frame(width: 110)
                picker($from)
                Button { swap(&from, &to) } label: { Image(systemName: "arrow.left.arrow.right") }
                    .buttonStyle(HubButtonStyle())
                    .help(tr("Inverser"))
                picker($to)
                Spacer(minLength: 0)
            }
            HStack(alignment: .firstTextBaseline) {
                if let number = StockWatch.parse(amount), let result = watch.convert(number, from: from, to: to) {
                    Text("\(StockWatch.amount(number)) \(label(from)) =")
                        .font(.system(size: 12)).foregroundColor(HubTheme.secondary)
                    Text("\(StockWatch.amount(result)) \(label(to))")
                        .font(.system(size: 20, weight: .semibold).monospacedDigit())
                        .textSelection(.enabled)
                } else {
                    Text(tr("Les prix arrivent…")).font(.system(size: 12)).foregroundColor(HubTheme.secondary)
                }
            }
        }
        .onAppear { if from.isEmpty { from = watch.symbols.first ?? "cur:USD" } }
    }

    private func picker(_ selection: Binding<String>) -> some View {
        Picker("", selection: selection) {
            ForEach(choices, id: \.id) { Text($0.name).tag($0.id) }
        }
        .labelsHidden().frame(width: 170)
    }

    private func label(_ id: String) -> String {
        if id.hasPrefix("cur:") { return String(id.dropFirst(4)) }
        return NotchTickerView.short(watch.quotes[id]?.ticker ?? StockWatch.ticker(of: id))
    }
}

extension StockWatch {
    /// "1 234,5", "1234.5" or "0,00012" typed by the user.
    static func parse(_ text: String) -> Double? {
        let cleaned = text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{202F}", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: "").replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty, let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }
}
