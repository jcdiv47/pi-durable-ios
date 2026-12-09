import Charts
import MapKit
import PiUI
import SwiftUI
import UIKit

// Native cards for Apple tool and web search results (weather in WeatherCard.swift, music in MusicCard.swift, photos in
// PhotosCard.swift), drawn under a run's "Worked" row. They read the result's parsed output (`cardTools` in
// js/src/app/display.ts); a result without one, or one that does not decode, shows no card. UIKit throughout, except the
// Health card's chart: Swift Charts has no UIKit API, so it is hosted.

/// What a tool result shows as a card.
enum ResultCardContent: Equatable {
    case reminders(title: String, [ReminderRow], truncated: Bool)
    case events(title: String, [EventRow], days: Bool)
    case location(LocationResult)
    case health(HealthResult)
    case web(WebSearchResult)
    case photos(PhotosResult)
    case weather(WeatherResult)
    case musicSearch(MusicSearchResult)
    case musicPlayback(MusicPlaybackResult)

    init?(call: ToolCallItem, result: DisplayItem) {
        guard result.isError != true, let data = result.data else { return nil }
        let args = (try? JSONSerialization.jsonObject(with: Data(call.arguments.utf8))) as? [String: Any] ?? [:]
        switch result.toolName {
        case "reminders_query":
            guard let value = data.decoded(RemindersResult.self) else { return nil }
            self = .reminders(title: Self.remindersTitle(args), value.reminders, truncated: value.truncated ?? false)
        case "reminders_create":
            guard let reminder = data.decoded(OneReminder.self)?.reminder else { return nil }
            self = .reminders(title: "Added to \(reminder.list?.isEmpty == false ? reminder.list! : "Reminders")", [reminder], truncated: false)
        case "reminders_update":
            guard let reminder = data.decoded(OneReminder.self)?.reminder else { return nil }
            self = .reminders(title: "Updated in \(reminder.list ?? "Reminders")", [reminder], truncated: false)
        case "reminders_complete":
            guard let reminder = data.decoded(OneReminder.self)?.reminder else { return nil }
            self = .reminders(title: reminder.completed == true ? "Completed" : "Not done", [reminder], truncated: false)
        case "calendar_query":
            guard let value = data.decoded(EventsResult.self) else { return nil }
            let start = (args["start"] as? String).flatMap(ISODate.date)
            let end = (args["end"] as? String).flatMap(ISODate.date)
            self = .events(title: Self.rangeTitle(start, end), value.events, days: Self.spansDays(start, end))
        case "calendar_create_event":
            guard let event = data.decoded(OneEvent.self)?.event else { return nil }
            self = .events(title: "Added to \(event.calendar?.isEmpty == false ? event.calendar! : "Calendar")", [event], days: false)
        case "location_current":
            guard let value = data.decoded(LocationResult.self) else { return nil }
            self = .location(value)
        case "weather_current", "weather_forecast":
            guard let value = data.decoded(WeatherResult.self), value.current != nil || value.hourly?.isEmpty == false || value.daily?.isEmpty == false else { return nil }
            self = .weather(value)
        case "music_search":
            guard let value = data.decoded(MusicSearchResult.self) else { return nil }
            self = .musicSearch(value)
        case "music_play", "music_control", "music_now_playing":
            guard let value = data.decoded(MusicPlaybackResult.self) else { return nil }
            self = .musicPlayback(value)
        case "health_query":
            guard let value = data.decoded(HealthResult.self), !value.buckets.isEmpty else { return nil }
            self = .health(value)
        case "web_search":
            guard let value = data.decoded(WebSearchResult.self), !value.results.isEmpty else { return nil }
            self = .web(value)
        case "photos_search":
            guard let value = data.decoded(PhotosResult.self) else { return nil }
            self = .photos(value)
        default:
            return nil
        }
    }

    private static func remindersTitle(_ args: [String: Any]) -> String {
        if let list = args["list"] as? String, !list.isEmpty { return list }
        if let due = (args["dueBefore"] as? String).flatMap(ISODate.date) {
            let calendar = Calendar.current
            // "Before tomorrow" is today, which is what a model asks for "due today".
            if due <= calendar.startOfDay(for: .now).addingTimeInterval(86_400 + 60) { return "Today" }
            if due <= calendar.startOfDay(for: .now).addingTimeInterval(2 * 86_400 + 60) { return "Through tomorrow" }
            return "Due by \(due.formatted(.dateTime.month(.abbreviated).day()))"
        }
        return args["includeCompleted"] as? Bool == true ? "All reminders" : "Open reminders"
    }

