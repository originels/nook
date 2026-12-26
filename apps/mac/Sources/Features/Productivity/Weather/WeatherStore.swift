import Foundation
import SwiftUI

// The weather of the cities the user typed, from Open-Meteo (open-meteo.com: free, no account,
// no key). No location permission: the user picks a city by its name (Open-Meteo's geocoding),
// and only its coordinates rounded to 0.1° (about 10 km) go with each forecast request.
// Nook asks every 30 minutes while the Météo plugin is installed, and not at all otherwise.

struct WeatherCity: Codable, Equatable, Identifiable, Hashable {
    var name: String
    /// "Île-de-France, France": to tell the Paris apart.
    var region: String
    var latitude: Double
    var longitude: Double

    var id: String { "\(name)|\(Self.round(latitude))|\(Self.round(longitude))" }

    /// 0.1° ≈ 11 km: enough for the weather, without the exact place.
    static func round(_ v: Double) -> Double { (v * 10).rounded() / 10 }
}

struct WeatherNow: Equatable {
    var temperature: Double
    var feelsLike: Double
    var code: Int
    var isDay: Bool
    var wind: Double
}

struct WeatherHour: Equatable, Identifiable {
    var time: Date
    var temperature: Double
    var code: Int
    var rainChance: Int
    var isDay: Bool
    var id: Date { time }
}

struct WeatherDay: Equatable, Identifiable {
    var date: Date
    var code: Int
    var high: Double
    var low: Double
    var rainChance: Int
    var id: Date { date }
}

struct WeatherForecast: Equatable {
    var now: WeatherNow
    var hours: [WeatherHour]
    var days: [WeatherDay]
    /// Millimetres per quarter of an hour, for the next hour.
    var nextHourRain: [Double]
    var timeZone: TimeZone
    var fetched: Date
}

@MainActor
final class WeatherStore: ObservableObject {
    static let shared = WeatherStore()

    private struct Saved: Codable, Equatable {
        var cities: [WeatherCity] = []
        var selected: String?
        var fahrenheit: Bool?
        var inClosedNotch: Bool = true
    }

    @Published private var saved: Saved {
        didSet { if saved != oldValue { save() } }
    }
    @Published private(set) var forecasts: [String: WeatherForecast] = [:]
    @Published private(set) var loading = false
    @Published private(set) var failed = false

