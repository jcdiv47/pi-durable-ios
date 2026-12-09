import UIKit

/// The agent's scheduled tasks (`schedule_task`), across conversations: when each runs next, Run now, and Cancel.
final class SchedulesViewController: FormViewController {
    let store: ChatStore
    private weak var router: ChatRouter?
    /// The task Run now is running.
    private var running: Int? { didSet { reload() } }
    private let refresh = UIRefreshControl()

    init(store: ChatStore, router: ChatRouter) {
        self.store = store
        self.router = router
        super.init(appearance: .insetGrouped)
        title = "Scheduled Tasks"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        refresh.on(.valueChanged) { [weak self] in
            guard let self else { return }
            Task {
                await self.store.refreshSchedules()
                self.refresh.endRefreshing()
            }
        }
        collectionView.refreshControl = refresh
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        Task { await store.refreshSchedules() }
    }

    override func emptyState() -> UIContentUnavailableConfiguration? {
        guard store.schedules.isEmpty else { return nil }
        return .pi("No Scheduled Tasks", symbol: "clock.arrow.circlepath",
                   secondary: "Pi can do things later, or on a timetable, even while the app is closed.",
                   button: "Ask Pi", buttonSymbol: "square.and.pencil") { [store] in
            Task { await store.compose("Every morning at 8, ") }
        }
    }

    override func sections() -> [FormSection] {
        let running = running
        return [FormSection(id: "schedules", rows: store.schedules.map { schedule in
            let cancel = UIContextualAction(style: .destructive, title: "Cancel") { [store] _, _, done in
                Task { await store.cancelSchedule(schedule) }
                done(true)
            }
            cancel.image = UIImage(systemName: "xmark")
            return FormRow.custom(id: "schedule.\(schedule.taskId)", make: { ScheduleRowView() }, update: { [weak self] view in
                view.set(schedule, running: running, open: { self?.router?.push(.conversation(schedule.conversationId)) }, run: { self?.run(schedule) })
            }).swipe([cancel])
        })]
    }

    private func run(_ schedule: ScheduleEntry) {
        running = schedule.taskId
        Task {
            _ = try? await store.runSchedule(schedule.name, requestId: UUID().uuidString)
            running = nil
        }
    }
}

/// A scheduled task: its name and how often, the prompt, when it runs next, its last answer, Open conversation and Run now.
private final class ScheduleRowView: UIView {
    private let name = UILabel(font: .preferredFont(forTextStyle: .headline), lines: 0)
    private let every = UILabel(font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel)
    private let prompt = UILabel(font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel, lines: 3)
    private let nextRun = IconLabel("", symbol: "clock", font: .preferredFont(forTextStyle: .caption1))
    private let last = UILabel(font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel, lines: 2)
    private var open: (() -> Void)?
    private var run: (() -> Void)?
    private let spinner = UIActivityIndicatorView(style: .medium)
    private lazy var openButton = UIButton.plain("Open conversation", font: Self.buttonFont) { [weak self] in self?.open?() }
    private lazy var runButton = UIButton.plain("Run now", font: Self.buttonFont) { [weak self] in self?.run?() }

    private static var buttonFont: UIFont { .preferred(.caption1, weight: .semibold) }

    init() {
        super.init(frame: .zero)
        every.hugging(.horizontal)
        spinner.transform = CGAffineTransform(scaleX: 0.75, y: 0.75)
        let top = UIStackView(.horizontal, spacing: 8, alignment: .firstBaseline, [name, SpacerView(), every])
        let buttons = UIStackView(.horizontal, spacing: 8, alignment: .center, [openButton, SpacerView(), spinner, runButton])
        addSubview(UIStackView(.vertical, spacing: 5, alignment: .fill, [top, prompt, nextRun, last, buttons]),
                   insets: .init(top: 2, leading: 0, bottom: 2, trailing: 0))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ schedule: ScheduleEntry, running: Int?, open: @escaping () -> Void, run: @escaping () -> Void) {
        self.open = open
        self.run = run
        name.text = schedule.name
        every.text = schedule.every
        prompt.text = schedule.prompt
        if let date = schedule.next {
            nextRun.set("Next \(date.formatted(.relative(presentation: .named)))")
        }
        nextRun.isHidden = schedule.next == nil
        if let answer = schedule.lastAnswer, !answer.isEmpty, let lastRun = schedule.lastRun {
            last.text = "\(lastRun.formatted(.relative(presentation: .named))): \(answer)"
            last.isHidden = false
        } else {
            last.isHidden = true
        }
        let isRunning = running == schedule.taskId
        runButton.isHidden = isRunning
        spinner.isHidden = !isRunning
        if isRunning { spinner.startAnimating() } else { spinner.stopAnimating() }
        runButton.isEnabled = running == nil
    }
}