    private static func rangeTitle(_ start: Date?, _ end: Date?) -> String {
        guard let start else { return "Events" }
        let calendar = Calendar.current
        let lastDay = end.map { $0.addingTimeInterval(-1) } ?? start
        if calendar.isDate(start, inSameDayAs: lastDay) {
            if calendar.isDateInToday(start) { return "Today" }
            if calendar.isDateInTomorrow(start) { return "Tomorrow" }
            if calendar.isDateInYesterday(start) { return "Yesterday" }
            return start.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        }
        return "\(start.formatted(.dateTime.month(.abbreviated).day())) – \(lastDay.formatted(.dateTime.month(.abbreviated).day()))"
    }

    private static func spansDays(_ start: Date?, _ end: Date?) -> Bool {
        guard let start, let end else { return true }
        return !Calendar.current.isDate(start, inSameDayAs: end.addingTimeInterval(-1))
    }
}

/// A tool result's native card (reminders, events, a place, health, web results, photos, weather, music), filling the
/// column. Setting the same content again keeps the card as it is.
final class ResultCardView: UIView {
    let store: ChatStore
    private(set) var content: ResultCardContent
    private var card: UIView

    init(content: ResultCardContent, store: ChatStore) {
        self.content = content
        self.store = store
        card = Self.card(content, store: store)
        super.init(frame: .zero)
        addFilling(card)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ content: ResultCardContent) {
        guard content != self.content else { return }
        self.content = content
        card.removeFromSuperview()
        card = Self.card(content, store: store)
        addFilling(card)
    }

    private static func card(_ content: ResultCardContent, store: ChatStore) -> UIView {
        switch content {
        case let .reminders(title, rows, truncated): RemindersCardView(title: title, rows: rows, truncated: truncated, store: store)
        case let .events(title, rows, days): EventsCardView(title: title, rows: rows, days: days, store: store)
        case let .location(value): LocationCardView(value: value)
        case let .health(value): HealthCardView(value: value)
        case let .web(value): WebSearchCardView(value: value)
        case let .photos(value): PhotosCardView(value: value)
        case let .weather(value): WeatherCardView(value: value)
        case let .musicSearch(value): MusicSearchCardView(value: value)
        case let .musicPlayback(value): MusicPlaybackCardView(value: value)
        }
    }
}

// MARK: Shell

/// The frame every card shares: where it came from, a title, Share, and Expand when the content is cut short in the
/// chat. `content(true)` is the expanded sheet's; each call makes a new view, so content that follows the store reads
/// it itself (in `updateProperties()`).
final class ResultCardShellView: PiSurfaceView {
    typealias Content = @MainActor (_ expanded: Bool) -> UIView

    private let source: String
    private let symbol: String
    private let tint: UIColor
    private let title: String
    private let subtitle: String?
    private let share: String
    private let expandable: Bool
    private let content: Content
    /// Share and Expand, hidden while the card is open in its sheet.
    private var buttons: [UIView] = []

