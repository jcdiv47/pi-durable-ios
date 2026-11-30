import Foundation

/// An on-device GeoNames index for exact city names, with the most populous match first.
enum WeatherCities {
    struct City: Sendable {
        let name: String
        let latitude: Double
        let longitude: Double
        let countryCode: String
        let regionCode: String
        let region: String
        let timeZone: TimeZone

        private var country: String {
            english.localizedString(forRegionCode: countryCode) ?? countryCode
        }

        var label: String? {
            let city = key(name)
            let parts = [region, country].filter { !$0.isEmpty && key($0) != city }
            return parts.isEmpty ? nil : parts.joined(separator: ", ")
        }

        func matches(_ qualifiers: ArraySlice<String>) -> Bool {
            guard !qualifiers.isEmpty else { return true }
            var names = [region, regionCode, country, countryCode]
            if let localizedCountry = Locale.current.localizedString(forRegionCode: countryCode) {
                names.append(localizedCountry)
            }
            names.append(contentsOf: countryAliases[countryCode] ?? [])
            let keys = Set(names.map(key).filter { !$0.isEmpty })
            return qualifiers.allSatisfy(keys.contains)
        }
    }

    private static let english = Locale(identifier: "en")
    private static let countryAliases = [
        "AE": ["UAE"],
        "CI": ["Ivory Coast"],
        "CN": ["China"],
        "CZ": ["Czech Republic"],
        "GB": ["UK"],
        "KR": ["Korea", "Republic of Korea"],
        "MM": ["Myanmar", "Burma"],
        "MO": ["Macau"],
        "TR": ["Turkey"],
        "US": ["USA", "United States of America"],
    ]

    private static let index: [String: [City]] = {
        guard let url = Bundle.module.url(forResource: "WeatherCities", withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return [:] }

        var index: [String: [City]] = [:]
        for line in text.split(separator: "\n").dropFirst() {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 8,
                  let latitude = Double(fields[2]), let longitude = Double(fields[3]),
                  let timeZone = TimeZone(identifier: String(fields[7]))
            else { continue }
            let city = City(name: String(fields[0]), latitude: latitude, longitude: longitude,
                            countryCode: String(fields[4]), regionCode: String(fields[5]),
                            region: String(fields[6]), timeZone: timeZone)
            let names = [city.name] + fields[1].split(separator: "|").map(String.init)
            for name in Set(names.map { nameParts($0).joined(separator: ", ") }) where !name.isEmpty {
                index[name, default: []].append(city)
            }
        }
        return index
    }()

    static func find(_ query: String) -> City? {
        let parts = nameParts(query)
        // Try the longest name first because some names contain commas.
        for end in parts.indices.reversed() {
            let name = parts[...end].joined(separator: ", ")
            if let city = index[name]?.first(where: { $0.matches(parts.dropFirst(end + 1)) }) {
                return city
            }
        }
        return nil
    }

    private static func nameParts(_ text: String) -> [String] {
        text.split(separator: ",").map { key(String($0)) }.filter { !$0.isEmpty }
    }

    private static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: english)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}
