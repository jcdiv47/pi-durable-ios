import PiUI
import UIKit

// The card for `weather_current` and `weather_forecast` (PiAppleTools' `WeatherTools`). Times and days are the place's,
// in its time zone. WeatherKit's terms ask for Apple Weather's mark and a link to its data sources wherever its data
// shows, so the card always ends with them.

struct WeatherResult: Decodable, Equatable {
    struct Place: Decodable, Equatable {
        let name: String?
        let city: String?
        let timeZone: String?
    }

    struct Units: Decodable, Equatable {
        let temperature: String
        let speed: String
    }

    struct Wind: Decodable, Equatable {
        let speed: Int
        let direction: String?
        let gust: Int?
    }

    struct Current: Decodable, Equatable {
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

    struct Attribution: Decodable, Equatable {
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

/// Current conditions, alerts, the next hours and days, and Apple Weather's attribution. Redrawn each minute, so "Now"
/// and "Today" move on while the card stays on screen.
final class WeatherCardView: UIView {
    static let shownDays = 5

    init(value: WeatherResult) {
        super.init(frame: .zero)
        let shell = ResultCardShellView(
            source: "Weather",
            symbol: "cloud.sun.fill",
            tint: .systemCyan,
            title: value.title,
            subtitle: Self.subtitle(value),
            share: Self.share(value),
            expandable: (value.daily?.count ?? 0) > Self.shownDays
        ) { expanded in
            WeatherContentView(value: value, expanded: expanded)
        }
        addFilling(shell)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func subtitle(_ value: WeatherResult) -> String? {
        let place = value.place?.name == nil ? nil : value.place?.city
        let day = value.today ?? value.daily?.first
        let range = day.map { "H \(value.degrees($0.high))  L \(value.degrees($0.low))" }
        let parts = [place, value.current == nil ? nil : range].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private static func share(_ value: WeatherResult) -> String {
        var lines = ["Weather in \(value.title)"]
        if let current = value.current { lines.append("\(value.degrees(current.temperature))\(value.units.temperature.dropFirst()), \(current.condition)") }
        for hour in value.hourly ?? [] {
            let chance = value.chance(hour.precipitationChance).map { ", \($0) rain" } ?? ""
            lines.append("\(value.hourName(hour.at)): \(value.degrees(hour.temperature))\(chance)")
        }
        for day in value.daily ?? [] {
            lines.append("\(value.dayName(day.date)): \(day.condition), \(value.degrees(day.high)) / \(value.degrees(day.low))")
        }
        // The attribution travels with the data (WeatherKit's terms).
        lines.append("\nData: \(value.attribution?.service ?? "Apple Weather") · \(value.legalURL.absoluteString)")
        return lines.joined(separator: "\n")
    }
}

private extension WeatherResult {
    /// A chance of rain worth showing: 20% and up, rounded to tens as the Weather app does.
    func chance(_ percent: Int?) -> String? {
        guard let percent, percent >= 20 else { return nil }
        return "\(Int((Double(percent) / 10).rounded()) * 10)%"
    }

    /// "Now" only for the hour in progress, so a forecast read later shows its hours by time.
    func hourLabel(_ text: String) -> String {
        if let start = ISODate.date(text), start <= .now, Date.now < start.addingTimeInterval(3600) { return "Now" }
        return hourName(text)
    }

    func hourName(_ text: String) -> String {
        guard let date = ISODate.date(text) else { return "" }
        var style = Date.FormatStyle.dateTime.hour()
        style.timeZone = zone
        return date.formatted(style)
    }

    func dayName(_ text: String) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return text }
        if calendar.isDateInToday(date) { return "Today" }
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated)
        style.timeZone = zone
        return date.formatted(style)
    }

    var legalURL: URL {
        attribution.flatMap { URL(string: $0.legalURL) } ?? URL(string: "https://weatherkit.apple.com/legal-attribution.html")!
    }
}

/// The weather card's body, rebuilt when a minute passing changes an hour's or a day's name.
private final class WeatherContentView: UIView {
    private let value: WeatherResult
    private let expanded: Bool
    private let stack = UIStackView(.vertical, spacing: 14)
    private let attribution: WeatherAttributionView
    private var names: [String]?
    private var ticker: Ticker?

    init(value: WeatherResult, expanded: Bool) {
        self.value = value
        self.expanded = expanded
        attribution = WeatherAttributionView(value: value)
        super.init(frame: .zero)
        addFilling(stack)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            ticker = nil
        } else if ticker == nil {
            ticker = Ticker(every: 60) { [weak self] in self?.refresh() }
        }
    }

    private var days: [WeatherResult.Day] {
        let days = value.daily ?? []
        return expanded ? days : Array(days.prefix(WeatherCardView.shownDays))
    }

    private func refresh() {
        let names = (value.hourly ?? []).map { value.hourLabel($0.at) } + days.map { value.dayName($0.date) }
        guard names != self.names else { return }
        self.names = names
        var views: [UIView] = []
        if let current = value.current { views.append(now(current)) }
        views += (value.alerts ?? []).map(alert)
        if let hours = value.hourly, !hours.isEmpty { views.append(hourly(hours)) }
        if !days.isEmpty { views.append(daily(days)) }
        views.append(attribution)
        stack.setArranged(views)
    }