    init(source: String, symbol: String, tint: UIColor, title: String, subtitle: String? = nil, share: String, expandable: Bool = false,
         content: @escaping Content) {
        self.source = source
        self.symbol = symbol
        self.tint = tint
        self.title = title
        self.subtitle = subtitle
        self.share = share
        self.expandable = expandable
        self.content = content
        super.init(elevation: .card, radius: PiDesign.Radius.card)
        let stack = UIStackView(.vertical, spacing: 12, [header(expanded: false), content(false)])
        let inset = PiDesign.Space.l
        addSubview(stack, insets: .init(top: inset, leading: inset, bottom: inset, trailing: inset))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func header(expanded: Bool) -> UIView {
        let kicker = IconLabel(source.uppercased(), symbol: symbol, font: PiDesign.UIType.kicker, color: tint, spacing: 4)
        kicker.label.attributedText = NSAttributedString(string: source.uppercased(), attributes: [
            .kern: PiDesign.Typeface.kickerTracking, .font: PiDesign.UIType.kicker, .foregroundColor: tint,
        ])
        var texts: [UIView] = [kicker, UILabel(title, font: .preferred(.title3, weight: .semibold), lines: 0)]
        if let subtitle {
            texts.append(UILabel(subtitle, font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel, lines: 0))
        }
        var row: [UIView] = [UIStackView(.vertical, spacing: 3, alignment: .leading, texts), SpacerView()]
        if !expanded {
            let shareButton = Self.circleButton("square.and.arrow.up", label: "Share")
            shareButton.addAction(UIAction { [weak self, weak shareButton] _ in
                guard let self, let controller = owningViewController else { return }
                ShareSheet.present([share], from: controller, source: shareButton)
            }, for: .primaryActionTriggered)
            buttons = [shareButton]
            if expandable {
                let expandButton = Self.circleButton("arrow.up.left.and.arrow.down.right", label: "Expand")
                expandButton.addAction(UIAction { [weak self] _ in self?.expand() }, for: .primaryActionTriggered)
                buttons.append(expandButton)
            }
            row += buttons
        }
        return UIStackView(.horizontal, spacing: 8, alignment: .top, row)
    }

    /// A small round Liquid Glass button with a symbol.
    private static func circleButton(_ symbol: String, label: String) -> UIButton {
        var config = UIButton.Configuration.glass()
        config.image = UIImage(systemName: symbol)
        config.preferredSymbolConfigurationForImage = .init(textStyle: .footnote)
        config.buttonSize = .small
        config.cornerStyle = .capsule
        config.contentInsets = .init(top: 6, leading: 6, bottom: 6, trailing: 6)
        let button = UIButton(configuration: config)
        button.accessibilityLabel = label
        button.size(width: 32, height: 32)
        return button
    }

    private func expand() {
        guard let presenter = owningViewController?.topPresented else { return }
        let sheet = ResultCardSheetController(header: header(expanded: true), content: content(true)) { [weak self] in
            self?.buttons.forEach { $0.isHidden = false }
        }
        let navigation = UINavigationController(rootViewController: sheet)
        navigation.sheetPresentationController?.detents = [.medium(), .large()]
        buttons.forEach { $0.isHidden = true }
        presenter.present(navigation, animated: true)
    }
}

/// A card opened in a sheet: its header and full content, scrolling, with Done.
private final class ResultCardSheetController: UIViewController {
    private let header: UIView
    private let content: UIView
    private let dismissed: () -> Void

    init(header: UIView, content: UIView, dismissed: @escaping () -> Void) {
        self.header = header
        self.content = content
        self.dismissed = dismissed
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        view.addFilling(scroll)
        let stack = UIStackView(.vertical, spacing: 12, [header, content])
        scroll.addSubview(stack, pinnedTo: scroll.contentLayoutGuide, insets: .init(top: 16, leading: 16, bottom: 16, trailing: 16))
        stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32).isActive = true
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if navigationController?.isBeingDismissed ?? isBeingDismissed { dismissed() }
    }
}

// MARK: Reminders

struct ReminderRow: Decodable, Hashable {
    /// Missing in results from before M4; such a row cannot be ticked off.
    let id: String?
    let title: String
    let completed: Bool?
    let list: String?
    let due: String?
    /// EventKit's: 0 none, 1–4 high, 5 medium, 6–9 low.
    let priority: Int?
}

private struct RemindersResult: Decodable {
    let reminders: [ReminderRow]
    let truncated: Bool?
}

private struct OneReminder: Decodable { let reminder: ReminderRow }

/// Reminders, grouped by list in the lists' colors; each can be ticked off (or back on) from the card.
final class RemindersCardView: UIView {
    private let rows: [ReminderRow]
    private let store: ChatStore
    static let shown = 6

    init(title: String, rows: [ReminderRow], truncated: Bool, store: ChatStore) {
        self.rows = rows
        self.store = store
        super.init(frame: .zero)
        let shell = ResultCardShellView(
            source: "Reminders",
            symbol: "checklist",
            tint: .systemOrange,
            title: title,
            subtitle: rows.count < 2 ? nil : "\(rows.count)\(truncated ? "+" : "") reminders",
            share: rows.map { "• \($0.title)\(Self.due($0).map { " (\($0))" } ?? "")" }.joined(separator: "\n"),
            expandable: rows.count > Self.shown
        ) { expanded in
            RemindersListView(title: title, rows: rows, expanded: expanded, store: store)
        }
        addFilling(shell)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        store.loadListColors()
        store.loadReminderStates(rows.compactMap(\.id))
    }

