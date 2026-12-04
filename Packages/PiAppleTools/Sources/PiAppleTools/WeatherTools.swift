import Foundation

/// The units weather results use: the user's measurement system, the way the Weather app shows it.
struct WeatherUnits: Equatable, Sendable {
    let temperature: UnitTemperature
    let speed: UnitSpeed
    let precipitation: UnitLength

    init(_ system: Locale.MeasurementSystem) {
        switch system {
        case .us: (temperature, speed, precipitation) = (.fahrenheit, .milesPerHour, .inches)
        case .uk: (temperature, speed, precipitation) = (.celsius, .milesPerHour, .millimeters)
        default: (temperature, speed, precipitation) = (.celsius, .kilometersPerHour, .millimeters)
        }
    }

    /// Labels for the result, so the model and the card read the numbers the same way.
    var labels: [String: String] {
        [
            "temperature": temperature == .fahrenheit ? "°F" : "°C",
            "speed": speed == .milesPerHour ? "mph" : "km/h",
            "precipitation": precipitation == .inches ? "in" : "mm",
        ]
    }

    func temperature(_ value: Measurement<UnitTemperature>) -> Int { Int(value.converted(to: temperature).value.rounded()) }
    func speed(_ value: Measurement<UnitSpeed>) -> Int { Int(value.converted(to: speed).value.rounded()) }
    func precipitation(_ value: Measurement<UnitLength>) -> Double {
        let places = precipitation == .inches ? 100.0 : 10.0
        return (value.converted(to: precipitation).value * places).rounded() / places
    }
}

/// How much forecast a call asks for, clamped so a result stays small enough for the model to read.
struct WeatherSpan: Equatable, Sendable {
    static let maxDays = 10
    static let maxHours = 48

    let days: Int
    let hours: Int

    init(days: Int?, hours: Int?) {
        self.days = min(max(days ?? 5, 0), Self.maxDays)
        self.hours = min(max(hours ?? 12, 0), Self.maxHours)
    }
}

/// Recent answers, so asking twice about the same place in a few minutes is one WeatherKit call. Places within about a
/// kilometer share an entry. Results are kept as JSON, the form they leave in.
actor WeatherCache {
    static let lifetime: TimeInterval = 10 * 60

    private var entries: [String: (at: Date, json: Data)] = [:]

    /// `period` is when the answer stops being current: the place's date, and for a forecast the hour too, so a cached
    /// answer never starts with an hour or a day that is over.
    static func key(_ kind: String, latitude: Double, longitude: Double, span: WeatherSpan? = nil, period: String) -> String {
        let place = String(format: "%.2f,%.2f", latitude, longitude)
        return [kind, place, span.map { "\($0.days)d\($0.hours)h" }, period].compactMap(\.self).joined(separator: "|")
    }

    func value(_ key: String, now: Date = .now) -> Data? {
        guard let entry = entries[key] else { return nil }
        guard now.timeIntervalSince(entry.at) < Self.lifetime else {
            entries[key] = nil
            return nil
        }
        return entry.json
    }

    func store(_ key: String, _ json: Data, now: Date = .now) {
        entries = entries.filter { now.timeIntervalSince($0.value.at) < Self.lifetime }
        entries[key] = (now, json)
    }
}

#if os(iOS)
import CoreLocation
import MapKit
import WeatherKit

/// Apple Weather through WeatherKit: current conditions and forecasts for a named place, coordinates, or where the
/// iPhone is. Every WeatherKit call counts against the developer team's monthly quota, so answers are cached for a few
/// minutes (`WeatherCache`). Results carry Apple's attribution, which every place that shows the data must show.
/// Besides the entitlement, the App ID needs WeatherKit under App Services in the developer portal.
final class WeatherTools: Sendable {
    struct Arguments: Decodable {
        /// A place name or address to look up ("Kyoto", "Union Square, San Francisco").
        let place: String?
        let latitude: Double?
        let longitude: Double?
        /// Forecast only.
        let days: Int?
        let hours: Int?
    }

    private let location: LocationTools
    private let cache = WeatherCache()

    init(location: LocationTools) {
        self.location = location
    }

    func current(_ args: Arguments) async throws -> [String: Any] {
        let place = try await resolve(args)
        let key = WeatherCache.key("current", latitude: place.latitude, longitude: place.longitude, period: ISODate.day(.now, in: place.timeZone))
        if let cached = await cached(key) { return cached }
        let (current, daily, alerts) = try await fetch {
            try await WeatherService.shared.weather(for: place.location, including: .current, .daily, .alerts)
        }
        let units = WeatherUnits(Locale.current.measurementSystem)
        var result = await header(place, units)
        result["current"] = Self.current(current, units, place.timeZone)
        if let today = daily.forecast.first { result["today"] = Self.day(today, units, place.timeZone) }
        if let alerts, !alerts.isEmpty { result["alerts"] = alerts.map(Self.alert) }
        return await store(key, result)
    }

