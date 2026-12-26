import SwiftUI

/// The shares, indices and cryptos followed by the notch's Bourse page and its card on Home, and how they look.
struct HubStocksPage: View {
    @ObservedObject private var watch = StockWatch.shared
    @ObservedObject private var layout = NotchLayout.shared
    @State private var query = ""
    @State private var found: [StockWatch.Found] = []
    @State private var searching = false
    @State private var search: Task<Void, Never>?
    @State private var trending: [StockWatch.Found] = []
    @State private var loadingTrending = false

    var body: some View {
        HubPageScaffold(title: tr("Bourse"), subtitle: tr("Suis le cours de tes actions dans l’encoche.")) {
            Button(tr("Réinitialiser")) { watch.resetChoices() }.buttonStyle(HubButtonStyle())
        } content: {
            HubLabel(tr("Dans l’encoche"))
            HubCard {
                HubRow(title: tr("Page Bourse"), detail: tr("Une page de l’encoche ouverte, avec un graphique par action.")) {
                    Toggle("", isOn: Binding(get: { !layout.hiddenTabs.contains(.stocks) },
                                             set: { on in if on { layout.hiddenTabs.remove(.stocks) } else { layout.hiddenTabs.insert(.stocks) } }))
                        .toggleStyle(.switch).labelsHidden()
                }
                HubDivider()
                HubRow(title: tr("Carte sur l’accueil"), detail: homeDetail) {
                    if onHome {
                        Button(tr("Retirer")) { removeFromHome() }.buttonStyle(HubButtonStyle())
                    } else {
                        Button(tr("Ajouter")) { addToHome() }.buttonStyle(HubButtonStyle(primary: true))
                    }
                }
                HubDivider()
                HubNotchTickerRows()
            }

            HubLabel(tr("Tes actions"))
            HubCard {
                HStack(spacing: 8) {
                    TextField(tr("Chercher une action, un indice, une crypto… (Apple, CAC 40, Bitcoin)"), text: $query)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: query) { find() }
                    if searching { ProgressView().controlSize(.small) }
                }
                ForEach(found) { item in foundRow(item) }
                if !found.isEmpty || !watch.symbols.isEmpty { HubDivider() }
                if watch.symbols.isEmpty {
                    Text(tr("Aucune action suivie pour l’instant.")).font(.system(size: 12)).foregroundColor(HubTheme.secondary)
                }
                ForEach(Array(watch.symbols.enumerated()), id: \.element) { index, symbol in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 5) {
                                Text(watch.name(of: symbol)).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                                if watch.quotes[symbol]?.token?.isPump == true { PumpBadge() }
                            }
                            Text(watch.quotes[symbol]?.ticker ?? StockWatch.ticker(of: symbol)).font(.system(size: 11).monospaced()).foregroundColor(HubTheme.secondary)
                        }
                        Spacer(minLength: 8)
                        if let quote = watch.quotes[symbol] {
                            Text(StockWatch.price(quote)).font(.system(size: 12).monospacedDigit()).foregroundColor(HubTheme.body)
                        }
                        HubIconButton(symbol: "chevron.up", help: tr("Monter")) { watch.move(symbol, by: -1) }
                            .disabled(index == 0).opacity(index == 0 ? 0.3 : 1)
                        HubIconButton(symbol: "chevron.down", help: tr("Descendre")) { watch.move(symbol, by: 1) }
                            .disabled(index == watch.symbols.count - 1).opacity(index == watch.symbols.count - 1 ? 0.3 : 1)
                        HubIconButton(symbol: "trash", help: tr("Ne plus suivre")) { watch.remove(symbol) }
                    }
                }
                Text(tr("Les premières de la liste vont sur la carte de l’accueil. Colle l’adresse d’un jeton pour le trouver à coup sûr."))
                    .font(.system(size: 11)).foregroundColor(HubTheme.muted)
            }

            HubLabel(tr("Alertes de prix"))
            HubPriceAlerts()

            HubLabel(tr("Mon portefeuille"))
            HubPortfolio()

            HubLabel(tr("Contrôle de sécurité des jetons"))
            HubTokenSafety()

            HubLabel(tr("Convertisseur"))
            HubConverter()

            HubLabel(tr("En vogue sur pump.fun"))
            HubCard {
                HubRow(title: tr("Les jetons pump.fun les plus mis en avant"), detail: tr("D’après DexScreener, en ce moment. Ce n’est pas un conseil : ces jetons peuvent perdre toute leur valeur très vite.")) {
                    Button(trending.isEmpty ? tr("Afficher") : tr("Actualiser")) { loadTrending() }
                        .buttonStyle(HubButtonStyle())
                        .disabled(loadingTrending)
                }
                if loadingTrending { ProgressView().controlSize(.small) }
                ForEach(trending) { item in foundRow(item) }
            }

            HubLabel(tr("Affichage"))
            HubCard {
                HubRow(title: tr("Période"), detail: tr("La durée du graphique, et la variation depuis son début. En direct, la courbe défile en continu.")) {
                    Picker(tr("Période"), selection: Binding(get: { watch.period }, set: { watch.period = $0 })) {
                        ForEach(StockWatch.Period.allCases) { Text($0.short).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 340)
                }
                HubDivider()
                HubRow(title: tr("Variation"), detail: tr("Ce qui est écrit à côté du prix.")) {
                    Picker(tr("Variation"), selection: Binding(get: { watch.changeStyle }, set: { watch.changeStyle = $0 })) {
                        ForEach(StockWatch.ChangeStyle.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 280)
                }
                HubDivider()
                HubRow(title: tr("Couleurs"), detail: tr("Hausse et baisse en couleur, ou en blanc et gris.")) {
                    Picker(tr("Couleurs"), selection: Binding(get: { watch.tint }, set: { watch.tint = $0 })) {
                        ForEach(StockWatch.Tint.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 220)
                }
                HubDivider()
                HubRow(title: tr("Actualiser"), detail: tr("Seulement quand la page ou la carte est à l’écran. Les cryptos bougent en direct, les actions selon leur Bourse.")) {
                    Picker(tr("Actualiser"), selection: Binding(get: { watch.seconds }, set: { watch.seconds = $0 })) {
                        ForEach(StockWatch.secondChoices, id: \.self) { value in
                            Text(value < 60 ? tr("%1$@ s", "\(value)") : tr("%1$@ min", "\(value / 60)")).tag(value)
                        }
                    }
                    .pickerStyle(.menu).labelsHidden().frame(width: 110)
                }
            }

            HubLabel(tr("Carte de l’accueil"))
            HubCard {
                HubRow(title: tr("Nombre de lignes"), detail: tr("Combien d’actions la carte montre.")) {
                    Picker(tr("Nombre de lignes"), selection: Binding(get: { watch.cardCount }, set: { watch.cardCount = $0 })) {
                        ForEach(1...4, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 160)
                }
                HubDivider()
                HubRow(title: tr("Petits graphiques"), detail: tr("Une courbe à côté de chaque prix.")) {
                    Toggle("", isOn: Binding(get: { watch.cardCharts }, set: { watch.cardCharts = $0 })).toggleStyle(.switch).labelsHidden()
                }
            }

            Text(tr("Les actions viennent de Yahoo Finance : selon la Bourse, elles peuvent avoir jusqu’à 15 minutes de retard. Les jetons viennent de DexScreener et GeckoTerminal. Nook ne fait qu’afficher : il n’achète et ne vend rien."))
                .font(.system(size: 11)).foregroundColor(HubTheme.muted)
        }
        .watchesStocks()
    }

    // MARK: Home

    private var onHome: Bool {
        layout.size == .large ? (layout.leftCard == .stocks || layout.rightCard == .stocks) : layout.middleCard == .stocks
    }

    private var homeDetail: String {
        onHome ? tr("Elle est sur l’accueil. Tu peux la déplacer dans « Organiser l’encoche ».")
               : tr("Remplace la carte de droite de l’accueil.")
    }

    private func addToHome() {
        if layout.size == .large { layout.place(.stocks, left: false) } else { layout.middleCard = .stocks }
    }

    private func removeFromHome() {
        if layout.leftCard == .stocks { layout.leftCard = layout.rightCard == .calendar ? .none : .calendar }
        if layout.rightCard == .stocks { layout.rightCard = layout.leftCard == .calendar ? .none : .calendar }
        if layout.middleCard == .stocks { layout.middleCard = .music }
    }

    // MARK: Search

    private func foundRow(_ item: StockWatch.Found) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(item.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    if item.isPump { PumpBadge() }
                }
                Text(item.place).font(.system(size: 11)).foregroundColor(HubTheme.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let cap = item.marketCap {
                Text(tr("Cap. %1$@", StockWatch.compact(cap))).font(.system(size: 11).monospacedDigit()).foregroundColor(HubTheme.secondary)
            }
            if watch.symbols.contains(item.id) || watch.symbols.contains(item.id.uppercased()) {
                Text(tr("Suivie")).font(.system(size: 11)).foregroundColor(HubTheme.muted)
            } else {
                Button(tr("Ajouter")) { watch.add(item) }.buttonStyle(HubButtonStyle(primary: true))
            }
        }
    }

    private func loadTrending() {
        loadingTrending = true
        Task {
            trending = await StockWatch.pumpTrending()
            loadingTrending = false
        }
    }

    private func find() {
        search?.cancel()
        let text = query
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { found = []; searching = false; return }
        searching = true
        search = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let result = await StockWatch.search(text)
            guard !Task.isCancelled else { return }
            found = result
            searching = false
        }
    }
}