    static func due(_ row: ReminderRow) -> String? { row.due.flatMap(ISODate.date).map { ISODate.relative($0) } }
}

/// A reminders card's rows, following the lists' colors and what was ticked off since.
private final class RemindersListView: UIView {
    private let store: ChatStore
    private var headers: [(list: String, label: UILabel)] = []
    private var rowViews: [ReminderRowView] = []

    init(title: String, rows: [ReminderRow], expanded: Bool, store: ChatStore) {
        self.store = store
        super.init(frame: .zero)
        let shown = RemindersCardView.shown
        let visible = expanded ? rows : Array(rows.prefix(shown))
        // List names head their rows unless there is one list and the title names it.
        let showsLists = Set(rows.map { $0.list ?? "" }).count > 1 || !title.contains(rows.first?.list ?? "")
        var views: [UIView] = []
        for group in Self.groups(visible) {
            var groupViews: [UIView] = []
            if showsLists {
                let label = UILabel.kicker(group.list.uppercased(), color: .systemOrange)
                headers.append((group.list, label))
                groupViews.append(label)
            }
            for row in group.rows {
                let view = ReminderRowView(row: row) { [weak store] done in
                    guard let store, let id = row.id else { return }
                    Task { await store.setReminder(id, done: !done) }
                }
                rowViews.append(view)
                groupViews.append(view)
            }
            views.append(UIStackView(.vertical, spacing: 8, groupViews))
        }
        if rows.isEmpty {
            views.append(UILabel("No reminders.", color: .secondaryLabel))
        } else if !expanded, rows.count > shown {
            views.append(UILabel("\(rows.count - shown) more", font: .preferredFont(forTextStyle: .footnote), color: .secondaryLabel))
        }
        addFilling(UIStackView(.vertical, spacing: 10, views))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateProperties() {
        super.updateProperties()
        let colors = store.listColors?.reminders
        let done = store.reminderDone
        for header in headers { header.label.textColor = colors?[header.list] ?? .systemOrange }
        for view in rowViews {
            let row = view.row
            view.update(done: row.id.flatMap { done[$0] } ?? row.completed ?? false, color: colors?[row.list ?? ""] ?? .systemOrange)
        }
    }

    private static func groups(_ rows: [ReminderRow]) -> [(list: String, rows: [ReminderRow])] {
        var order: [String] = []
        var byList: [String: [ReminderRow]] = [:]
        for row in rows {
            let list = row.list ?? ""
            if byList[list] == nil { order.append(list) }
            byList[list, default: []].append(row)
        }
        return order.map { ($0, byList[$0]!) }
    }
}

/// A reminder: its check, title (with priority marks) and due date; a menu to tick it or copy its title.
private final class ReminderRowView: UIView, UIContextMenuInteractionDelegate {
    let row: ReminderRow
    private let check = SymbolControl(style: .title3)
    private let titleLabel = UILabel(lines: 0)
    private let dueLabel = UILabel(font: .preferredFont(forTextStyle: .subheadline), lines: 0)
    private var done: Bool?
    private var color: UIColor = .systemOrange
    private let toggle: (_ done: Bool) -> Void

