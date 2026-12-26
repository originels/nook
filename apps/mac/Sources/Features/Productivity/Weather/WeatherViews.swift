import SwiftUI

/// Keeps the forecast fresh while a weather view is on screen.
private struct WatchesWeather: ViewModifier {
    func body(content: Content) -> some View {
        content.task { await WeatherStore.shared.refresh() }
    }
}

extension View {
    func watchesWeather() -> some View { modifier(WatchesWeather()) }
}

struct WeatherIcon: View {
    let code: Int
    var day: Bool = true
    var size: CGFloat = 14

    var body: some View {
        let c = WeatherCode.colors(code, day: day)
        Image(systemName: WeatherCode.symbol(code, day: day))
            .symbolRenderingMode(.palette)
            .foregroundStyle(c.0, c.1)
            .font(.system(size: size, weight: .semibold))
    }
}

/// No city yet: a button to the Hub.
private struct WeatherEmpty: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "cloud.sun").font(.system(size: 18, weight: .semibold)).foregroundColor(.white.opacity(0.5))
            Text(tr("Aucune ville choisie")).font(.system(size: 11.5, weight: .medium)).foregroundColor(.white.opacity(0.6))
            Button(tr("Choisir dans le Hub")) { WeatherView.openSettings() }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 10).frame(height: 22)
                .background(Capsule().fill(Color.white.opacity(0.12)))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct WeatherLoading: View {
    @ObservedObject private var store = WeatherStore.shared
    var body: some View {
        VStack(spacing: 6) {
            if store.failed {
                Image(systemName: "wifi.exclamationmark").font(.system(size: 15)).foregroundColor(.white.opacity(0.5))
                Text(tr("Open-Meteo ne répond pas")).font(.system(size: 11)).foregroundColor(.white.opacity(0.55))
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Notch page

struct WeatherView: View {
    @ObservedObject private var store = WeatherStore.shared

    static func openSettings() {
        #if !APPSTORE
        FlowHubController.shared.show(.weather)
        #endif
    }

    var body: some View {
        Group {
            if store.city == nil {
                WeatherEmpty()
            } else if let f = store.forecast, let city = store.city {
                GeometryReader { geo in
                    let wide = geo.size.width >= 470
                    VStack(alignment: .leading, spacing: 8) {
                        header(city, f)
                        if wide {
                            HStack(alignment: .top, spacing: 14) {
                                hours(f).frame(maxWidth: .infinity)
                                days(f, count: 4).frame(width: 190)
                            }
                        } else {
                            hours(f)
                        }
                    }
                }
            } else {
                WeatherLoading()
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .watchesWeather()
    }

    private func header(_ city: WeatherCity, _ f: WeatherForecast) -> some View {
        HStack(alignment: .center, spacing: 10) {
            WeatherIcon(code: f.now.code, day: f.now.isDay, size: 26)
            Text(store.degrees(f.now.temperature))
                .font(.system(size: 30, weight: .semibold, design: .rounded).monospacedDigit())
            VStack(alignment: .leading, spacing: 2) {
                cityMenu(city)
                Text("\(WeatherCode.name(f.now.code)) · \(tr("ressenti %1$@", store.degrees(f.now.feelsLike)))")
                    .font(.system(size: 10.5)).foregroundColor(.white.opacity(0.55)).lineLimit(1)
                Text(store.rainLine(f))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(f.nextHourRain.contains { $0 >= 0.1 } ? Color(hex: "#64D2FF") : .white.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func cityMenu(_ city: WeatherCity) -> some View {
        if store.cities.count > 1 {
            Menu {
                ForEach(store.cities) { c in Button(c.name) { store.select(c) } }
                Divider()
                Button(tr("Choisir dans le Hub")) { Self.openSettings() }
            } label: {
                HStack(spacing: 3) {
                    Text(city.name).font(.system(size: 12.5, weight: .semibold))
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundColor(.white.opacity(0.5))
                }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        } else {
            Text(city.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
        }
    }

    private func hours(_ f: WeatherForecast) -> some View {
        HStack(spacing: 0) {
            ForEach(f.hours.prefix(8)) { h in
                VStack(spacing: 4) {
                    Text(Self.hour(h.time, f.timeZone))
                        .font(.system(size: 9.5, weight: .medium)).foregroundColor(.white.opacity(0.5))
                    WeatherIcon(code: h.code, day: h.isDay, size: 14).frame(height: 18)
                    Text(store.degrees(h.temperature))
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                    Text(h.rainChance >= 20 ? "\(h.rainChance) %" : " ")
                        .font(.system(size: 8.5, weight: .semibold)).foregroundColor(Color(hex: "#64D2FF"))
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
    }

    private func days(_ f: WeatherForecast, count: Int) -> some View {
        VStack(spacing: 3) {
            ForEach(f.days.prefix(count)) { d in
                HStack(spacing: 6) {
                    Text(Self.day(d.date, f.timeZone))
                        .font(.system(size: 10.5, weight: .medium)).foregroundColor(.white.opacity(0.7))
                        .frame(width: 44, alignment: .leading)
                    WeatherIcon(code: d.code, size: 11).frame(width: 18)
                    Spacer(minLength: 2)
                    Text(store.degrees(d.low)).foregroundColor(.white.opacity(0.5))
                    Text(store.degrees(d.high))
                }
                .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                .frame(maxHeight: .infinity)
            }
        }
    }

    static func hour(_ date: Date, _ tz: TimeZone) -> String {
        let f = DateFormatter()
        f.timeZone = tz
        f.locale = LiveLanguage.shared.locale
        f.setLocalizedDateFormatFromTemplate("j")
        return f.string(from: date)
    }

    static func day(_ date: Date, _ tz: TimeZone) -> String {
        var cal = Calendar.current
        cal.timeZone = tz
        if cal.isDateInToday(date) { return tr("Auj.") }
        let f = DateFormatter()
        f.timeZone = tz
        f.locale = LiveLanguage.shared.locale
        f.setLocalizedDateFormatFromTemplate("EEE")
        return f.string(from: date).capitalized
    }
}

// MARK: Home card

struct WeatherHomeCard: View {
    @ObservedObject private var store = WeatherStore.shared

    var body: some View {
        Group {
            if store.city == nil {
                WeatherEmpty()
            } else if let f = store.forecast, let city = store.city {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: "location.fill").font(.system(size: 8.5, weight: .semibold))
                        Text(city.name).font(.system(size: 10, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                    }
                    .foregroundColor(.white.opacity(0.6))
                    HStack(spacing: 8) {
                        WeatherIcon(code: f.now.code, day: f.now.isDay, size: 22)
                        Text(store.degrees(f.now.temperature))
                            .font(.system(size: 26, weight: .semibold, design: .rounded).monospacedDigit())
                        Spacer(minLength: 0)
                        if let today = f.days.first {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(store.degrees(today.high))
                                Text(store.degrees(today.low)).foregroundColor(.white.opacity(0.5))
                            }
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                        }
                    }
                    Text(WeatherCode.name(f.now.code))
                        .font(.system(size: 10.5)).foregroundColor(.white.opacity(0.6)).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(store.rainLine(f))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(f.nextHourRain.contains { $0 >= 0.1 } ? Color(hex: "#64D2FF") : .white.opacity(0.45))
                        .lineLimit(1)
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
                .onTapGesture {
                    let state = AppState.shared
                    state.lastActivity = .now
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) { state.view = .weather }
                }
            } else {
                WeatherLoading()
            }
        }
        .frame(maxHeight: .infinity)
        .watchesWeather()
    }
}

// MARK: Closed notch

/// On the right of the closed notch: the weather icon and the temperature.
struct WeatherNotchBadge: View {
    @ObservedObject private var store = WeatherStore.shared
    var height: CGFloat = 32

    var body: some View {
        if let f = store.forecast {
            HStack(spacing: 3) {
                WeatherIcon(code: f.now.code, day: f.now.isDay, size: 10.5)
                Text(store.degrees(f.now.temperature))
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundColor(Color(hex: "#F5F6F8"))
            }
            .frame(height: height)
            .fixedSize()
        }
    }
}
