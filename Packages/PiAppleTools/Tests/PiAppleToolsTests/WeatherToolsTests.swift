import Foundation
import Testing
@testable import PiAppleTools

struct WeatherToolsTests {
    @Test func cityNamesResolveWithoutMapKit() throws {
        let singapore = try #require(WeatherCities.find("  SINGAPORE "))
        #expect(singapore.countryCode == "SG")
        #expect(singapore.timeZone.identifier == "Asia/Singapore")
        let sanFrancisco = try #require(WeatherCities.find("San Francisco, California"))
        #expect(sanFrancisco.timeZone.identifier == "America/Los_Angeles")
        #expect(WeatherCities.find("Zurich, Switzerland")?.name == "Zürich")
        #expect(WeatherCities.find("New York, NY")?.name == "New York City")
    }

    @Test func cityQualifiersDisambiguateMatches() {
        #expect(WeatherCities.find("Paris")?.countryCode == "FR")
        #expect(WeatherCities.find("Paris, TX, USA")?.region == "Texas")
        #expect(WeatherCities.find("Paris, California") == nil)
        #expect(WeatherCities.find("10 Main Street, Paris") == nil)
    }

    @Test(arguments: [
        ("San Francisco,", "US"), ("Los Angeles, ", "US"), ("Paris, , France", "FR"),
        ("Shanghai, China", "CN"), ("Istanbul, Turkey", "TR"), ("Prague, Czech Republic", "CZ"),
        ("Dubai, UAE", "AE"), ("London, UK", "GB"), ("Toronto, ON", "CA"), ("Sydney, NSW", "AU"),
        ("Cologne", "DE"), ("Hanover", "DE"), ("Mecca", "SA"), ("Medina", "SA"),
        ("Calcutta", "IN"), ("Bruges", "BE"), ("Odessa", "UA"),
    ])
    func cityNamesWithAliasesOrQualifiers(query: String, countryCode: String) {
        #expect(WeatherCities.find(query)?.countryCode == countryCode)
    }

    @Test func commasInsideCityNamesAreSupported() {
        #expect(WeatherCities.find("Mianzhu, Deyang, Sichuan, China")?.name == "Mianzhu, Deyang, Sichuan")
    }

    @Test func cityLabelsOmitRepeatedNames() {
        #expect(WeatherCities.find("Singapore")?.label == nil)
        #expect(WeatherCities.find("Tokyo")?.label == "Japan")
        #expect(WeatherCities.find("San Francisco, CA")?.label == "California, United States")
    }

    @Test func unitsFollowTheMeasurementSystem() {
        let us = WeatherUnits(.us)
        #expect(us.labels == ["temperature": "°F", "speed": "mph", "precipitation": "in"])
        #expect(us.temperature(Measurement(value: 20, unit: .celsius)) == 68)
        #expect(us.precipitation(Measurement(value: 25.4, unit: .millimeters)) == 1)

        let uk = WeatherUnits(.uk)
        #expect(uk.labels == ["temperature": "°C", "speed": "mph", "precipitation": "mm"])

        let metric = WeatherUnits(.metric)
        #expect(metric.labels == ["temperature": "°C", "speed": "km/h", "precipitation": "mm"])
        #expect(metric.temperature(Measurement(value: 68, unit: .fahrenheit)) == 20)
        #expect(metric.speed(Measurement(value: 10, unit: .metersPerSecond)) == 36)
        #expect(metric.precipitation(Measurement(value: 0.123, unit: .centimeters)) == 1.2)
    }

    @Test func spanDefaultsAndClamps() {
        #expect(WeatherSpan(days: nil, hours: nil) == WeatherSpan(days: 5, hours: 12))
        let wide = WeatherSpan(days: 30, hours: 200)
        #expect(wide.days == WeatherSpan.maxDays && wide.hours == WeatherSpan.maxHours)
        let negative = WeatherSpan(days: -1, hours: -3)
        #expect(negative.days == 0 && negative.hours == 0)
    }

    @Test func nearbyPlacesShareACacheEntry() {
        let a = WeatherCache.key("current", latitude: 37.77492, longitude: -122.41942, period: "2026-11-30")
        let b = WeatherCache.key("current", latitude: 37.7711, longitude: -122.4201, period: "2026-11-30")
        let far = WeatherCache.key("current", latitude: 37.80, longitude: -122.41942, period: "2026-11-30")
        #expect(a == b)
        #expect(a != far)
        let span = WeatherSpan(days: 3, hours: 6)
        #expect(WeatherCache.key("forecast", latitude: 1, longitude: 2, span: span, period: "p") != WeatherCache.key("forecast", latitude: 1, longitude: 2, period: "p"))
    }

    @Test func answersFromAnEarlierPeriodAreNotReused() {
        // Ten minutes may cross midnight or the hour; the period in the key keeps the old answer out.
        #expect(WeatherCache.key("current", latitude: 1, longitude: 2, period: "2026-11-30") != WeatherCache.key("current", latitude: 1, longitude: 2, period: "2026-12-01"))
        let span = WeatherSpan(days: 5, hours: 12)
        #expect(WeatherCache.key("forecast", latitude: 1, longitude: 2, span: span, period: "2026-11-30@1796079600") != WeatherCache.key("forecast", latitude: 1, longitude: 2, span: span, period: "2026-11-30@1796083200"))
    }

    @Test func cacheEntriesExpire() async {
        let cache = WeatherCache()
        let start = Date(timeIntervalSince1970: 1_000_000)
        await cache.store("k", Data("1".utf8), now: start)
        #expect(await cache.value("k", now: start.addingTimeInterval(60)) == Data("1".utf8))
        #expect(await cache.value("k", now: start.addingTimeInterval(WeatherCache.lifetime + 1)) == nil)
    }

    @Test func forecastDaysAreThePlacesDays() {
        // 2026-11-30 23:30 UTC is already December 1 in Tokyo.
        let date = Date(timeIntervalSince1970: 1_796_081_400)
        #expect(ISODate.day(date, in: TimeZone(identifier: "UTC")!) == "2026-11-30")
        #expect(ISODate.day(date, in: TimeZone(identifier: "Asia/Tokyo")!) == "2026-12-01")
        #expect(ISODate.format(date, in: TimeZone(identifier: "Asia/Tokyo")!) == "2026-12-01T08:30:00+09:00")
    }
}
