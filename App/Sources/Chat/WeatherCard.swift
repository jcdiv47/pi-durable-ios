import PiUI
import SwiftUI

// The card for `weather_current` and `weather_forecast` (PiAppleTools' `WeatherTools`). Times and days are the place's,
// in its time zone. WeatherKit's terms ask for Apple Weather's mark and a link to its data sources wherever its data
// shows, so the card always ends with them.

struct WeatherResult: Decodable {
    struct Place: Decodable {
        let name: String?
        let city: String?
        let timeZone: String?
    }

    struct Units: Decodable {
        let temperature: String
        let speed: String
    }

    struct Wind: Decodable {
        let speed: Int
        let direction: String?
        let gust: Int?
    }

    struct Current: Decodable {
        let condition: String
        let symbol: String
        let temperature: Int
        let feelsLike: Int?
        let humidity: Int?
        let uvIndex: Int?
        let wind: Wind?
    }

    struct Hour: Decodable, Hashable {
        let at: String
        let symbol: String
        let temperature: Int
        let precipitationChance: Int?
    }

    struct Day: Decodable, Hashable {
        let date: String
        let condition: String
        let symbol: String
        let high: Int
        let low: Int
        let precipitationChance: Int?
    }

    struct Alert: Decodable, Hashable {
        let summary: String
        let severity: String?
        let source: String?
        let url: String?
    }

    struct Attribution: Decodable {
        let service: String?
        let legalURL: String
        let logoLight: String?
        let logoDark: String?
    }

    let place: Place?
    let units: Units
    let current: Current?
    let today: Day?
    let hourly: [Hour]?
    let daily: [Day]?
    let alerts: [Alert]?
    let attribution: Attribution?

    var zone: TimeZone { place?.timeZone.flatMap(TimeZone.init(identifier:)) ?? .current }
    var title: String { place?.name ?? place?.city ?? "Weather" }

    func degrees(_ value: Int) -> String { "\(value)°" }
}

struct WeatherCard: View {
    let value: WeatherResult
    private let shownDays = 5
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    var body: some View {
        // Redrawn each minute, so "Now" and "Today" move on while the card stays on screen.
        TimelineView(.everyMinute) { _ in card }
    }

    private var card: some View {
        ResultCardShell(
            source: "Weather",
            symbol: "cloud.sun.fill",
            tint: .cyan,
            title: value.title,
            subtitle: subtitle,
            share: share,
            expandable: (value.daily?.count ?? 0) > shownDays
        ) { expanded in
            VStack(alignment: .leading, spacing: 14) {
                if let current = value.current { now(current) }
                ForEach(value.alerts ?? [], id: \.self) { alert($0) }
                if let hours = value.hourly, !hours.isEmpty { hourly(hours) }
                if let days = value.daily, !days.isEmpty { daily(expanded ? days : Array(days.prefix(shownDays))) }
                attribution
            }
        }
    }