    init(row: ReminderRow, toggle: @escaping (_ done: Bool) -> Void) {
        self.row = row
        self.toggle = toggle
        super.init(frame: .zero)
        check.isEnabled = row.id != nil
        check.addAction(UIAction { [weak self] _ in self?.toggle(self?.done ?? false) }, for: .primaryActionTriggered)
        var texts: [UIView] = [titleLabel]
        if RemindersCardView.due(row) != nil { texts.append(dueLabel) }
        let stack = UIStackView(.horizontal, spacing: 12, alignment: .firstBaseline, [check, UIStackView(.vertical, spacing: 2, texts)])
        addFilling(stack)
        addInteraction(UIContextMenuInteraction(delegate: self))
        update(done: row.completed ?? false, color: color)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(done: Bool, color: UIColor) {
        guard done != self.done || color != self.color else { return }
        let changed = self.done != nil && done != self.done
        self.done = done
        self.color = color
        check.set(done ? "checkmark.circle.fill" : "circle", tint: done ? color : .secondaryLabel, animated: changed)
        check.accessibilityLabel = done ? "Mark not done" : "Mark done"
        let render = { [self] in
            let text = NSMutableAttributedString()
            let font = UIFont.preferredFont(forTextStyle: .body)
            if let marks = Self.priorityMarks(row.priority) {
                text.append(NSAttributedString(string: marks, attributes: [.font: font.bold(), .foregroundColor: UIColor.systemOrange]))
            }
            text.append(NSAttributedString(string: row.title, attributes: [.font: font, .foregroundColor: done ? UIColor.secondaryLabel : .label]))
            if done { text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: NSRange(location: 0, length: text.length)) }
            titleLabel.attributedText = text
            let overdue = !done && (row.due.flatMap(ISODate.date).map { $0 < .now } ?? false)
            dueLabel.text = RemindersCardView.due(row)
            dueLabel.textColor = overdue ? .systemRed : .secondaryLabel
        }
        if changed, !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: self, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction], animations: render)
        } else {
            render()
        }
    }

    private static func priorityMarks(_ priority: Int?) -> String? {
        guard let priority, priority > 0 else { return nil }
        return priority < 5 ? "!!! " : priority == 5 ? "!! " : "! "
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            guard let self else { return nil }
            let done = done ?? false
            var actions: [UIMenuElement] = []
            if row.id != nil {
                actions.append(UIAction(title: done ? "Mark not done" : "Mark done", image: UIImage(systemName: done ? "circle" : "checkmark.circle")) { [weak self] _ in
                    self?.toggle(done)
                })
            }
            let title = row.title
            actions.append(UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { _ in UIPasteboard.general.string = title })
            return UIMenu(children: actions)
        })
    }
}

/// A plain button showing one symbol, which changes with the symbol's replace effect. Aligns on the symbol's baseline.
final class SymbolControl: UIControl {
    let imageView = UIImageView()

    init(style: UIFont.TextStyle) {
        super.init(frame: .zero)
        imageView.preferredSymbolConfiguration = .init(textStyle: style)
        imageView.adjustsImageSizeForAccessibilityContentSizeCategory = true
        imageView.hugging(.horizontal).hugging(.vertical)
        addFilling(imageView)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var forFirstBaselineLayout: UIView { imageView }
    override var forLastBaselineLayout: UIView { imageView }

    func set(_ symbol: String, tint: UIColor, animated: Bool) {
        imageView.tintColor = tint
        guard let image = UIImage(systemName: symbol) else { return }
        if animated { imageView.setSymbolImage(image, contentTransition: .replace) } else { imageView.image = image }
    }

    override var isHighlighted: Bool {
        didSet { imageView.alpha = isHighlighted ? 0.6 : 1 }
    }

    override var isEnabled: Bool {
        didSet { accessibilityTraits = isEnabled ? .button : [.button, .notEnabled] }
    }
}

// MARK: Calendar

struct EventRow: Decodable, Hashable {
    let title: String
    let start: String
    let end: String
    let allDay: Bool?
    let calendar: String?
    let location: String?
}

private struct EventsResult: Decodable {
    let events: [EventRow]
    let truncated: Bool?
}

private struct OneEvent: Decodable { let event: EventRow }

/// Events with their calendars' colors; grouped under each day when the range spans days.
final class EventsCardView: UIView {
    private let store: ChatStore
    static let shown = 6

    init(title: String, rows: [EventRow], days: Bool, store: ChatStore) {
        self.store = store
        super.init(frame: .zero)
        let time = { (row: EventRow) in Self.time(row, days: days, title: title) }
        let shell = ResultCardShellView(
            source: "Calendar",
            symbol: "calendar",
            tint: .systemRed,
            title: title,
            subtitle: rows.count < 2 ? nil : "\(rows.count) events",
            share: rows.map { "• \($0.title), \(time($0))" }.joined(separator: "\n"),
            expandable: rows.count > Self.shown
        ) { expanded in
            EventsListView(rows: rows, days: days, expanded: expanded, store: store, time: time)
        }
        addFilling(shell)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { store.loadListColors() }
    }

