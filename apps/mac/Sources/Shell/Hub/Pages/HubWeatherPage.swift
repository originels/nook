import SwiftUI

/// The cities of the Météo plugin, the unit, and where the weather shows in the notch.
struct HubWeatherPage: View {
    @ObservedObject private var store = WeatherStore.shared
    @ObservedObject private var layout = NotchLayout.shared
    @State private var query = ""
    @State private var found: [WeatherCity] = []
    @State private var searching = false
    @State private var search: Task<Void, Never>?

    var body: some View {
        HubPageScaffold(title: tr("Météo"), subtitle: tr("Le temps qu’il fait et la pluie dans l’heure, sans autorisation de localisation.")) {
            HubLabel(tr("Tes villes"))
            HubCard {
                HStack(spacing: 8) {
                    TextField(tr("Ajouter une ville (Paris, Lyon, Montréal…)"), text: $query)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: query) { find() }
                    if searching { ProgressView().controlSize(.small) }
                }
                ForEach(found) { c in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.name).font(.system(size: 12.5, weight: .medium))
                            Text(c.region).font(.system(size: 11)).foregroundColor(HubTheme.secondary)
                        }
                        Spacer(minLength: 8)
                        Button(tr("Ajouter")) {
                            store.add(c)
                            query = ""
                            found = []
                        }
                        .buttonStyle(HubButtonStyle(primary: true))
                    }
                }
                if !found.isEmpty || !store.cities.isEmpty { HubDivider() }
                if store.cities.isEmpty {
                    Text(tr("Aucune ville pour l’instant.")).font(.system(size: 12)).foregroundColor(HubTheme.secondary)
                }
                ForEach(store.cities) { c in
                    HStack(spacing: 10) {
                        Image(systemName: store.city == c ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(store.city == c ? HubTheme.accent : HubTheme.muted)
                            .onTapGesture { store.select(c) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.name).font(.system(size: 12.5, weight: .medium))
                            Text(c.region).font(.system(size: 11)).foregroundColor(HubTheme.secondary)
                        }
                        Spacer(minLength: 8)
                        if let f = store.forecasts[c.id] {
                            WeatherIcon(code: f.now.code, day: f.now.isDay, size: 13)
                            Text(store.degrees(f.now.temperature))
                                .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                        }
                        HubIconButton(symbol: "trash", help: tr("Retirer")) { store.remove(c) }
                    }
                    .contentShape(Rectangle())
                }
            }

            HubLabel(tr("Dans l’encoche"))
            HubCard {
                HubRow(title: tr("Page Météo"), detail: tr("L’heure par heure et les prochains jours.")) {
                    Toggle("", isOn: Binding(get: { !layout.hiddenTabs.contains(.weather) },
                                             set: { on in if on { layout.hiddenTabs.remove(.weather) } else { layout.hiddenTabs.insert(.weather) } }))
                        .toggleStyle(.switch).labelsHidden()
                }
                HubDivider()
                HubRow(title: tr("Carte sur l’accueil"), detail: onHome ? tr("Elle est sur l’accueil. Tu peux la déplacer dans « Organiser l’encoche ».")
                                                                         : tr("Remplace la carte de droite de l’accueil.")) {
                    if onHome {
                        Button(tr("Retirer")) { removeFromHome() }.buttonStyle(HubButtonStyle())
                    } else {
                        Button(tr("Ajouter")) { addToHome() }.buttonStyle(HubButtonStyle(primary: true))
                    }
                }
                HubDivider()
                HubRow(title: tr("Dans l’encoche fermée"), detail: tr("L’icône et la température, à droite.")) {
                    Toggle("", isOn: Binding(get: { store.inClosedNotch }, set: { store.inClosedNotch = $0 }))
                        .toggleStyle(.switch).labelsHidden()
                }
                HubDivider()
                HubRow(title: tr("Degrés Fahrenheit"), detail: nil) {
                    Toggle("", isOn: Binding(get: { store.fahrenheit }, set: { store.fahrenheit = $0 }))
                        .toggleStyle(.switch).labelsHidden()
                }
            }

            Text(tr("Les prévisions viennent d’Open-Meteo (open-meteo.com). Nook n’envoie que le nom tapé pour trouver une ville, puis ses coordonnées arrondies à 10 km environ. Mise à jour toutes les 30 minutes."))
                .font(.system(size: 11)).foregroundColor(HubTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .watchesWeather()
    }

    private var onHome: Bool {
        layout.size == .large ? (layout.leftCard == .weather || layout.rightCard == .weather) : layout.middleCard == .weather
    }

    private func addToHome() {
        if layout.size == .large { layout.place(.weather, left: false) } else { layout.middleCard = .weather }
    }

    private func removeFromHome() {
        if layout.leftCard == .weather { layout.leftCard = layout.rightCard == .calendar ? .none : .calendar }
        if layout.rightCard == .weather { layout.rightCard = layout.leftCard == .calendar ? .none : .calendar }
        if layout.middleCard == .weather { layout.middleCard = .music }
    }

    private func find() {
        search?.cancel()
        let q = query
        guard q.trimmingCharacters(in: .whitespaces).count >= 2 else { found = []; searching = false; return }
        searching = true
        let lang = LiveLanguage.shared.code
        search = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let result = await WeatherStore.search(q, language: lang)
            guard !Task.isCancelled else { return }
            found = result
            searching = false
        }
    }
}