    // MARK: Now

    private func now(_ current: WeatherResult.Current) -> UIView {
        let icon = Self.symbol(current.symbol, configuration: .init(pointSize: 44))
        icon.size(width: 56)
        let font = UIFont.systemFont(ofSize: 44, weight: .semibold)
        let rounded = font.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: 44) } ?? font
        var texts: [UIView] = [
            UILabel(value.degrees(current.temperature), font: rounded),
            UILabel(current.condition, font: .preferred(.subheadline, weight: .medium), lines: 0),
        ]
        if let feelsLike = current.feelsLike, feelsLike != current.temperature {
            texts.append(UILabel("Feels like \(value.degrees(feelsLike))", font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel))
        }
        var stats: [UIView] = []
        if let wind = current.wind {
            stats.append(stat("wind", "\(wind.speed) \(value.units.speed)\(wind.direction.map { " \($0)" } ?? "")"))
        }
        if let humidity = current.humidity { stats.append(stat("humidity.fill", "\(humidity)%")) }
        if let uv = current.uvIndex { stats.append(stat("sun.max.fill", "UV \(uv)")) }
        let statsStack = UIStackView(.vertical, spacing: 6, alignment: .leading, stats)
        statsStack.hugging(.horizontal)
        return UIStackView(.horizontal, spacing: 14, alignment: .center, [
            icon, UIStackView(.vertical, spacing: 2, alignment: .leading, texts), SpacerView(), statsStack,
        ])
    }

    private func stat(_ symbol: String, _ text: String) -> UIView {
        IconLabel(text, symbol: symbol, font: UIFont.preferredFont(forTextStyle: .footnote).monospacedDigits(), color: .secondaryLabel)
    }

    /// An alert opens its details when it has a link; one without stays at full strength instead of a dimmed button.
    private func alert(_ alert: WeatherResult.Alert) -> UIView {
        let icon = UIImageView(symbol: "exclamationmark.triangle.fill", color: PiDesign.UIPalette.warning)
        var texts: [UIView] = [UILabel(alert.summary, font: .preferred(.subheadline, weight: .semibold), lines: 0)]
        if let source = alert.source {
            texts.append(UILabel(source, font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel, lines: 0))
        }
        let row = UIStackView(.horizontal, spacing: 8, alignment: .firstBaseline, [icon, UIStackView(.vertical, spacing: 2, texts)])
        let box = UIView()
        box.backgroundColor = PiDesign.UIPalette.warning.withAlphaComponent(0.12)
        box.layer.cornerRadius = PiDesign.Radius.control
        box.layer.cornerCurve = .continuous
        let inset = PiDesign.Space.m
        box.addSubview(row, insets: .init(top: inset, leading: inset, bottom: inset, trailing: inset))
        guard let url = alert.url.flatMap(URL.init(string:)) else {
            box.isAccessibilityElement = true
            box.accessibilityLabel = [alert.summary, alert.source].compactMap(\.self).joined(separator: ", ")
            return box
        }
        let control = TapRowControl(content: box) { ChatRouter.openLink(url) }
        control.accessibilityLabel = [alert.summary, alert.source].compactMap(\.self).joined(separator: ", ")
        return control
    }

    // MARK: Hours

    private func hourly(_ hours: [WeatherResult.Hour]) -> UIView {
        let strip = HorizontalStripView(spacing: 18, alignment: .top, clips: true)
        strip.stack.setArranged(hours.map { hour in
            let label = value.hourLabel(hour.at)
            let chance = value.chance(hour.precipitationChance)
            let icon = Self.symbol(hour.symbol, configuration: .init(textStyle: .title3))
            icon.size(height: 26)
            let column = UIStackView(.vertical, spacing: 6, alignment: .center, [
                UILabel(label, font: .preferred(.caption1, weight: .medium), color: .secondaryLabel),
                icon,
                UILabel(chance ?? " ", font: .preferred(.caption2, weight: .semibold), color: .systemCyan),
                UILabel(value.degrees(hour.temperature), font: UIFont.preferred(.subheadline, weight: .semibold).monospacedDigits()),
            ])
            column.isAccessibilityElement = true
            column.accessibilityLabel = [label, value.degrees(hour.temperature), chance].compactMap(\.self).joined(separator: ", ")
            return column
        })
        let padded = UIView()
        padded.addSubview(strip, insets: .init(top: 2, leading: 0, bottom: 2, trailing: 0))
        return padded
    }

    // MARK: Days

    private func daily(_ days: [WeatherResult.Day]) -> UIView {
        let lowest = days.map(\.low).min() ?? 0
        let highest = days.map(\.high).max() ?? 0
        return UIStackView(.vertical, spacing: 10, days.map { day in
            let name = value.dayName(day.date)
            let icon = Self.symbol(day.symbol, configuration: .init(textStyle: .body))
            icon.size(width: 26)
            let range = TemperatureRangeView(low: day.low, high: day.high, lowest: lowest, highest: highest)
            range.size(height: 5)
            let row = UIStackView(.horizontal, spacing: 10, alignment: .center, [
                UILabel(name, font: .preferred(.subheadline, weight: .medium)).size(width: 52),
                icon,
                UILabel(value.chance(day.precipitationChance) ?? "", font: .preferred(.caption2, weight: .semibold), color: .systemCyan).size(width: 32),
                UILabel(value.degrees(day.low), font: UIFont.preferredFont(forTextStyle: .subheadline).monospacedDigits(), color: .secondaryLabel,
                        alignment: .right).size(width: 36),
                range,
                UILabel(value.degrees(day.high), font: UIFont.preferred(.subheadline, weight: .semibold).monospacedDigits(), alignment: .right).size(width: 36),
            ])
            row.isAccessibilityElement = true
            row.accessibilityLabel = "\(name): \(day.condition), high \(day.high)°, low \(day.low)°"
            return row
        })
    }

    /// A weather symbol in its own colors.
    private static func symbol(_ name: String, configuration: UIImage.SymbolConfiguration) -> UIImageView {
        let view = UIImageView(image: UIImage(systemName: name))
        view.preferredSymbolConfiguration = configuration.applying(UIImage.SymbolConfiguration.preferringMulticolor())
        view.contentMode = .center
        view.hugging(.horizontal).hugging(.vertical)
        return view
    }
}