    static func day(_ row: EventRow) -> String? {
        ISODate.date(row.start).map { Calendar.current.isDateInToday($0) ? "Today" : $0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
    }

    private static func time(_ row: EventRow, days: Bool, title: String) -> String {
        if row.allDay == true { return "All day" }
        guard let start = ISODate.date(row.start) else { return row.start }
        let startText = days || title.contains("Added") ? ISODate.relative(start) : start.formatted(date: .omitted, time: .shortened)
        guard let end = ISODate.date(row.end), end > start else { return startText }
        return "\(startText) – \(end.formatted(date: .omitted, time: .shortened))"
    }
}

/// An events card's rows, each with a bar in its calendar's color.
private final class EventsListView: UIView {
    private let store: ChatStore
    private var bars: [(calendar: String, bar: UIView)] = []

    init(rows: [EventRow], days: Bool, expanded: Bool, store: ChatStore, time: (EventRow) -> String) {
        self.store = store
        super.init(frame: .zero)
        let shown = EventsCardView.shown
        let visible = expanded ? rows : Array(rows.prefix(shown))
        let stack = UIStackView(.vertical, spacing: 10)
        for (index, row) in visible.enumerated() {
            if days, let day = EventsCardView.day(row), index == 0 || EventsCardView.day(visible[index - 1]) != day {
                if let previous = stack.arrangedSubviews.last { stack.setCustomSpacing(14, after: previous) }
                stack.addArrangedSubview(UILabel.kicker(day.uppercased()))
            }
            let bar = UIView()
            bar.layer.cornerRadius = 2
            bar.layer.cornerCurve = .continuous
            bar.size(width: 4)
            bars.append((row.calendar ?? "", bar))
            let title = UILabel(row.title, font: .preferred(.body, weight: .medium), lines: 0)
            let detail = UILabel([time(row), row.location].compactMap(\.self).joined(separator: " · "),
                                 font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel, lines: 2)
            stack.addArrangedSubview(UIStackView(.horizontal, spacing: 10, alignment: .fill, [bar, UIStackView(.vertical, spacing: 2, [title, detail])]))
        }
        if rows.isEmpty {
            stack.addArrangedSubview(UILabel("No events.", color: .secondaryLabel))
        } else if !expanded, rows.count > shown {
            stack.addArrangedSubview(UILabel("\(rows.count - shown) more", font: .preferredFont(forTextStyle: .footnote), color: .secondaryLabel))
        }
        addFilling(stack)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateProperties() {
        super.updateProperties()
        let colors = store.listColors?.calendars
        for (calendar, bar) in bars { bar.backgroundColor = colors?[calendar] ?? .systemRed }
    }
}

// MARK: Location

struct LocationResult: Decodable, Equatable {
    struct Place: Decodable, Equatable {
        let name: String?
        let address: String?
        let city: String?
    }

    let latitude: Double
    let longitude: Double
    let accuracyMeters: Double?
    let place: Place?

    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }

    var mapsURL: URL? {
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [.init(name: "ll", value: "\(latitude),\(longitude)"), .init(name: "q", value: place?.name ?? "Current location")]
        return components?.url
    }
}

/// Where the device is: a map with a marker (one to pan and zoom in the sheet), the address, and Open in Maps.
final class LocationCardView: UIView {
    init(value: LocationResult) {
        super.init(frame: .zero)
        let shell = ResultCardShellView(
            source: "Location",
            symbol: "location.fill",
            tint: .systemBlue,
            title: value.place?.name ?? value.place?.city ?? "Current location",
            subtitle: value.place?.name == nil ? nil : value.place?.city,
            share: [value.place?.address, value.mapsURL?.absoluteString].compactMap(\.self).joined(separator: "\n")
        ) { expanded in
            Self.content(value, expanded: expanded)
        }
        addFilling(shell)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func content(_ value: LocationResult, expanded: Bool) -> UIView {
        let map = MKMapView()
        let span = max((value.accuracyMeters ?? 100) * 6, 600)
        map.setRegion(MKCoordinateRegion(center: value.coordinate, latitudinalMeters: span, longitudinalMeters: span), animated: false)
        map.register(MKMarkerAnnotationView.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultAnnotationViewReuseIdentifier)
        let marker = MKPointAnnotation()
        marker.coordinate = value.coordinate
        marker.title = value.place?.name ?? "Here"
        map.addAnnotation(marker)
        map.isUserInteractionEnabled = expanded
        map.layer.cornerRadius = PiDesign.Radius.control + 2
        map.layer.cornerCurve = .continuous
        map.clipsToBounds = true
        map.size(height: expanded ? 360 : 170)
        var views: [UIView] = [map]
        if let address = value.place?.address {
            views.append(IconLabel(address, symbol: "mappin.and.ellipse", font: .preferredFont(forTextStyle: .subheadline), lines: 0))
        }
        if let url = value.mapsURL {
            let button = UIButton.glass("Open in Maps", symbol: "map", prominent: true, size: .small) { ChatRouter.openLink(url) }
            views.append(UIStackView(.horizontal, [button, SpacerView()]))
        }
        return UIStackView(.vertical, spacing: 10, views)
    }
}

// MARK: Health

struct HealthResult: Decodable, Equatable {
    struct Bucket: Decodable, Equatable {
        let start: String
        let sum: Double?
        let average: Double?
        let min: Double?
        let max: Double?
        let hoursAsleep: Double?

        var value: Double? { sum ?? average ?? hoursAsleep }
        var date: Date? { ISODate.date(start) }
    }

    let metric: String
    let unit: String
    let interval: String
    let buckets: [Bucket]
    let note: String?

    var name: String {
        switch metric {
        case "steps": "Steps"
        case "activeEnergy": "Active energy"
        case "distanceWalkingRunning": "Walking + running"
        case "flightsClimbed": "Flights climbed"
        case "heartRate": "Heart rate"
        case "restingHeartRate": "Resting heart rate"
        case "bodyMass": "Weight"
        case "sleep": "Sleep"
        default: metric
        }
    }

    /// The whole range: summed for counts and sleep, averaged for rates and weight.
    var total: Double? {
        let values = buckets.compactMap(\.value)
        guard !values.isEmpty else { return nil }
        let summed = buckets.contains { $0.sum != nil || $0.hoursAsleep != nil }
        return summed ? values.reduce(0, +) : values.reduce(0, +) / Double(values.count)
    }

    func format(_ value: Double) -> String {
        if unit == "m", value >= 1000 { return "\((value / 1000).formatted(.number.precision(.fractionLength(1)))) km" }
        let number = value >= 100 ? value.formatted(.number.precision(.fractionLength(0))) : value.formatted(.number.precision(.fractionLength(0 ... 1)))
        return unit == "steps" ? number : "\(number) \(unit)"
    }
}

/// A Health metric over a range: the total (or average) large, and a bar chart of the buckets (Swift Charts, hosted).
final class HealthCardView: UIView {
    init(value: HealthResult) {
        super.init(frame: .zero)
        let total = value.total
        let shell = ResultCardShellView(
            source: "Health",
            symbol: "heart.fill",
            tint: .systemPink,
            title: value.name,
            subtitle: Self.subtitle(value),
            share: "\(value.name): \(total.map(value.format) ?? "no data")"
        ) { expanded in
            var views: [UIView] = []
            if let total, value.note == nil {
                let font = UIFont.systemFont(ofSize: 40, weight: .semibold)
                let rounded = font.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: 40) } ?? font
                views.append(UILabel(value.format(total), font: rounded))
            }
            if let note = value.note {
                views.append(UILabel(note, font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel, lines: 0))
            } else if value.buckets.count > 1 {
                let height: CGFloat = expanded ? 260 : 130
                let chart = HostingView(HealthChart(value: value, height: height))
                chart.setContentHuggingPriority(.defaultLow, for: .horizontal)
                chart.size(height: height)
                views.append(chart)
            }
            return UIStackView(.vertical, spacing: 10, views)
        }
        addFilling(shell)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func subtitle(_ value: HealthResult) -> String? {
        let dates = value.buckets.compactMap(\.date)
        guard let first = dates.first else { return nil }
        let summed = value.buckets.contains { $0.sum != nil || $0.hoursAsleep != nil }
        let range = dates.count > 1 && value.interval == "day"
            ? "\(first.formatted(.dateTime.month(.abbreviated).day())) – \(dates.last!.formatted(.dateTime.month(.abbreviated).day()))"
            : Calendar.current.isDateInToday(first) ? "Today" : first.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        return summed ? range : "\(range) · average"
    }
}

/// The Health card's bars. Swift Charts has no UIKit API, so this one chart stays SwiftUI, hosted in the card.
private struct HealthChart: View {
    let value: HealthResult
    let height: CGFloat

