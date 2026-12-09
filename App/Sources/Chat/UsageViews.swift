import UIKit

/// Token counts and costs as the chat writes them.
enum UsageFormat {
    /// "1,234" below ten thousand, "48K" and "1.2M" above.
    static func tokens(_ count: Double) -> String {
        count < 10_000 ? Int(count).formatted() : count.formatted(.number.notation(.compactName).precision(.significantDigits(2...3)))
    }

    /// Dollars, with cents down to "<$0.01" and fractions of a cent shown as that.
    static func cost(_ dollars: Double) -> String {
        if dollars > 0 && dollars < 0.01 { return "<$0.01" }
        return dollars.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }

    /// A model's name from its `provider/modelId` key, as the picker shows it when the model is still listed.
    @MainActor static func modelName(_ key: String, store: ChatStore) -> String {
        let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return key }
        return store.modelName(ModelRef(provider: parts[0], modelId: parts[1]))
    }
}

/// Under the transcript: what the conversation has used, what it cost, and how full its context is.
/// Nothing until a model has answered with usage. Cost shows only when the model has prices (the offline and Apple
/// models have none).
final class ConversationUsageFooterView: UIView {
    private let label = UILabel(nil, font: UIFont.preferredFont(forTextStyle: .caption2).monospacedDigits(), color: .tertiaryLabel, lines: 0,
                                alignment: .center)
    private let meter = PiMeterView()
    private var shown: (UsageTotals, Double?)?
    /// Nothing to show yet: no model has answered with usage.
    private(set) var isEmpty = true

    init() {
        super.init(frame: .zero)
        meter.widthAnchor.constraint(equalToConstant: 64).isActive = true
        let stack = UIStackView(.vertical, spacing: 6, alignment: .center, [label, meter])
        addSubview(stack, insets: .init(top: 4, leading: 0, bottom: 0, trailing: 0))
        isAccessibilityElement = true
        accessibilityIdentifier = "conversation.usage"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(usage: UsageTotals, contextWindow: Double?) {
        if let shown, shown.0 == usage, shown.1 == contextWindow { return }
        shown = (usage, contextWindow)
        let tokens = usage.input + usage.output
        let contextShare: Double? = {
            guard let context = usage.context, let contextWindow, contextWindow > 0 else { return nil }
            return min(context / contextWindow, 1)
        }()
        isEmpty = tokens <= 0
        guard !isEmpty else { return }
        var parts = ["\(UsageFormat.tokens(tokens)) tokens"]
        if usage.cost > 0 { parts.append(UsageFormat.cost(usage.cost)) }
        if let contextShare, let contextWindow {
            parts.append("\(contextShare.formatted(.percent.precision(.fractionLength(0)))) of \(UsageFormat.tokens(contextWindow)) context")
        }
        label.text = parts.joined(separator: " · ")
        // How full the context is, at a glance; orange and red as it nears the window.
        meter.isHidden = contextShare == nil
        if let contextShare { meter.value = contextShare }
        var text = "Used \(Int(usage.input).formatted()) tokens in and \(Int(usage.output).formatted()) out"
        if usage.cost > 0 { text += ", about \(UsageFormat.cost(usage.cost))" }
        if let contextShare { text += ". Context \(contextShare.formatted(.percent.precision(.fractionLength(0)))) full" }
        accessibilityLabel = text
    }
}

/// Settings › Usage: what the model answers of a month cost, across conversations, and by model.
final class UsageSettingsViewController: FormViewController {
    let store: ChatStore
    let router: ChatRouter
    /// Months back from this one: 0 is this month.
    private var monthsBack = 0 {
        didSet {
            reload()
            load()
        }
    }
    private var totals: SpendTotals? { didSet { reload() } }
    private var loading = true { didSet { reload() } }
    private var loadTask: Task<Void, Never>?
    private lazy var earlier = UIBarButtonItem(title: "Earlier Month", image: UIImage(systemName: "chevron.left"),
                                               primaryAction: UIAction { [weak self] _ in self?.monthsBack += 1 })
    private lazy var later = UIBarButtonItem(title: "Later Month", image: UIImage(systemName: "chevron.right"),
                                             primaryAction: UIAction { [weak self] _ in self?.monthsBack -= 1 })

