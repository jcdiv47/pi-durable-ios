import PiUI
import SwiftUI

/// Settings › Widgets › Chat Components: the tokens and the pieces the conversation is drawn with, on sample data, in
/// either appearance. Where to look after changing `PiDesign`.
struct ChatComponentsGallery: View {
    @State private var dark = false
    @State private var meter = 0.62
    @Environment(\.colorScheme) private var systemScheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                section("Palette") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 10) {
                        ForEach(Self.swatches, id: \.name) { swatch in
                            VStack(alignment: .leading, spacing: 6) {
                                RoundedRectangle(cornerRadius: PiDesign.Radius.chip, style: .continuous)
                                    .fill(swatch.color)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: PiDesign.Radius.chip, style: .continuous)
                                            .strokeBorder(PiDesign.Palette.hairline, lineWidth: 1)
                                    }
                                    .frame(height: 44)
                                Text(swatch.name).font(.caption2.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                section("Radii and elevation") {
                    HStack(spacing: 10) {
                        ForEach(Self.radii, id: \.name) { radius in
                            Text(radius.name)
                                .font(.caption2.monospaced())
                                .frame(maxWidth: .infinity, minHeight: 56)
                                .piSurface(radius.name == "window" ? .raised : .card, radius: radius.value)
                        }
                    }
                }
                section("Status") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(ToolStatus.allCases, id: \.self) { status in
                            HStack(spacing: 8) {
                                ToolStatusIcon(status: status)
                                Text(status.label).font(PiDesign.Typeface.label)
                            }
                        }
                    }
                }
                section("Shimmer") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "brain")
                            ShimmerText(text: "Thinking")
                        }
                        .font(PiDesign.Typeface.label)
                        .foregroundStyle(.secondary)
                        .piChip()
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.mini)
                            ShimmerText(text: "Working 12s · 3 steps")
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .font(PiDesign.Typeface.label)
                        .foregroundStyle(.secondary)
                        .piChip()
                        HStack(spacing: 8) {
                            Image(systemName: "hand.raised.fill").foregroundStyle(PiDesign.Palette.warning)
                            Text("Waiting for you")
                        }
                        .font(PiDesign.Typeface.label)
                        .piChip(tint: PiDesign.Palette.warning)
                    }
                }
                section("Tool chips") {
                    ToolChips(chips: [
                        ("1", "web_search", .done),
                        ("2", "web_fetch", .done),
                        ("3", "ssh_exec", .running),
                        ("4", "calendar_create_event", .waiting),
                        ("5", "health_query", .failed),
                    ])
                }
                section("Context cards") {
                    ContextCards(sources: Self.sources)
                }
                section("Diff") {
                    DiffView(Self.diff)
                }
                section("Records table") {
                    ToolOutputView(output: Self.records, isError: false)
                }
                section("Markdown") {
                    MarkdownText(source: Self.markdown)
                }
                section("Result card") {
                    ResultCardShell(source: "Sample", symbol: "sparkles", tint: .indigo, title: "A result card", subtitle: "Header, share, expand", share: "Sample") { _ in
                        Text("Apple tool results draw in this frame: Reminders, Calendar, Health, Location, Weather, Music, Web and Photos.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                section("Weather card") {
                    if let weather = Self.weather { WeatherCard(value: weather) }
                }
                section("Music cards") {
                    if let search = Self.musicSearch { MusicSearchCard(value: search) }
                    if let playback = Self.musicPlayback { MusicPlaybackCard(value: playback) }
                }
                section("Pi's card") {
                    // A card Pi designs (PiUI), drawn with the same tokens as the result card above.
                    FramedSurface(spec: Self.piCard, family: .card, appearance: dark ? .dark : .light, data: ComponentSamples.data, fill: true)
                }
                section("Context meter") {
                    VStack(alignment: .leading, spacing: 10) {
                        PiMeter(value: meter).frame(width: 120)
                        Slider(value: $meter, in: 0 ... 1)
                    }
                }
            }
            .padding()
        }
        .navigationTitle("Chat Components")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(dark ? "Light" : "Dark", systemImage: dark ? "sun.max" : "moon") { dark.toggle() }
            }
        }
        .environment(\.colorScheme, dark ? .dark : .light)
        .background(dark ? Color.black : Color.white)
        .onAppear { dark = systemScheme == .dark }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).piKicker()
            content()
        }
    }

    // MARK: Samples

    private static let swatches: [(name: String, color: Color)] = [
        ("surface", PiDesign.Palette.surface),
        ("sunken", PiDesign.Palette.sunken),
        ("raised", PiDesign.Palette.raised),
        ("hairline", PiDesign.Palette.hairlineStrong),
        ("accent", PiDesign.Palette.accent),
        ("success", PiDesign.Palette.success),
        ("warning", PiDesign.Palette.warning),
        ("danger", PiDesign.Palette.danger),
    ]

    private static let radii: [(name: String, value: CGFloat)] = [
        ("chip", PiDesign.Radius.chip),
        ("control", PiDesign.Radius.control),
        ("card", PiDesign.Radius.card),
        ("window", PiDesign.Radius.window),
    ]

    private static let sources = [
        ContextSource(id: "1", kind: "Skill", title: "trip-planner", subtitle: "Instructions", symbol: "book.closed.fill", tint: .systemIndigo, url: nil),
        ContextSource(id: "2", kind: "Skill file", title: "packing.md", subtitle: "trip-planner", symbol: "doc.text.fill", tint: .systemIndigo, url: nil),
        ContextSource(id: "3", kind: "Web page", title: "developer.apple.com", subtitle: "/documentation/swiftui", symbol: "globe", tint: .systemTeal, url: URL(string: "https://developer.apple.com/documentation/swiftui")),
    ]

    private static let diff = """
    diff --git a/Sources/Greeting.swift b/Sources/Greeting.swift
    --- a/Sources/Greeting.swift
    +++ b/Sources/Greeting.swift
    @@ -3,6 +3,7 @@ import Foundation
     struct Greeting {
         let name: String
    -    var text: String { "Hello, " + name }
    +    var text: String { "Hello, \\(name)!" }
    +    var short: String { "Hi" }
     }
    """

    /// A `weather_forecast`-shaped result with current conditions and an alert, so every part of the card draws.
    private static let weather: WeatherResult? = {
        let json = """
        {"place":{"name":"Golden Gate Park","city":"San Francisco, CA","timeZone":"America/Los_Angeles"},
         "units":{"temperature":"°F","speed":"mph","precipitation":"in"},
         "current":{"condition":"Partly Cloudy","symbol":"cloud.sun.fill","temperature":61,"feelsLike":58,"humidity":72,"uvIndex":3,
                    "wind":{"speed":12,"direction":"W"}},
         "today":{"date":"2026-11-30","condition":"Partly Cloudy","symbol":"cloud.sun.fill","high":64,"low":52,"precipitationChance":10},
         "alerts":[{"summary":"Wind Advisory until 6 PM","severity":"moderate","source":"National Weather Service"}],
         "hourly":[
          {"at":"2026-11-30T12:00:00-08:00","symbol":"cloud.sun.fill","temperature":61,"precipitationChance":10},
          {"at":"2026-11-30T13:00:00-08:00","symbol":"cloud.sun.fill","temperature":63,"precipitationChance":10},
          {"at":"2026-11-30T14:00:00-08:00","symbol":"cloud.fill","temperature":63,"precipitationChance":20},
          {"at":"2026-11-30T15:00:00-08:00","symbol":"cloud.drizzle.fill","temperature":60,"precipitationChance":40},
          {"at":"2026-11-30T16:00:00-08:00","symbol":"cloud.rain.fill","temperature":58,"precipitationChance":70},
          {"at":"2026-11-30T17:00:00-08:00","symbol":"cloud.rain.fill","temperature":56,"precipitationChance":60},
          {"at":"2026-11-30T18:00:00-08:00","symbol":"cloud.moon.fill","temperature":55,"precipitationChance":20}],
         "daily":[
          {"date":"2026-11-30","condition":"Rain","symbol":"cloud.rain.fill","high":64,"low":52,"precipitationChance":70},
          {"date":"2026-12-01","condition":"Mostly Sunny","symbol":"sun.max.fill","high":66,"low":50,"precipitationChance":0},
          {"date":"2026-12-02","condition":"Cloudy","symbol":"cloud.fill","high":60,"low":49,"precipitationChance":10},
          {"date":"2026-12-03","condition":"Showers","symbol":"cloud.heavyrain.fill","high":57,"low":47,"precipitationChance":80},
          {"date":"2026-12-04","condition":"Partly Cloudy","symbol":"cloud.sun.fill","high":59,"low":45,"precipitationChance":20},
          {"date":"2026-12-05","condition":"Sunny","symbol":"sun.max.fill","high":62,"low":46,"precipitationChance":0}]}
        """
        return try? JSONDecoder().decode(WeatherResult.self, from: Data(json.utf8))
    }()

    /// A `music_search` result with every kind, more songs than the card shows (so it expands) and one library item without artwork.
    private static let musicSearch: MusicSearchResult? = {
        let json = """
        {"query":"radiohead","source":"catalog",
         "songs":[
          {"id":"catalog:song:1","kind":"song","title":"Weird Fishes/Arpeggi","artist":"Radiohead","album":"In Rainbows","seconds":318},
          {"id":"catalog:song:2","kind":"song","title":"Everything In Its Right Place","artist":"Radiohead","album":"Kid A","seconds":251},
          {"id":"catalog:song:3","kind":"song","title":"Paranoid Android","artist":"Radiohead","album":"OK Computer","seconds":387},
          {"id":"catalog:song:4","kind":"song","title":"Reckoner","artist":"Radiohead","album":"In Rainbows","seconds":290}],
         "albums":[{"id":"catalog:album:5","kind":"album","title":"OK Computer","artist":"Radiohead","year":1997,"tracks":12}],
         "artists":[{"id":"catalog:artist:6","kind":"artist","title":"Radiohead"}],
         "playlists":[{"id":"catalog:playlist:7","kind":"playlist","title":"Radiohead Essentials","curator":"Apple Music Alternative"}]}
        """
        return try? JSONDecoder().decode(MusicSearchResult.self, from: Data(json.utf8))
    }()

    /// What `music_play` returns after starting an album on shuffle.
    private static let musicPlayback: MusicPlaybackResult? = {
        let json = """
        {"playing":{"id":"catalog:album:5","kind":"album","title":"OK Computer","artist":"Radiohead"},
         "nowPlaying":{"status":"playing","title":"Paranoid Android","artist":"Radiohead","album":"OK Computer","shuffle":true}}
        """
        return try? JSONDecoder().decode(MusicPlaybackResult.self, from: Data(json.utf8))
    }()

    private static let records = """
    [{"host":"nas","load":0.42,"disk":"71%","up":true},{"host":"pi-hole","load":0.08,"disk":"23%","up":true},{"host":"backup","load":null,"disk":"—","up":false}]
    """

    /// Header, stats, a checklist, a badge and buttons from the catalog's sample slots, as one chat card.
    private static let piCard: SurfaceSpec = {
        let slots = ["Header", "StatGrid", "Checklist", "Badge", "ActionRow"].compactMap(ComponentSamples.slot)
        return SurfaceSpec(["schema": 1, "title": "Sample", "surface": "card", "families": ["card"], "slots": .array(slots)])
    }()

    private static let markdown = """
    | Model | Context | Price |
    |:--|--:|--:|
    | Flash | 128K | $0.10 |
    | Pro | 1M | $1.25 |

    ```swift
    let total = buckets.reduce(0, +)
    ```
    """
}

// MIGRATION BRIDGE: replaced by the UIKit screen.
final class ChatComponentsGalleryViewController: SwiftUIScreen {
    init(store: ChatStore, router: ChatRouter) { super.init(router: router, ChatComponentsGallery()) }
    @MainActor required dynamic init?(coder: NSCoder) { fatalError() }
}
