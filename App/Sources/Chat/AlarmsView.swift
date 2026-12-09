import AlarmKit
import PiAppleTools
import UIKit

/// Settings › Alarms & Timers (`pidurable://alarms`, where a timer's Live Activity opens): the alarms and timers Pi set,
/// each counting down to when it rings, and swipe to cancel. The Clock app never shows them; iOS lists an app's
/// alarms only to that app.
final class AlarmsViewController: FormViewController {
    let store: ChatStore
    private weak var router: ChatRouter?
    private var alarms: [PiAlarms.Summary] = PiAlarms.current() { didSet { reload() } }
    private var error: String? { didSet { reload() } }
    private var updates: Task<Void, Never>?

    init(store: ChatStore, router: ChatRouter) {
        self.store = store
        self.router = router
        super.init(appearance: .insetGrouped)
        title = "Alarms & Timers"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { updates?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await all in AlarmManager.shared.alarmUpdates {
                self?.alarms = PiAlarms.summaries(all)
            }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        updates?.cancel()
        updates = nil
    }

    override func emptyState() -> UIContentUnavailableConfiguration? {
        guard alarms.isEmpty, error == nil else { return nil }
        return .pi("No Alarms or Timers", symbol: "alarm",
                   secondary: "Alarms and timers Pi sets ring like the Clock app's, through silent mode and Focus, and show up here.",
                   button: "Ask Pi", buttonSymbol: "square.and.pencil") {
            Task { await ChatStore.shared.compose("Set a timer for ") }
        }
    }

    override func sections() -> [FormSection] {
        var rows: [FormRow] = alarms.map { alarm in
            let cancel = UIContextualAction(style: .destructive, title: "Cancel") { [weak self] _, _, done in
                self?.cancel(alarm)
                done(true)
            }
            cancel.image = UIImage(systemName: "trash")
            return FormRow.custom(id: "alarm.\(alarm.id)", make: { AlarmRowView() }, update: { $0.set(alarm) }).swipe([cancel])
        }
        if let error {
            rows.append(.text(error, color: .systemRed, font: .preferredFont(forTextStyle: .footnote), id: "error"))
        }
        return [FormSection(id: "alarms", rows: rows)]
    }

    private func cancel(_ alarm: PiAlarms.Summary) {
        do {
            try PiAlarms.cancel(alarm.id)
            alarms.removeAll { $0.id == alarm.id }
        } catch {
            self.error = "Could not cancel \u{201C}\(alarm.label)\u{201D}: \(error.localizedDescription)"
        }
    }
}

private final class AlarmRowView: UIView {
    private let icon = UIImageView(symbol: "alarm", style: .title3, color: .systemOrange)
    private let label = UILabel(font: .preferredFont(forTextStyle: .headline), lines: 2)
    private let subtitle = UILabel(font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel)
    private let remaining = UILabel(font: UIFont.preferredFont(forTextStyle: .title3).monospacedDigits(), alignment: .right)
    private var alarm: PiAlarms.Summary?
    private var ticker: Ticker?

    init() {
        super.init(frame: .zero)
        icon.size(width: 28)
        remaining.hugging(.horizontal)
        let text = UIStackView(.vertical, spacing: 2, [label, subtitle])
        addSubview(UIStackView(.horizontal, spacing: 12, alignment: .center, [icon, text, SpacerView(), remaining]),
                   insets: .init(top: 4, leading: 0, bottom: 4, trailing: 0))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ alarm: PiAlarms.Summary) {
        self.alarm = alarm
        icon.image = UIImage(systemName: alarm.ringing ? "bell.and.waves.left.and.right.fill" : alarm.isTimer ? "timer" : "alarm")
        label.text = alarm.label
        subtitle.text = Self.subtitle(alarm)
        tick()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        ticker = window == nil ? nil : Ticker { [weak self] in self?.tick() }
    }

    /// A live countdown under a day away; further out, how long until it rings.
    private func tick() {
        guard let alarm else { return }
        remaining.textColor = alarm.ringing ? .systemOrange : .label
        if alarm.ringing {
            remaining.text = "Ringing"
        } else if let next = alarm.next {
            let left = max(0, next.timeIntervalSinceNow)
            remaining.text = left < 86_400 ? Self.countdown(left) : Self.relative.string(from: left)
        } else {
            remaining.text = alarm.isTimer ? "Paused" : "—"
            remaining.textColor = .secondaryLabel
        }
    }

    private static func countdown(_ interval: TimeInterval) -> String {
        let seconds = Int(interval.rounded(.up))
        let (h, m, s) = (seconds / 3600, seconds / 60 % 60, seconds % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    private static let relative: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = 2
        formatter.allowedUnits = [.day, .hour, .minute]
        return formatter
    }()

    private static func subtitle(_ alarm: PiAlarms.Summary) -> String {
        guard let next = alarm.next else { return alarm.isTimer ? "Timer" : "Alarm" }
        let time = next.formatted(date: .omitted, time: .shortened)
        if !alarm.weekdays.isEmpty {
            let days = alarm.weekdays.count == 7 ? "Every day"
                : Set(alarm.weekdays) == ["monday", "tuesday", "wednesday", "thursday", "friday"] ? "Weekdays"
                : Set(alarm.weekdays) == ["saturday", "sunday"] ? "Weekends"
                : alarm.weekdays.map { $0.prefix(3).capitalized }.joined(separator: ", ")
            return "\(time), \(days)"
        }
        let day = Calendar.current.isDateInToday(next) ? "Today" : Calendar.current.isDateInTomorrow(next) ? "Tomorrow"
            : next.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        return alarm.isTimer ? "Timer, rings at \(time)" : "\(day), \(time)"
    }
}
