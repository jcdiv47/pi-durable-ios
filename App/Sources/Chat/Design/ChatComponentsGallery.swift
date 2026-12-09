import PiUI
import UIKit

/// Settings › Widgets › Chat Components: the tokens and the pieces the conversation is drawn with, on sample data, in
/// either appearance. Where to look after changing `PiDesign`.
final class ChatComponentsGalleryViewController: UIViewController {
    private let store: ChatStore
    private let router: ChatRouter
    private var dark = false { didSet { applyAppearance() } }
    private var piCard: HostingView?

    init(store: ChatStore, router: ChatRouter) {
        self.store = store
        self.router = router
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Chat Components"
        navigationItem.largeTitleDisplayMode = .never
        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        view.addFilling(scroll)
        let stack = UIStackView(.vertical, spacing: 28, sections())
        scroll.addSubview(stack, pinnedTo: scroll.contentLayoutGuide, insets: .init(top: 16, leading: 16, bottom: 16, trailing: 16))
        stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32).isActive = true
        // Opens in the system's appearance; the button switches.
        dark = traitCollection.userInterfaceStyle == .dark
    }

    private func applyAppearance() {
        overrideUserInterfaceStyle = dark ? .dark : .light
        view.backgroundColor = dark ? .black : .white
        let item = UIBarButtonItem(title: dark ? "Light" : "Dark", image: UIImage(systemName: dark ? "sun.max" : "moon"),
                                   primaryAction: UIAction { [weak self] _ in self?.dark.toggle() })
        navigationItem.rightBarButtonItem = item
        piCard?.update(Self.piCardView(dark: dark))
    }

    // MARK: Sections

    private func sections() -> [UIView] {
        let piCard = HostingView(Self.piCardView(dark: dark))
        piCard.setContentHuggingPriority(.defaultLow, for: .horizontal)
        self.piCard = piCard
        let chips = ToolChipsView()
        chips.set([
            ("1", "web_search", .done),
            ("2", "web_fetch", .done),
            ("3", "ssh_exec", .running),
            ("4", "calendar_create_event", .waiting),
            ("5", "health_query", .failed),
        ])
        let context = ContextCardsView()
        context.set(Self.sources)
        let records = ToolOutputBlockView()
        records.set(output: Self.records, isError: false)
        let sample = ResultCardShellView(source: "Sample", symbol: "sparkles", tint: .systemIndigo, title: "A result card", subtitle: "Header, share, expand",
                                         share: "Sample") { _ in
            UILabel("Apple tool results draw in this frame: Reminders, Calendar, Health, Location, Weather, Music, Web and Photos.",
                    font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel, lines: 0)
        }
        var music: [UIView] = []
        if let search = Self.musicSearch { music.append(MusicSearchCardView(value: search)) }
        if let playback = Self.musicPlayback { music.append(MusicPlaybackCardView(value: playback)) }
        return [
            section("Palette", [AdaptiveGridView(items: Self.swatches.map(Self.swatch), minimum: 92, spacing: 10)]),
            section("Radii and elevation", [UIStackView(.horizontal, spacing: 10, distribution: .fillEqually, Self.radii.map(Self.radius))]),
            section("Status", [UIStackView(.vertical, spacing: 8, alignment: .leading, ToolStatus.allCases.map { status in
                UIStackView(.horizontal, spacing: 8, alignment: .center, [ToolStatusIconView(status: status), UILabel(status.label, font: PiDesign.UIType.label)])
            })]),
            section("Shimmer", [UIStackView(.vertical, spacing: 10, alignment: .leading, Self.shimmerChips())]),
            section("Tool chips", [chips]),
            section("Context cards", [context]),
            section("Diff", [DiffBlockView(Self.diff)]),
            section("Records table", [records]),
            section("Markdown", [MarkdownView(source: Self.markdown)]),
            section("Result card", [sample]),
            section("Weather card", Self.weather.map { [WeatherCardView(value: $0)] } ?? []),
            section("Music cards", music),
            // A card Pi designs (PiUI), drawn with the same tokens as the result card above.
            section("Pi's card", [piCard]),
            section("Context meter", [Self.meter()]),
        ]
    }

    private func section(_ title: String, _ views: [UIView]) -> UIView {
        UIStackView(.vertical, spacing: 10, [UILabel.kicker(title.uppercased())] + views)
    }

    private static func piCardView(dark: Bool) -> FramedSurface {
        FramedSurface(spec: piCard, family: .card, appearance: dark ? .dark : .light, data: ComponentSamples.data, fill: true)
    }

    private static func swatch(_ swatch: (name: String, color: UIColor)) -> UIView {
        let fill = UIView()
        fill.backgroundColor = swatch.color
        fill.layer.cornerRadius = PiDesign.Radius.chip
        fill.layer.cornerCurve = .continuous
        fill.layer.borderWidth = 1
        fill.size(height: 44)
        fill.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: UIView, _) in
            view.layer.borderColor = PiDesign.UIPalette.hairline.resolvedColor(with: view.traitCollection).cgColor
        }
        fill.layer.borderColor = PiDesign.UIPalette.hairline.cgColor
        return UIStackView(.vertical, spacing: 6, [fill, UILabel(swatch.name, font: .monospaced(.caption2), color: .secondaryLabel)])
    }

    private static func radius(_ radius: (name: String, value: CGFloat)) -> UIView {
        let surface = PiSurfaceView(elevation: radius.name == "window" ? .raised : .card, radius: radius.value)
        let label = UILabel(radius.name, font: .monospaced(.caption2), alignment: .center)
        surface.addFilling(label)
        surface.heightAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
        return surface
    }

    private static func shimmerChips() -> [UIView] {
        let brain = UIImageView(symbol: "brain", style: .subheadline, color: .secondaryLabel)
        let thinking = PiChipView(content: UIStackView(.horizontal, spacing: 8, alignment: .center, [brain, ShimmerLabel(text: "Thinking")]))
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        spinner.startAnimating()
        spinner.size(width: 14, height: 14)
        let chevron = UIImageView(symbol: "chevron.right", style: .caption2, weight: .semibold, color: .tertiaryLabel)
        let working = PiChipView(content: UIStackView(.horizontal, spacing: 8, alignment: .center, [
            spinner, ShimmerLabel(text: "Working 12s · 3 steps"), chevron,
        ]))
        let hand = UIImageView(symbol: "hand.raised.fill", style: .subheadline, color: PiDesign.UIPalette.warning)
        let waiting = PiChipView(content: UIStackView(.horizontal, spacing: 8, alignment: .center, [hand, UILabel("Waiting for you", font: PiDesign.UIType.label)]),
                                 tint: PiDesign.UIPalette.warning)
        return [thinking, working, waiting]
    }

    private static func meter() -> UIView {
        let meter = PiMeterView(value: 0.62)
        meter.size(width: 120)
        let slider = UISlider()
        slider.value = 0.62
        slider.addAction(UIAction { [weak meter, weak slider] _ in meter?.value = Double(slider?.value ?? 0) }, for: .valueChanged)
        return UIStackView(.vertical, spacing: 10, [UIStackView(.horizontal, [meter, SpacerView()]), slider])
    }

    // MARK: Samples

    private static let swatches: [(name: String, color: UIColor)] = [
        ("surface", PiDesign.UIPalette.surface),
        ("sunken", PiDesign.UIPalette.sunken),
        ("raised", PiDesign.UIPalette.raised),
        ("hairline", PiDesign.UIPalette.hairlineStrong),
        ("accent", PiDesign.UIPalette.accent),
        ("success", PiDesign.UIPalette.success),
        ("warning", PiDesign.UIPalette.warning),
        ("danger", PiDesign.UIPalette.danger),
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

/// Items in as many equal columns as fit at `minimum` wide (`LazyVGrid` with an adaptive column).
private final class AdaptiveGridView: UIView {
    private let items: [UIView]
    private let minimum: CGFloat
    private let spacing: CGFloat
    private let rows: UIStackView
    private var columns = 0

    init(items: [UIView], minimum: CGFloat, spacing: CGFloat) {
        self.items = items
        self.minimum = minimum
        self.spacing = spacing
        rows = UIStackView(.vertical, spacing: spacing)
        super.init(frame: .zero)
        addFilling(rows)
        arrange(columns: 3)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let fit = max(1, Int((bounds.width + spacing) / (minimum + spacing)))
        if fit != columns { arrange(columns: fit) }
    }

    private func arrange(columns: Int) {
        self.columns = columns
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for start in stride(from: 0, to: items.count, by: columns) {
            let row = Array(items[start ..< min(start + columns, items.count)])
            let padding = (row.count ..< columns).map { _ in UIView() }
            rows.addArrangedSubview(UIStackView(.horizontal, spacing: spacing, alignment: .top, distribution: .fillEqually, row + padding))
        }
    }
}