/// Apple Weather's mark and its data sources' page, as WeatherKit's terms require. The mark is the result's image for
/// the appearance, loaded from its URL; its name in text until then.
private final class WeatherAttributionView: UIView {
    private let value: WeatherResult
    private let logo = UIImageView()
    private let fallback = UILabel("\u{F8FF} Weather", font: .preferred(.caption1, weight: .semibold), color: .secondaryLabel)
    private lazy var logoWidth = logo.widthAnchor.constraint(equalToConstant: 0)
    private var loading: Task<Void, Never>?

    init(value: WeatherResult) {
        self.value = value
        super.init(frame: .zero)
        logo.contentMode = .scaleAspectFit
        logo.size(height: 12)
        logoWidth.isActive = true
        logo.isHidden = true
        let mark = UIStackView(.horizontal, alignment: .center, [logo, fallback])
        mark.isAccessibilityElement = true
        mark.accessibilityLabel = value.attribution?.service ?? "Apple Weather"
        var config = UIButton.Configuration.plain()
        var title = AttributedString("Data sources")
        title.font = UIFont.preferredFont(forTextStyle: .caption1)
        title.underlineStyle = .single
        config.attributedTitle = title
        config.baseForegroundColor = .secondaryLabel
        config.contentInsets = .zero
        let legalURL = value.legalURL
        let sources = UIButton(configuration: config, primaryAction: UIAction { _ in ChatRouter.openLink(legalURL) })
        addFilling(UIStackView(.horizontal, spacing: 8, alignment: .center, [mark, SpacerView(), sources]))
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: WeatherAttributionView, _) in view.load() }
        load()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { loading?.cancel() }

    private func load() {
        let dark = traitCollection.userInterfaceStyle == .dark
        loading?.cancel()
        guard let url = (dark ? value.attribution?.logoDark : value.attribution?.logoLight).flatMap(URL.init(string:)) else { return show(nil) }
        if let image = RemoteImage.cached(url) { return show(image) }
        loading = Task { [weak self] in
            let image = await RemoteImage.load(url)
            guard !Task.isCancelled else { return }
            self?.show(image)
        }
    }

    private func show(_ image: UIImage?) {
        logo.image = image
        logo.isHidden = image == nil
        fallback.isHidden = image != nil
        if let image, image.size.height > 0 { logoWidth.constant = 12 * image.size.width / image.size.height }
    }
}

/// A day's low-to-high bar on the scale of the days shown, cool to warm.
private final class TemperatureRangeView: UIView {
    private let low: Int
    private let high: Int
    private let lowest: Int
    private let highest: Int
    private let fill = CAGradientLayer()

    init(low: Int, high: Int, lowest: Int, highest: Int) {
        self.low = low
        self.high = high
        self.lowest = lowest
        self.highest = highest
        super.init(frame: .zero)
        backgroundColor = PiDesign.UIPalette.hairlineStrong
        fill.startPoint = CGPoint(x: 0, y: 0.5)
        fill.endPoint = CGPoint(x: 1, y: 0.5)
        layer.addSublayer(fill)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: TemperatureRangeView, _) in view.setNeedsLayout() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let span = Double(max(highest - lowest, 1))
        let start = Double(low - lowest) / span * bounds.width
        let width = max(Double(high - low) / span * bounds.width, bounds.height)
        layer.cornerRadius = bounds.height / 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fill.colors = [UIColor.systemCyan, .systemGreen, .systemYellow, .systemOrange].map { $0.resolvedColor(with: traitCollection).cgColor }
        fill.frame = CGRect(x: min(start, bounds.width - width), y: 0, width: width, height: bounds.height)
        fill.cornerRadius = bounds.height / 2
        CATransaction.commit()
    }
}