    init(store: ChatStore, router: ChatRouter) {
        self.store = store
        self.router = router
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static func month(_ monthsBack: Int, from now: Date = .now) -> DateInterval {
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .month, value: -monthsBack, to: calendar.dateInterval(of: .month, for: now)!.start)!
        return calendar.dateInterval(of: .month, for: start)!
    }

    private var interval: DateInterval { Self.month(monthsBack) }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Usage"
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItems = [later, earlier]
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self, weak refresh] _ in
            guard let self else { return }
            Task {
                self.totals = await self.store.spending(self.interval)
                refresh?.endRefreshing()
            }
        }, for: .valueChanged)
        collectionView.refreshControl = refresh
        load()
    }

    private func load() {
        loadTask?.cancel()
        loading = true
        let interval = interval
        loadTask = Task { [weak self] in
            guard let self else { return }
            let found = await self.store.spending(interval)
            guard !Task.isCancelled else { return }
            self.totals = found
            self.loading = false
        }
    }

    override func sections() -> [FormSection] {
        later.isEnabled = monthsBack != 0
        let header = interval.start.formatted(.dateTime.month(.wide).year())
        var sections = [FormSection(
            id: "totals",
            header: header,
            footer: "Costs are estimates from each model's list prices; models without prices count tokens only. Archived conversations count, deleted ones don't. Tokens sent include cached ones.",
            rows: [
                // The month's figures load in the background: a spinner on the first row meanwhile.
                Self.figure("Cost", totals.map { UsageFormat.cost($0.cost) } ?? "—", loading: loading),
                Self.figure("Tokens Sent", totals.map { UsageFormat.tokens($0.input) } ?? "—"),
                Self.figure("Tokens Received", totals.map { UsageFormat.tokens($0.output) } ?? "—"),
                Self.figure("Conversations", totals.map { "\($0.conversations)" } ?? "—"),
            ]
        )]
        if let totals, !totals.models.isEmpty {
            sections.append(FormSection(header: "By Model", rows: totals.models.map { model in
                Self.figure(
                    UsageFormat.modelName(model.model, store: store),
                    model.cost > 0 ? UsageFormat.cost(model.cost) : "\(UsageFormat.tokens(model.input + model.output)) tokens",
                    subtitle: "\(UsageFormat.tokens(model.input)) in · \(UsageFormat.tokens(model.output)) out",
                    id: model.model
                )
            }))
        }
        return sections
    }

    /// A label and its figure, in tabular digits (`LabeledContent` with `.monospacedDigit()`).
    private static func figure(_ title: String, _ value: String, subtitle: String? = nil, loading: Bool = false, id: String? = nil) -> FormRow {
        .custom(id: id ?? title, make: { FigureRow() }, update: { row in row.set(title: title, subtitle: subtitle, value: value, loading: loading) })
    }
}

/// A Usage row: the title (and a line under it), the figure on the trailing side.
private final class FigureRow: UIView {
    private let title = UILabel(nil, font: .preferredFont(forTextStyle: .body))
    private let subtitle = UILabel(nil, font: UIFont.preferredFont(forTextStyle: .footnote).monospacedDigits(), color: .secondaryLabel)
    private let value = UILabel(nil, font: UIFont.preferredFont(forTextStyle: .body).monospacedDigits(), color: .secondaryLabel)
    private let spinner = UIActivityIndicatorView(style: .medium)

    init() {
        super.init(frame: .zero)
        title.numberOfLines = 0
        value.hugging(.horizontal)
        spinner.hidesWhenStopped = true
        let text = UIStackView(.vertical, spacing: 2, [title, subtitle])
        let row = UIStackView(.horizontal, spacing: 8, alignment: .center, [text, SpacerView(), spinner, value])
        addSubview(row, insets: .init(top: 4, leading: 0, bottom: 4, trailing: 0))
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(title: String, subtitle: String?, value: String, loading: Bool) {
        self.title.text = title
        self.subtitle.text = subtitle
        self.subtitle.isHidden = subtitle == nil
        self.value.text = value
        if loading { spinner.startAnimating() } else { spinner.stopAnimating() }
        accessibilityLabel = [title, subtitle].compactMap { $0 }.joined(separator: ", ")
        accessibilityValue = value
    }
}