    func forecast(_ args: Arguments) async throws -> [String: Any] {
        let span = WeatherSpan(days: args.days, hours: args.hours)
        guard span.days > 0 || span.hours > 0 else { throw AppleToolError("Ask for at least one day or one hour.") }
        let place = try await resolve(args)
        let now = Date.now
        // The hour now, so the first hourly entry is the one in progress.
        let hourStart = Calendar.current.dateInterval(of: .hour, for: now)?.start ?? now
        let period = "\(ISODate.day(now, in: place.timeZone))@\(Int(hourStart.timeIntervalSince1970))"
        let key = WeatherCache.key("forecast", latitude: place.latitude, longitude: place.longitude, span: span, period: period)
        if let cached = await cached(key) { return cached }
        let (hourly, daily) = try await fetch {
            try await WeatherService.shared.weather(
                for: place.location,
                including: .hourly(startDate: hourStart, endDate: hourStart.addingTimeInterval(Double(max(span.hours, 1)) * 3600)),
                .daily
            )
        }
        let units = WeatherUnits(Locale.current.measurementSystem)
        var result = await header(place, units)
        if span.hours > 0 { result["hourly"] = hourly.forecast.prefix(span.hours).map { Self.hour($0, units, place.timeZone) } }
        if span.days > 0 { result["daily"] = daily.forecast.prefix(span.days).map { Self.day($0, units, place.timeZone) } }
        return await store(key, result)
    }

    // MARK: Place

    private struct Place {
        let location: CLLocation
        let name: String?
        let city: String?
        let timeZone: TimeZone

        var latitude: Double { location.coordinate.latitude }
        var longitude: Double { location.coordinate.longitude }
    }