    var body: some View {
        Chart(Array(value.buckets.enumerated()), id: \.offset) { _, bucket in
            if let date = bucket.date, let y = bucket.value {
                BarMark(x: .value("Time", date, unit: value.interval == "hour" ? .hour : .day), y: .value(value.name, y))
                    .foregroundStyle(Color.pink.gradient)
                    .cornerRadius(3)
            }
        }
        .chartYAxis { AxisMarks(position: .leading) }
        .frame(height: height)
    }
}

// MARK: Web

struct WebSearchResult: Decodable, Equatable {
    struct Row: Decodable, Hashable {
        let title: String
        let url: String
        let snippet: String?
        let date: String?
        let site: String?
    }

    let provider: String?
    let query: String
    let results: [Row]
}

/// Web search results: each a link with its site and date (and, in the sheet, its snippet).
final class WebSearchCardView: UIView {
    private static let collapsed = 4

    init(value: WebSearchResult) {
        super.init(frame: .zero)
        let shell = ResultCardShellView(
            source: "Web",
            symbol: "globe",
            tint: .systemTeal,
            title: value.query,
            subtitle: [value.results.count == 1 ? "1 result" : "\(value.results.count) results", value.provider].compactMap(\.self).joined(separator: " · "),
            share: value.results.map { "\($0.title)\n\($0.url)" }.joined(separator: "\n\n"),
            expandable: value.results.count > Self.collapsed
        ) { expanded in
            let rows = (expanded ? value.results : Array(value.results.prefix(Self.collapsed))).map { Self.result($0, expanded: expanded) }
            return UIStackView(.vertical, spacing: 12, rows)
        }
        addFilling(shell)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func result(_ row: WebSearchResult.Row, expanded: Bool) -> UIView {
        let title = row.title.isEmpty ? row.url : row.title
        var views: [UIView] = [
            UILabel(source(row), font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel),
            UILabel(title, font: .preferred(.subheadline, weight: .semibold), color: .tintColor, lines: 2),
        ]
        if expanded, let snippet = row.snippet, !snippet.isEmpty {
            views.append(UILabel(snippet, font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel, lines: 4))
        }
        let control = TapRowControl(content: UIStackView(.vertical, spacing: 2, views)) {
            if let url = URL(string: row.url) { ChatRouter.openLink(url) }
        }
        control.accessibilityLabel = title
        control.accessibilityValue = source(row)
        control.accessibilityTraits = [.button, .link]
        return control
    }

    /// "Earendil · Jun 1, 2026": the site, or the link's host, and the date when it parses.
    private static func source(_ row: WebSearchResult.Row) -> String {
        let site = row.site ?? URL(string: row.url)?.host()
        let date = row.date.flatMap(ISODate.date)?.formatted(.dateTime.month(.abbreviated).day().year())
        return [site, date].compactMap(\.self).joined(separator: " · ")
    }
}

// MARK: Dates

/// The Apple tools' dates: ISO 8601 with a UTC offset, written in local time.
enum ISODate {
    static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    /// "Today, 10:00 AM", "Tomorrow", "Mon, Oct 27, 9:30 AM". A time of midnight is a date-only due date.
    static func relative(_ date: Date) -> String {
        let calendar = Calendar.current
        let day = calendar.isDateInToday(date) ? "Today"
            : calendar.isDateInTomorrow(date) ? "Tomorrow"
            : calendar.isDateInYesterday(date) ? "Yesterday"
            : date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        if calendar.startOfDay(for: date) == date { return day }
        return "\(day), \(date.formatted(date: .omitted, time: .shortened))"
    }
}

extension JSONValue {
    func decoded<T: Decodable>(_ type: T.Type) -> T? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