    private var timer: Timer?
    private static let key = "nook.weather.v1"
    static let refreshEvery: TimeInterval = 30 * 60

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let value = try? JSONDecoder().decode(Saved.self, from: data) {
            saved = value
        } else {
            saved = Saved()
        }
    }

    // MARK: Choices

    var cities: [WeatherCity] { saved.cities }

    var city: WeatherCity? {
        saved.cities.first { $0.id == saved.selected } ?? saved.cities.first
    }

    var forecast: WeatherForecast? { city.flatMap { forecasts[$0.id] } }

    var fahrenheit: Bool {
        get { saved.fahrenheit ?? (Locale.current.measurementSystem == .us) }
        set { saved.fahrenheit = newValue }
    }

    var inClosedNotch: Bool {
        get { saved.inClosedNotch }
        set { saved.inClosedNotch = newValue }
    }

    func select(_ city: WeatherCity) {
        saved.selected = city.id
        if forecasts[city.id] == nil { Task { await refresh(force: true) } }
    }

    func add(_ city: WeatherCity) {
        guard !saved.cities.contains(where: { $0.id == city.id }) else { select(city); return }
        saved.cities.append(city)
        if saved.cities.count == 1 { saved.selected = city.id }
        Task { await refresh(force: true) }
    }

    func remove(_ city: WeatherCity) {
        saved.cities.removeAll { $0.id == city.id }
        forecasts[city.id] = nil
        if saved.selected == city.id { saved.selected = saved.cities.first?.id }
    }

    func move(from: IndexSet, to: Int) { saved.cities.move(fromOffsets: from, toOffset: to) }

    private func save() {
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    // MARK: Showing

    /// "12°", in the unit chosen.
    func degrees(_ celsius: Double) -> String {
        let v = fahrenheit ? celsius * 9 / 5 + 32 : celsius
        return "\(Int(v.rounded()))°"
    }

    /// The rain of the next hour, in a few words.
    func rainLine(_ f: WeatherForecast) -> String {
        let wet = 0.1
        guard let first = f.nextHourRain.firstIndex(where: { $0 >= wet }) else {
            return tr("Pas de pluie dans l’heure")
        }
        if first == 0 {
            if let stop = f.nextHourRain.firstIndex(where: { $0 < wet }) {
                return tr("Il pleut, ça s’arrête dans %1$@ min", stop * 15)
            }
            return tr("Il pleut pendant l’heure qui vient")
        }
        return tr("Pluie dans %1$@ min", first * 15)
    }

    // MARK: Asking Open-Meteo

    /// Starts the half-hourly refresh. Does nothing while the plugin isn't installed.
    func restartTimer() {
        timer?.invalidate()
        timer = nil
        guard PluginRegistry.shared.isInstalled("weather") else { return }
        let t = Timer(timeInterval: 5 * 60, repeats: true) { _ in
            Task { @MainActor in await WeatherStore.shared.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        Task { await refresh() }
    }

    /// Fetches every city whose forecast is older than 30 minutes (all of them with `force`).
    func refresh(force: Bool = false) async {
        guard PluginRegistry.shared.isInstalled("weather"), !loading else { return }
        let due = saved.cities.filter { c in
            force || (forecasts[c.id].map { Date().timeIntervalSince($0.fetched) >= Self.refreshEvery } ?? true)
        }
        guard !due.isEmpty else { return }
        loading = true
        defer { loading = false }
        var anyFailed = false
        for c in due {
            do {
                forecasts[c.id] = try await Self.fetch(c)
            } catch {
                anyFailed = true
                appendAppLog("nb.log", "[Weather] \(c.name): \(error)")
            }
        }
        failed = anyFailed
    }

    nonisolated static func forecastURL(_ c: WeatherCity) -> URL {
        var u = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        u.queryItems = [
            .init(name: "latitude", value: String(WeatherCity.round(c.latitude))),
            .init(name: "longitude", value: String(WeatherCity.round(c.longitude))),
            .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day,wind_speed_10m"),
            .init(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            .init(name: "minutely_15", value: "precipitation"),
            .init(name: "forecast_days", value: "7"),
            .init(name: "forecast_hours", value: "24"),
            .init(name: "forecast_minutely_15", value: "4"),
            .init(name: "timezone", value: "auto"),
            .init(name: "timeformat", value: "unixtime"),
        ]
        return u.url!
    }

    nonisolated private static func fetch(_ c: WeatherCity) async throws -> WeatherForecast {
        let (data, response) = try await URLSession.shared.data(from: forecastURL(c))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        guard let f = parse(data) else { throw URLError(.cannotParseResponse) }
        return f
    }

    /// Reads Open-Meteo's answer (timeformat=unixtime).
    nonisolated static func parse(_ data: Data, now: Date = Date()) -> WeatherForecast? {
        guard let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let cur = j["current"] as? [String: Any],
              let temp = (cur["temperature_2m"] as? NSNumber)?.doubleValue,
              let code = (cur["weather_code"] as? NSNumber)?.intValue else { return nil }
        let tz = (j["timezone"] as? String).flatMap(TimeZone.init(identifier:)) ?? .current
        let nowValue = WeatherNow(temperature: temp,
                                  feelsLike: (cur["apparent_temperature"] as? NSNumber)?.doubleValue ?? temp,
                                  code: code,
                                  isDay: ((cur["is_day"] as? NSNumber)?.intValue ?? 1) == 1,
                                  wind: (cur["wind_speed_10m"] as? NSNumber)?.doubleValue ?? 0)
        func numbers(_ block: [String: Any]?, _ key: String) -> [Double] {
            ((block?[key] as? [Any]) ?? []).map { ($0 as? NSNumber)?.doubleValue ?? 0 }
        }
        let h = j["hourly"] as? [String: Any]
        let ht = numbers(h, "time"), htemp = numbers(h, "temperature_2m"), hcode = numbers(h, "weather_code"),
            hrain = numbers(h, "precipitation_probability"), hday = numbers(h, "is_day")
        var hours: [WeatherHour] = []
        for i in ht.indices where i < htemp.count && i < hcode.count {
            hours.append(WeatherHour(time: Date(timeIntervalSince1970: ht[i]), temperature: htemp[i], code: Int(hcode[i]),
                                     rainChance: i < hrain.count ? Int(hrain[i]) : 0,
                                     isDay: i < hday.count ? hday[i] == 1 : true))
        }
        let d = j["daily"] as? [String: Any]
        let dt = numbers(d, "time"), dcode = numbers(d, "weather_code"), dmax = numbers(d, "temperature_2m_max"),
            dmin = numbers(d, "temperature_2m_min"), drain = numbers(d, "precipitation_probability_max")
        var days: [WeatherDay] = []
        for i in dt.indices where i < dcode.count && i < dmax.count && i < dmin.count {
            days.append(WeatherDay(date: Date(timeIntervalSince1970: dt[i]), code: Int(dcode[i]), high: dmax[i], low: dmin[i],
                                   rainChance: i < drain.count ? Int(drain[i]) : 0))
        }
        let rain = numbers(j["minutely_15"] as? [String: Any], "precipitation")
        return WeatherForecast(now: nowValue, hours: hours, days: days, nextHourRain: Array(rain.prefix(4)),
                               timeZone: tz, fetched: now)
    }

    // MARK: Finding a city

    /// Cities whose name starts with `query` (Open-Meteo geocoding). Only the typed name is sent.
    nonisolated static func search(_ query: String, language: String) async -> [WeatherCity] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        var u = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        u.queryItems = [.init(name: "name", value: q), .init(name: "count", value: "6"),
                        .init(name: "language", value: language), .init(name: "format", value: "json")]
        guard let url = u.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let results = j["results"] as? [[String: Any]] else { return [] }
        return results.compactMap { r in
            guard let name = r["name"] as? String,
                  let lat = (r["latitude"] as? NSNumber)?.doubleValue,
                  let lon = (r["longitude"] as? NSNumber)?.doubleValue else { return nil }
            let region = [r["admin1"] as? String, r["country"] as? String].compactMap { $0 }.joined(separator: ", ")
            return WeatherCity(name: name, region: region, latitude: lat, longitude: lon)
        }
    }
}

// MARK: - WMO weather codes

enum WeatherCode {
    static func symbol(_ code: Int, day: Bool = true) -> String {
        switch code {
        case 0:            return day ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2:         return day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3:            return "cloud.fill"
        case 45, 48:       return "cloud.fog.fill"
        case 51...57:      return "cloud.drizzle.fill"
        case 61...67, 80...82: return code >= 65 && code != 80 ? "cloud.heavyrain.fill" : "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99:      return "cloud.bolt.rain.fill"
        default:           return "cloud.fill"
        }
    }

    static func name(_ code: Int) -> String {
        switch code {
        case 0:            return tr("Ciel dégagé")
        case 1:            return tr("Plutôt dégagé")
        case 2:            return tr("Partiellement nuageux")
        case 3:            return tr("Couvert")
        case 45, 48:       return tr("Brouillard")
        case 51...57:      return tr("Bruine")
        case 61, 63, 80, 81: return tr("Pluie")
        case 65, 82:       return tr("Forte pluie")
        case 66, 67:       return tr("Pluie verglaçante")
        case 71...77, 85, 86: return tr("Neige")
        case 95...99:      return tr("Orage")
        default:           return tr("Nuageux")
        }
    }

    /// Multicolor SF Symbols look right on black: sun yellow, rain blue.
    static func colors(_ code: Int, day: Bool = true) -> (Color, Color) {
        switch code {
        case 0:        return day ? (Color(hex: "#FFD60A"), .white) : (.white, Color(hex: "#FFD60A"))
        case 1, 2:     return (.white, day ? Color(hex: "#FFD60A") : .white)
        case 51...67, 80...82: return (.white, Color(hex: "#64D2FF"))
        case 95...99:  return (.white, Color(hex: "#FFD60A"))
        default:       return (.white, .white.opacity(0.8))
        }
    }
}