    private var subtitle: String? {
        let place = value.place?.name == nil ? nil : value.place?.city
        let day = value.today ?? value.daily?.first
        let range = day.map { "H \(value.degrees($0.high))  L \(value.degrees($0.low))" }
        let parts = [place, value.current == nil ? nil : range].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var share: String {
        var lines = ["Weather in \(value.title)"]
        if let current = value.current { lines.append("\(value.degrees(current.temperature))\(value.units.temperature.dropFirst()), \(current.condition)") }
        for hour in value.hourly ?? [] {
            let chance = chance(hour.precipitationChance).map { ", \($0) rain" } ?? ""
            lines.append("\(hourName(hour.at)): \(value.degrees(hour.temperature))\(chance)")
        }
        for day in value.daily ?? [] {
            lines.append("\(dayName(day.date)): \(day.condition), \(value.degrees(day.high)) / \(value.degrees(day.low))")
        }
        // The attribution travels with the data (WeatherKit's terms).
        lines.append("\nData: \(value.attribution?.service ?? "Apple Weather") · \(legalURL.absoluteString)")
        return lines.joined(separator: "\n")
    }

    // MARK: Now

    private func now(_ current: WeatherResult.Current) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: current.symbol)
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 44))
                .frame(width: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(value.degrees(current.temperature))
                    .font(.system(size: 44, weight: .semibold, design: .rounded))
                    .contentTransition(.numericText())
                Text(current.condition).font(.subheadline.weight(.medium))
                if let feelsLike = current.feelsLike, feelsLike != current.temperature {
                    Text("Feels like \(value.degrees(feelsLike))").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 6) {
                if let wind = current.wind {
                    stat("wind", "\(wind.speed) \(value.units.speed)\(wind.direction.map { " \($0)" } ?? "")")
                }
                if let humidity = current.humidity { stat("humidity.fill", "\(humidity)%") }
                if let uv = current.uvIndex { stat("sun.max.fill", "UV \(uv)") }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private func stat(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol).labelStyle(.titleAndIcon).monospacedDigit()
    }

    /// An alert opens its details when it has a link; one without stays at full strength instead of a dimmed button.
    @ViewBuilder private func alert(_ alert: WeatherResult.Alert) -> some View {
        if let url = alert.url.flatMap(URL.init(string:)) {
            Button { openURL(url) } label: { alertBody(alert) }.buttonStyle(.plain)
        } else {
            alertBody(alert)
        }
    }

    private func alertBody(_ alert: WeatherResult.Alert) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(PiDesign.Palette.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text(alert.summary).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                if let source = alert.source { Text(source).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .padding(PiDesign.Space.m)
        .background(PiDesign.Palette.warning.opacity(0.12), in: .rect(cornerRadius: PiDesign.Radius.control, style: .continuous))
    }

    // MARK: Hours

    private func hourly(_ hours: [WeatherResult.Hour]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 18) {
                ForEach(hours, id: \.self) { hour in
                    VStack(spacing: 6) {
                        Text(hourLabel(hour.at))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Image(systemName: hour.symbol)
                            .symbolRenderingMode(.multicolor)
                            .font(.title3)
                            .frame(height: 26)
                        Text(chance(hour.precipitationChance) ?? " ")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.cyan)
                        Text(value.degrees(hour.temperature)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: Days

    private func daily(_ days: [WeatherResult.Day]) -> some View {
        let lowest = days.map(\.low).min() ?? 0
        let highest = days.map(\.high).max() ?? 0
        return VStack(spacing: 10) {
            ForEach(days, id: \.self) { day in
                HStack(spacing: 10) {
                    Text(dayName(day.date))
                        .font(.subheadline.weight(.medium))
                        .frame(width: 52, alignment: .leading)
                    Image(systemName: day.symbol)
                        .symbolRenderingMode(.multicolor)
                        .frame(width: 26)
                    Text(chance(day.precipitationChance) ?? "")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.cyan)
                        .frame(width: 32, alignment: .leading)
                    Text(value.degrees(day.low))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(width: 36, alignment: .trailing)
                    TemperatureRange(low: day.low, high: day.high, lowest: lowest, highest: highest)
                        .frame(height: 5)
                    Text(value.degrees(day.high))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .frame(width: 36, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(dayName(day.date)): \(day.condition), high \(day.high)°, low \(day.low)°")
            }
        }
    }

    /// A chance of rain worth showing: 20% and up, rounded to tens as the Weather app does.
    private func chance(_ percent: Int?) -> String? {
        guard let percent, percent >= 20 else { return nil }
        return "\(Int((Double(percent) / 10).rounded()) * 10)%"
    }

    /// "Now" only for the hour in progress, so a forecast read later shows its hours by time.
    private func hourLabel(_ text: String) -> String {
        if let start = ISODate.date(text), start <= .now, Date.now < start.addingTimeInterval(3600) { return "Now" }
        return hourName(text)
    }

    private func hourName(_ text: String) -> String {
        guard let date = ISODate.date(text) else { return "" }
        var style = Date.FormatStyle.dateTime.hour()
        style.timeZone = value.zone
        return date.formatted(style)
    }

    private func dayName(_ text: String) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = value.zone
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return text }
        if calendar.isDateInToday(date) { return "Today" }
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated)
        style.timeZone = value.zone
        return date.formatted(style)
    }

    // MARK: Attribution

    private var legalURL: URL {
        value.attribution.flatMap { URL(string: $0.legalURL) } ?? URL(string: "https://weatherkit.apple.com/legal-attribution.html")!
    }

    /// Apple Weather's mark and its data sources' page, as WeatherKit's terms require.
    private var attribution: some View {
        let logo = (colorScheme == .dark ? value.attribution?.logoDark : value.attribution?.logoLight).flatMap(URL.init(string:))
        return HStack(spacing: 8) {
            AsyncImage(url: logo) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                } else {
                    Text("\u{F8FF} Weather").font(.caption.weight(.semibold))
                }
            }
            .frame(height: 12)
            .accessibilityLabel(value.attribution?.service ?? "Apple Weather")
            Spacer(minLength: 0)
            Button("Data sources") { openURL(legalURL) }
                .font(.caption)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .underline()
        }
        .foregroundStyle(.secondary)
    }
}

/// A day's low-to-high bar on the scale of the days shown, cool to warm.
private struct TemperatureRange: View {
    let low: Int
    let high: Int
    let lowest: Int
    let highest: Int

    var body: some View {
        GeometryReader { proxy in
            let span = Double(max(highest - lowest, 1))
            let start = Double(low - lowest) / span * proxy.size.width
            let width = max(Double(high - low) / span * proxy.size.width, proxy.size.height)
            ZStack(alignment: .leading) {
                Capsule().fill(PiDesign.Palette.hairlineStrong)
                Capsule()
                    .fill(LinearGradient(colors: [.cyan, .green, .yellow, .orange], startPoint: .leading, endPoint: .trailing))
                    .frame(width: width)
                    .offset(x: min(start, proxy.size.width - width))
            }
        }
    }
}
