import UIKit

/// Settings › Diagnostics: Pi's live tasks, which can be aborted, and the diagnostics log, newest first.
final class DiagnosticsViewController: FormViewController {
    let store: ChatStore
    let router: ChatRouter
    private var filter = "all" { didSet { reload() } }

    init(store: ChatStore, router: ChatRouter) {
        self.store = store
        self.router = router
        super.init()
        title = "Diagnostics"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let menu = UIMenu(children: [
            UIAction(title: "Refresh tasks", image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
                guard let self else { return }
                Task { await self.store.refreshTasks() }
            },
            UIAction(title: "Clear log", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                self?.store.diagnostics.clear()
            },
        ])
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: menu)
        let refresh = UIRefreshControl()
        refresh.on(.valueChanged) { [weak self, weak refresh] in
            guard let self else { return }
            Task {
                await self.store.refreshTasks()
                refresh?.endRefreshing()
            }
        }
        collectionView.refreshControl = refresh
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        Task { await store.refreshTasks() }
    }

    private var entries: [DiagnosticsLog.Entry] {
        let all = store.diagnostics.entries.reversed()
        return filter == "all" ? Array(all) : all.filter { $0.level == "error" || $0.level == "warn" }
    }

    override func sections() -> [FormSection] {
        var tasks: [FormRow] = []
        if store.tasks.isEmpty {
            tasks.append(.text("No live tasks", color: .secondaryLabel, id: "none"))
        }
        for task in store.tasks {
            let title = task.conversationId.map { " · \(conversationTitle($0))" } ?? ""
            let abort = UIContextualAction(style: .destructive, title: "Abort") { [weak self] _, _, done in
                guard let self else { return done(false) }
                Task { await self.store.abortTask(task) }
                done(true)
            }
            tasks.append(FormRow.custom(id: "task.\(task.id)", make: { DiagnosticsTaskView() }, update: { $0.set(task, title: title) }).swipe([abort]))
        }
        let filter = filter
        var log: [FormRow] = [
            .custom(id: "filter", make: { [weak self] in
                let control = UISegmentedControl(items: ["All", "Problems"])
                control.accessibilityLabel = "Show"
                control.on(.valueChanged) { [weak self, weak control] in self?.filter = control?.selectedSegmentIndex == 1 ? "problems" : "all" }
                return control
            }, update: { (control: UISegmentedControl) in control.selectedSegmentIndex = filter == "all" ? 0 : 1 }),
        ]
        log += entries.map { entry in
            .custom(id: entry.id.uuidString, make: { DiagnosticsEntryView() }, update: { $0.set(entry) })
        }
        return [
            FormSection(header: "Tasks", footer: "A task the process keeps dying in ends after five restarts in a row. Abort ends a task now.", rows: tasks),
            FormSection(header: "Log", rows: log),
        ]
    }

    private func conversationTitle(_ id: Int) -> String {
        store.meta(id)?.title ?? "conversation \(id)"
    }
}

/// A live task: its kind and state, its conversation, and its error.
private final class DiagnosticsTaskView: UIView {
    private let kind = UILabel(font: .monospaced(.subheadline))
    private let state = UILabel(font: .preferredFont(forTextStyle: .caption1))
    private let detail = UILabel(font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel)
    private let error = UILabel(font: .preferredFont(forTextStyle: .caption2), color: .systemRed, lines: 3)

    init() {
        super.init(frame: .zero)
        state.hugging(.horizontal)
        let header = UIStackView(.horizontal, spacing: 8, alignment: .firstBaseline, [kind, SpacerView(), state])
        addFilling(UIStackView(.vertical, spacing: 4, [header, detail, error]))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ task: TaskInfo, title: String) {
        kind.text = task.kind
        state.text = task.reason.map { "blocked: \($0)" } ?? task.state
        state.textColor = task.state == "blocked" ? .systemOrange : .secondaryLabel
        detail.text = "Task \(task.id)" + title
        error.text = task.error
        error.isHidden = task.error == nil
    }
}

/// A log entry: its level's symbol, category and time, and its message, selectable.
private final class DiagnosticsEntryView: UIView {
    private let icon = UIImageView(symbol: "info.circle", style: .caption1)
    private let category = UILabel(font: .preferred(.caption1, weight: .semibold))
    private let date = UILabel(font: .preferredFont(forTextStyle: .caption2), color: .secondaryLabel)
    private let message = SelectableLabel(font: .monospaced(.caption1))

    init() {
        super.init(frame: .zero)
        date.hugging(.horizontal)
        message.textContainer.maximumNumberOfLines = 8
        message.textContainer.lineBreakMode = .byTruncatingTail
        let header = UIStackView(.horizontal, spacing: 6, alignment: .center, [icon, category, SpacerView(), date])
        addFilling(UIStackView(.vertical, spacing: 2, [header, message]))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ entry: DiagnosticsLog.Entry) {
        icon.image = UIImage(systemName: Self.icon(entry.level))
        icon.tintColor = Self.color(entry.level)
        category.text = entry.category
        date.text = entry.date.formatted(.dateTime.month().day().hour().minute().second())
        message.text = entry.message
    }

    private static func icon(_ level: String) -> String {
        switch level {
        case "error": "xmark.octagon.fill"
        case "warn": "exclamationmark.triangle.fill"
        default: "info.circle"
        }
    }

    private static func color(_ level: String) -> UIColor {
        switch level {
        case "error": .systemRed
        case "warn": .systemOrange
        default: .secondaryLabel
        }
    }
}