    /// A named place first, then coordinates, then the iPhone's location (which asks for permission on first use).
    private func resolve(_ args: Arguments) async throws -> Place {
        if let text = args.place?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            if let city = WeatherCities.find(text) {
                return Place(location: CLLocation(latitude: city.latitude, longitude: city.longitude),
                             name: city.name, city: city.label, timeZone: city.timeZone)
            }
            guard let request = MKGeocodingRequest(addressString: text),
                  let item = try? await request.mapItems.first
            else { throw AppleToolError("No place found for \"\(text)\". Try a city and country, or give coordinates.") }
            return Place(location: item.location, name: item.name, city: item.addressRepresentations?.cityWithContext, timeZone: item.timeZone ?? .current)
        }
        if let latitude = args.latitude, let longitude = args.longitude {
            guard (-90 ... 90).contains(latitude), (-180 ... 180).contains(longitude) else {
                throw AppleToolError("Coordinates out of range: \(latitude), \(longitude)")
            }
            let location = CLLocation(latitude: latitude, longitude: longitude)
            let item = try? await MKReverseGeocodingRequest(location: location)?.mapItems.first
            return Place(location: location, name: item?.name, city: item?.addressRepresentations?.cityWithContext, timeZone: item?.timeZone ?? .current)
        }
        if (args.latitude == nil) != (args.longitude == nil) { throw AppleToolError("Give both latitude and longitude, or neither.") }
        let here = try await location.current(.init(placeName: true))
        guard let latitude = here["latitude"] as? Double, let longitude = here["longitude"] as? Double else {
            throw AppleToolError("The iPhone's location is unavailable.")
        }
        let place = here["place"] as? [String: Any]
        return Place(
            location: CLLocation(latitude: latitude, longitude: longitude),
            name: place?["name"] as? String,
            city: place?["city"] as? String,
            timeZone: (place?["timeZone"] as? String).flatMap(TimeZone.init(identifier:)) ?? .current
        )
    }

    // MARK: Results

    private func header(_ place: Place, _ units: WeatherUnits) async -> [String: Any] {
        var located: [String: Any] = [
            "latitude": (place.latitude * 1e4).rounded() / 1e4,
            "longitude": (place.longitude * 1e4).rounded() / 1e4,
            "timeZone": place.timeZone.identifier,
        ]
        if let name = place.name { located["name"] = name }
        if let city = place.city { located["city"] = city }
        var result: [String: Any] = ["place": located, "units": units.labels]
        if let attribution = try? await WeatherService.shared.attribution {
            result["attribution"] = [
                "service": attribution.serviceName,
                "legalURL": attribution.legalPageURL.absoluteString,
                "logoLight": attribution.combinedMarkLightURL.absoluteString,
                "logoDark": attribution.combinedMarkDarkURL.absoluteString,
            ]
        }
        return result
    }

    private static func current(_ value: CurrentWeather, _ units: WeatherUnits, _ zone: TimeZone) -> [String: Any] {
        var result: [String: Any] = [
            "at": ISODate.format(value.date, in: zone),
            "condition": value.condition.description,
            "symbol": value.symbolName,
            "temperature": units.temperature(value.temperature),
            "feelsLike": units.temperature(value.apparentTemperature),
            "humidity": percent(value.humidity),
            "cloudCover": percent(value.cloudCover),
            "uvIndex": value.uvIndex.value,
            "daylight": value.isDaylight,
            "wind": wind(value.wind, units),
        ]
        // UnitSpeed has no mm/h: meters per second times 3.6 million.
        let rate = value.precipitationIntensity.converted(to: .metersPerSecond).value * 3_600_000
        if rate > 0 { result["precipitationPerHour"] = units.precipitation(Measurement(value: rate, unit: UnitLength.millimeters)) }
        return result
    }

    private static func hour(_ value: HourWeather, _ units: WeatherUnits, _ zone: TimeZone) -> [String: Any] {
        var result: [String: Any] = [
            "at": ISODate.format(value.date, in: zone),
            "condition": value.condition.description,
            "symbol": value.symbolName,
            "temperature": units.temperature(value.temperature),
            "precipitationChance": percent(value.precipitationChance),
        ]
        let amount = units.precipitation(value.precipitationAmount)
        if amount > 0 { result["precipitation"] = amount }
        let wind = units.speed(value.wind.speed)
        if wind >= 30 { result["wind"] = self.wind(value.wind, units) }
        return result
    }

    private static func day(_ value: DayWeather, _ units: WeatherUnits, _ zone: TimeZone) -> [String: Any] {
        var result: [String: Any] = [
            "date": ISODate.day(value.date, in: zone),
            "condition": value.condition.description,
            "symbol": value.symbolName,
            "high": units.temperature(value.highTemperature),
            "low": units.temperature(value.lowTemperature),
            "precipitationChance": percent(value.precipitationChance),
            "uvIndex": value.uvIndex.value,
            "wind": wind(value.wind, units),
        ]
        let amount = units.precipitation(value.precipitationAmount)
        if amount > 0 { result["precipitation"] = amount }
        if let sunrise = value.sun.sunrise { result["sunrise"] = ISODate.format(sunrise, in: zone) }
        if let sunset = value.sun.sunset { result["sunset"] = ISODate.format(sunset, in: zone) }
        return result
    }

    private static func alert(_ value: WeatherAlert) -> [String: Any] {
        var result: [String: Any] = [
            "summary": value.summary,
            "severity": value.severity.rawValue,
            "source": value.source,
            "url": value.detailsURL.absoluteString,
        ]
        if let region = value.region { result["region"] = region }
        return result
    }

    private static func wind(_ value: Wind, _ units: WeatherUnits) -> [String: Any] {
        var result: [String: Any] = ["speed": units.speed(value.speed), "direction": value.compassDirection.abbreviation]
        if let gust = value.gust, units.speed(gust) > units.speed(value.speed) { result["gust"] = units.speed(gust) }
        return result
    }

    private static func percent(_ fraction: Double) -> Int { Int((fraction * 100).rounded()) }

    // MARK: WeatherKit

    private func fetch<T>(_ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch WeatherError.permissionDenied {
            throw Self.notEnabled
        } catch let error as AppleToolError {
            throw error
        } catch {
            // Without the App Service, WeatherKit fails to make its token (WeatherDaemon's JWT authenticator) rather than
            // answering permissionDenied.
            let text = "\(error.localizedDescription) \(error)"
            if text.localizedCaseInsensitiveContains("authentication token") || text.contains("JWTAuthenticator") { throw Self.notEnabled }
            throw AppleToolError("Apple Weather did not answer: \(error.localizedDescription)")
        }
    }

    private static let notEnabled = AppleToolError(
        "Apple Weather is not set up for this app yet: in the Apple Developer portal, the app's ID needs WeatherKit turned on " +
            "under both Capabilities and App Services, and it can take up to 30 minutes to start working. Tell the user; don't retry now."
    )

    private func cached(_ key: String) async -> [String: Any]? {
        guard let data = await cache.value(key) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func store(_ key: String, _ result: [String: Any]) async -> [String: Any] {
        if let data = try? JSONSerialization.data(withJSONObject: result) { await cache.store(key, data) }
        return result
    }
}
#endif
