import CoreGraphics
import Foundation

/// Answers the JS Apple tools (`js/src/app/apple.ts`): one handler per `hostCall` name, JSON in and
/// out. Permission is requested the first time a tool needs it, not at launch.
public final class AppleToolHost: Sendable {
    let calendar = CalendarTools()
    #if os(iOS)
    let health = HealthTools()
    let location = LocationTools()
    let alarms = AlarmTools()
    let weather: WeatherTools
    let music = MusicTools()
    #endif

    public init() {
        #if os(iOS)
        weather = WeatherTools(location: location)
        #endif
    }

    /// Names this host answers; anything else is the caller's.
    public static let handlers: Set<String> = [
        "calendar.query", "calendar.createEvent", "reminders.query", "reminders.lists", "reminders.update", "reminders.create", "reminders.complete", "health.query", "location.current", "photos.search", "alarms.set", "alarms.list", "alarms.cancel",
        "weather.current", "weather.forecast", "music.search", "music.playlistSongs", "music.play", "music.control", "music.status",
    ]

    public func handle(_ name: String, _ json: String) async throws -> String {
        let data = Data(json.utf8)
        let result: Any
        switch name {
        case "calendar.query": result = try await calendar.query(decode(data))
        case "calendar.createEvent": result = try await calendar.createEvent(decode(data))
        case "reminders.lists": result = try await calendar.reminderLists()
        case "reminders.update": result = try await calendar.updateReminder(decode(data))
        case "reminders.query": result = try await calendar.reminders(decode(data))
        case "reminders.create": result = try await calendar.createReminder(decode(data))
        case "reminders.complete": result = try await calendar.completeReminder(decode(data))
        #if os(iOS)
        case "health.query": result = try await health.query(decode(data))
        case "location.current": result = try await location.current(decode(data))
        case "photos.search": return try await PhotoIndex.shared.search(decode(data))
        case "alarms.set": result = try await alarms.set(decode(data))
        case "alarms.list": result = try await alarms.list()
        case "alarms.cancel": result = try await alarms.cancel(decode(data))
        case "weather.current": result = try await weather.current(decode(data))
        case "weather.forecast": result = try await weather.forecast(decode(data))
        case "music.search": result = try await music.search(decode(data))
        case "music.playlistSongs": result = try await music.playlistSongs(decode(data))
        case "music.play": result = try await music.play(decode(data))
        case "music.control": result = try await music.control(decode(data))
        case "music.status": result = try await music.status()
        #endif
        default: throw AppleToolError("No Apple tool handler named \(name)")
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), as: UTF8.self)
    }

    /// Reminder lists' and calendars' colors by title, for the chat's cards of tool results. Empty for what Pi may not
    /// read; never asks for permission.
    public func listColors() -> (reminders: [String: CGColor], calendars: [String: CGColor]) {
        (calendar.colors(.reminder), calendar.colors(.event))
    }

    /// Whether each reminder is done now, by ID, for cards that show an older result. Never asks for permission.
    public func reminderCompletion(_ ids: [String]) -> [String: Bool] {
        calendar.completion(ids)
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw AppleToolError("Invalid arguments: \(error)")
        }
    }
}

public struct AppleToolError: Error, CustomStringConvertible, Sendable {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// ISO 8601 in and out. Accepts a UTC offset or `Z`, with or without fractional seconds, or a bare date
/// (local midnight). Writes local time with its offset, which models read more reliably than UTC.
enum ISODate {
    static func parse(_ text: String, field: String) throws -> Date {
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds]] {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = options
            if let date = formatter.date(from: text) { return date }
        }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = .current
        day.dateFormat = text.count == 16 ? "yyyy-MM-dd'T'HH:mm" : text.count == 19 ? "yyyy-MM-dd'T'HH:mm:ss" : "yyyy-MM-dd"
        if let date = day.date(from: text) { return date }
        throw AppleToolError("\(field) is not an ISO 8601 date: \(text)")
    }

    static func format(_ date: Date, in zone: TimeZone = .current) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = zone
        return formatter.string(from: date)
    }

    /// The calendar date, `yyyy-MM-dd`, in a time zone: a forecast day is the place's day, not the iPhone's.
    static func day(_ date: Date, in zone: TimeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        formatter.timeZone = zone
        return formatter.string(from: date)
    }
}
