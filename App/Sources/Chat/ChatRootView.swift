import PiUI
import UIKit

/// The window's root: the conversations by date, the calls waiting for approval above them, and a search through titles
/// and messages. The toolbar opens Widgets, Scheduled Tasks and Settings, Talk to Pi, and a new conversation.
final class ConversationListViewController: FormViewController, UISearchResultsUpdating {
    let store: ChatStore
    private weak var router: ChatRouter?
    private var query = "" {
        didSet {
            guard query != oldValue else { return }
            reload()
            searchMessages()
        }
    }
    /// The list as the last search saw it: a new or renamed conversation, or one with a new message, searches again.
    private var searched: [ConversationMeta] = []
    private lazy var voiceItem: UIBarButtonItem = {
        let item = UIBarButtonItem(image: UIImage(systemName: "waveform"), primaryAction: UIAction { [weak self] _ in
            self?.router?.push(.voice(continuing: nil))
        })
        item.accessibilityLabel = "Talk to Pi"
        item.accessibilityIdentifier = "voice.open"
        return item
    }()
    private lazy var composeItem: UIBarButtonItem = {
        let item = UIBarButtonItem(image: UIImage(systemName: "square.and.pencil"), primaryAction: UIAction { [weak self] _ in self?.compose() })
        item.accessibilityLabel = "New conversation"
        return item
    }()

    init(store: ChatStore, router: ChatRouter) {
        self.store = store
        self.router = router
        super.init(appearance: .insetGrouped)
        title = "Pi"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.titleView = PiLogoView(size: 24)
        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: UIMenu(children: [
            UIMenu(options: .displayInline, children: [
                UIAction(title: "Widgets", image: UIImage(systemName: "square.grid.2x2")) { [weak self] _ in self?.router?.push(.surfaces) },
                UIAction(title: "Scheduled Tasks", image: UIImage(systemName: "clock.arrow.circlepath")) { [weak self] _ in self?.router?.push(.schedules) },
            ]),
            UIAction(title: "Settings", image: UIImage(systemName: "gearshape")) { [weak self] _ in self?.router?.push(.settings) },
        ]))
        more.accessibilityLabel = "More"
        navigationItem.leftBarButtonItem = more
        navigationItem.rightBarButtonItems = [composeItem, voiceItem]

        let search = UISearchController(searchResultsController: nil)
        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        search.searchBar.placeholder = "Search conversations"
        navigationItem.searchController = search
        definesPresentationContext = true
    }

    override func updateProperties() {
        super.updateProperties()
        let ready = store.phase == .ready
        voiceItem.isEnabled = ready
        composeItem.isEnabled = ready
        let started = store.startedConversations
        if started != searched {
            searched = started
            // Not from inside this update: the search's own state is read here.
            if !query.isEmpty { Task { @MainActor [weak self] in self?.searchMessages() } }
        }
    }

    func updateSearchResults(for searchController: UISearchController) {
        query = searchController.searchBar.text ?? ""
    }

    private func searchMessages() {
        store.search.update(query, store: store)
    }

    /// Opens the unused conversation if there is one; a new one stays out of the list until something is sent in it.
    private func compose() {
        Task {
            var meta = await store.openUnusedConversation()
            if meta == nil { meta = await store.newConversation() }
            if let meta { router?.push(.conversation(meta.id)) }
        }
    }

    // MARK: Content

    private static let searchDate = Date.FormatStyle.dateTime.day().month(.abbreviated)

    /// The started conversations whose title has the search text, all of them while there is none.
    private var shown: [ConversationMeta] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return store.startedConversations }
        return store.startedConversations.filter { $0.title.localizedStandardContains(text) }
    }

    override func emptyState() -> UIContentUnavailableConfiguration? {
        switch store.phase {
        case .starting:
            var config = UIContentUnavailableConfiguration.loading()
            config.text = "Opening Pi…"
            return config
        case let .failed(message):
            return .pi("Pi could not start", symbol: "exclamationmark.triangle", secondary: message)
        case .ready:
            if store.startedConversations.isEmpty {
                let offline = store.models.count <= 1
                var config = UIContentUnavailableConfiguration.pi(
                    "No Conversations", image: PiLogoView.image(size: 44),
                    secondary: offline
                        ? "Add a model provider's key in Settings, or try Pi with the offline demo model."
                        : "Ask Pi about your day, set reminders, build widgets and more.",
                    button: "New Conversation", buttonSymbol: "square.and.pencil"
                ) { [weak self] in self?.compose() }
                if offline {
                    var settings = UIButton.Configuration.plain()
                    settings.title = "Add a Key in Settings"
                    config.secondaryButton = settings
                    config.secondaryButtonProperties.primaryAction = UIAction { [weak self] _ in self?.router?.push(.settings) }
                }
                return config
            }
            if !query.isEmpty, shown.isEmpty, store.search.hits.isEmpty, !store.search.searching {
                var config = UIContentUnavailableConfiguration.search()
                config.text = "No Results for “\(query)”"
                config.secondaryText = "Check the spelling or try a new search."
                return config
            }
            return nil
        }
    }

    override func sections() -> [FormSection] {
        guard store.phase == .ready, !store.startedConversations.isEmpty else { return [] }
        var sections: [FormSection] = []
        if !store.approvals.isEmpty, query.isEmpty {
            sections.append(FormSection(id: "approvals", header: "Waiting for You", rows: store.approvals.map { request in
                let title = ToolTitles.title(for: request.tool)
                let conversation = store.meta(request.conversationId)?.title
                return FormRow.custom(id: "approval.\(request.id)", action: { [weak self] in self?.router?.push(.conversation(request.conversationId)) },
                                      make: { ApprovalListRowView() }, update: { $0.set(title: title, conversation: conversation) }).chevron(false)
            }))
        }
        if query.isEmpty {
            for section in ConversationSections.group(shown) {
                sections.append(FormSection(id: "date.\(section.title)", header: section.title, rows: section.items.map { row($0, time: section.time) }))
            }
        } else {
            // A search: the conversations with the text in their title, then the messages with it.
            let shown = shown
            if !shown.isEmpty {
                sections.append(FormSection(id: "conversations", header: "Conversations", rows: shown.map { row($0, time: Self.searchDate) }))
            }
            if !store.search.hits.isEmpty {
                sections.append(FormSection(id: "messages", header: "Messages", rows: store.search.hits.map { hit in
                    let title = store.meta(hit.conversationId)?.title ?? hit.title
                    return FormRow.custom(id: "hit.\(hit.id)", action: { [weak self] in
                        guard let self else { return }
                        self.router?.push(self.store.open(hit))
                    }, make: { SearchHitRowView() }, update: { $0.set(hit: hit, title: title, time: Self.searchDate) }).chevron(false)
                }))
            } else if store.search.searching {
                sections.append(FormSection(id: "searching", rows: [.custom(id: "searching", make: { () -> UIStackView in
                    let spinner = UIActivityIndicatorView(style: .medium)
                    spinner.startAnimating()
                    return UIStackView(.horizontal, spacing: 10, alignment: .center, [
                        spinner, UILabel("Searching messages…", color: .secondaryLabel), SpacerView(),
                    ])
                })]))
            }
        }
        return sections
    }

    private func row(_ meta: ConversationMeta, time: Date.FormatStyle) -> FormRow {
        let content = ConversationRowView.Content(
            title: meta.title,
            fork: meta.forkOf != nil,
            unread: store.unreadConversations.contains(meta.id),
            waiting: store.approvals.contains { $0.conversationId == meta.id },
            working: store.states[meta.id]?.live.busy == true,
            time: meta.updated.formatted(time)
        )
        let archive = UIContextualAction(style: .normal, title: "Archive") { [store] _, _, done in
            Task { await store.archive(meta.id) }
            done(true)
        }
        archive.image = UIImage(systemName: "archivebox")
        archive.backgroundColor = .systemIndigo
        let delete = UIContextualAction(style: .normal, title: "Delete") { [weak self] _, _, done in
            if let self { ConversationDialogs.confirmDelete(meta, store: self.store, from: self) }
            done(true)
        }
        delete.image = UIImage(systemName: "trash")
        delete.backgroundColor = .systemRed
        return FormRow.custom(id: "conversation.\(meta.id)", action: { [weak self] in self?.router?.push(.conversation(meta.id)) },
                              make: { ConversationRowView() }, update: { $0.set(content) })
            .swipe([archive, delete])
            .menu { [weak self] in
                guard let self else { return nil }
                return UIMenu(children: [
                    UIAction(title: "Rename", image: UIImage(systemName: "pencil")) { [weak self] _ in
                        guard let self else { return }
                        ConversationDialogs.rename(meta, store: self.store, from: self)
                    },
                    ShareSheet.exportAction(id: meta.id, title: meta.title, from: self),
                    UIAction(title: "Archive", image: UIImage(systemName: "archivebox")) { [store] _ in Task { await store.archive(meta.id) } },
                    UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                        guard let self else { return }
                        ConversationDialogs.confirmDelete(meta, store: self.store, from: self)
                    },
                ])
            }
    }
}

/// A message the search found: its conversation and when it was said, then who said it and the text around the match.
private final class SearchHitRowView: UIView {
    private let title = UILabel()
    private let time = UILabel(font: UIFont.preferredFont(forTextStyle: .subheadline).monospacedDigits(), color: .secondaryLabel)
    private let snippet = UILabel(font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel, lines: 2)

    init() {
        super.init(frame: .zero)
        time.hugging(.horizontal)
        let top = UIStackView(.horizontal, spacing: 8, alignment: .firstBaseline, [title, SpacerView(minLength: 8), time])
        addSubview(UIStackView(.vertical, spacing: 3, [top, snippet]), insets: .init(top: 4, leading: 0, bottom: 4, trailing: 0))
        isAccessibilityElement = true
        accessibilityHint = "Opens the conversation at this message"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// `title`: the conversation's title now; the hit has it as it was when the search ran.
    func set(hit: SearchHit, title: String, time format: Date.FormatStyle) {
        self.title.text = title
        time.text = hit.date?.formatted(format)
        time.isHidden = hit.date == nil
        let font = UIFont.preferredFont(forTextStyle: .subheadline)
        let text = NSMutableAttributedString(string: "\(hit.fromPi ? "Pi" : "You"): \(hit.before)")
        text.append(NSAttributedString(string: hit.matched, attributes: [.font: font.bold(), .foregroundColor: UIColor.label]))
        text.append(NSAttributedString(string: hit.after))
        snippet.attributedText = text
        accessibilityLabel = [title, time.isHidden ? nil : time.text, text.string].compactMap { $0 }.joined(separator: ", ")
    }
}

/// The conversation list's sections, as Notes groups notes: Today, Yesterday, Previous 7 Days, Previous 30 Days, then
/// each month. Each section also says how its rows show their time: a time of day today and yesterday, a weekday within
/// the week, a date before that.
enum ConversationSections {
    struct Group: Identifiable {
        let title: String
        let time: Date.FormatStyle
        var items: [ConversationMeta]
        var id: String { title }
    }

    static func group(_ conversations: [ConversationMeta], now: Date = .now, calendar: Calendar = .current) -> [Group] {
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let week = calendar.date(byAdding: .day, value: -7, to: today)!
        let month = calendar.date(byAdding: .day, value: -30, to: today)!
        let clock = Date.FormatStyle.dateTime.hour().minute()
        var groups: [Group] = []
        for meta in conversations {
            let date = meta.updated
            let group: Group
            if date >= today {
                group = Group(title: "Today", time: clock, items: [])
            } else if date >= yesterday {
                group = Group(title: "Yesterday", time: clock, items: [])
            } else if date >= week {
                group = Group(title: "Previous 7 Days", time: .dateTime.weekday(.wide), items: [])
            } else if date >= month {
                group = Group(title: "Previous 30 Days", time: .dateTime.day().month(.abbreviated), items: [])
            } else {
                let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
                let title = sameYear ? date.formatted(.dateTime.month(.wide)) : date.formatted(.dateTime.month(.wide).year())
                group = Group(title: title, time: .dateTime.day().month(.abbreviated), items: [])
            }
            // Newest first already, so a section's rows arrive together.
            if groups.last?.title == group.title {
                groups[groups.count - 1].items.append(meta)
            } else {
                var started = group
                started.items = [meta]
                groups.append(started)
            }
        }
        return groups
    }
}

/// A conversation in the list: its title, a fork marked, and what it's doing or when it last changed. At accessibility
/// sizes the title gets the whole width, and the time goes under it, as Mail does.
final class ConversationRowView: UIView {
    struct Content: Equatable {
        var title: String
        var fork = false
        var unread = false
        var waiting = false
        var working = false
        /// When it last changed, formatted as its section shows times.
        var time: String
    }

    private let forkIcon = UIImageView(symbol: "arrow.triangle.branch", style: .footnote, color: .secondaryLabel)
    private let title = UILabel()
    private let needsYou = IconLabel("Needs you", symbol: "hand.raised.fill", font: .preferredFont(forTextStyle: .subheadline), color: .systemOrange)
    private let working = ConversationWorkingStatusView()
    private let dot = UIView()
    private let time = UILabel(font: UIFont.preferredFont(forTextStyle: .subheadline).monospacedDigits())
    private lazy var timeStack = UIStackView(.horizontal, spacing: 6, alignment: .center, [dot, time])
    private let spacer = SpacerView(minLength: 8)
    private lazy var titleStack = UIStackView(.horizontal, spacing: 8, alignment: .firstBaseline, [forkIcon, title])
    private lazy var stack = UIStackView(.horizontal, spacing: 8, alignment: .center, [titleStack, spacer, needsYou, working, timeStack])
    private var content: Content?

    init() {
        super.init(frame: .zero)
        dot.backgroundColor = .tintColor
        dot.layer.cornerRadius = 4
        dot.size(width: 8, height: 8)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for view in [needsYou, working, timeStack] { view.hugging(.horizontal) }
        addSubview(stack, insets: .init(top: 4, leading: 0, bottom: 4, trailing: 0))
        isAccessibilityElement = true
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: ConversationRowView, _) in view.layout() }
        layout()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ content: Content) {
        guard content != self.content else { return }
        self.content = content
        title.text = content.title
        title.font = .preferred(.body, weight: content.unread ? .semibold : .regular)
        forkIcon.isHidden = !content.fork
        // What the conversation is doing, or when it last changed; unread ones get a dot, as Mail marks unread mail.
        needsYou.isHidden = !content.waiting
        working.isHidden = content.waiting || !content.working
        timeStack.isHidden = content.waiting || content.working
        dot.isHidden = !content.unread
        time.text = content.time
        time.textColor = content.unread ? .tintColor : .secondaryLabel
        let status = content.waiting ? "Needs you" : content.working ? "Working" : content.time
        accessibilityLabel = [content.fork ? "Fork" : nil, content.title, status].compactMap { $0 }.joined(separator: ", ")
        accessibilityValue = content.unread ? "Unread" : ""
    }

    private func layout() {
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        stack.axis = large ? .vertical : .horizontal
        stack.alignment = large ? .leading : .center
        stack.spacing = large ? 4 : 8
        spacer.isHidden = large
        title.numberOfLines = large ? 3 : 1
    }
}

/// A conversation Pi is working in: a dot that pulses (still with Reduce Motion), and "Working".
private final class ConversationWorkingStatusView: UIView {
    private let dot = UIView()

    init() {
        super.init(frame: .zero)
        dot.backgroundColor = UIColor(red: 0.89, green: 0.49, blue: 0.44, alpha: 1)
        dot.layer.cornerRadius = 3.5
        dot.size(width: 7, height: 7)
        let label = UILabel("Working", font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel)
        addFilling(UIStackView(.horizontal, spacing: 6, alignment: .center, [dot, label]))
        isAccessibilityElement = true
        accessibilityLabel = "Working"
        NotificationCenter.default.addObserver(self, selector: #selector(pulse), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(pulse), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        pulse()
    }

    @objc private func pulse() {
        dot.layer.removeAnimation(forKey: "pulse")
        guard window != nil, !UIAccessibility.isReduceMotionEnabled else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 1
        animation.toValue = 0.35
        animation.duration = 0.9
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        dot.layer.add(animation, forKey: "pulse")
    }
}

/// A call waiting for approval, in the list above the conversations: what Pi wants to do, and where.
private final class ApprovalListRowView: UIView {
    private let icon = SettingsIconView(symbol: "wrench.and.screwdriver.fill", tint: .systemGray)
    private let action = UILabel(font: .preferred(.body, weight: .medium))
    private let conversation = UILabel(font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel)

    init() {
        super.init(frame: .zero)
        let review = UILabel("Review", font: .preferred(.subheadline, weight: .semibold), color: .systemOrange)
        review.hugging(.horizontal)
        let text = UIStackView(.vertical, spacing: 2, [action, conversation])
        addSubview(UIStackView(.horizontal, spacing: 12, alignment: .center, [icon, text, SpacerView(minLength: 8), review]),
                   insets: .init(top: 2, leading: 0, bottom: 2, trailing: 0))
        isAccessibilityElement = true
        accessibilityHint = "Opens the conversation to allow or deny it"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(title: ToolTitles.Title, conversation: String?) {
        icon.symbol = title.symbol
        icon.tint = title.tint
        action.text = title.action
        self.conversation.text = conversation ?? "A conversation"
        accessibilityLabel = "\(title.action), \(self.conversation.text ?? ""), Review"
    }
}

// MARK: - Approval sheet

/// A call waiting for the user's answer: what Pi wants to do and where, the widget it would publish, the command or the
/// details, and Deny and Allow. Later sets it aside; the sheet comes back for the next one.
final class ApprovalSheetController: FormViewController {
    let store: ChatStore
    let request: ApprovalRequest
    private weak var router: ChatRouter?
    private let later: () -> Void
    private var answering = false { didSet { deny.isEnabled = !answering; allow.isEnabled = !answering } }
    /// For publish_surface: the widget that would go on the Home Screen.
    private var surface: SurfaceRef? { didSet { reload() } }
    private let bar = UIView()
    private lazy var deny: UIButton = {
        var config = UIButton.Configuration.glass()
        config.title = "Deny"
        config.image = UIImage(systemName: "xmark")
        config.imagePadding = 6
        config.baseForegroundColor = .systemRed
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.answer(false) })
        button.accessibilityIdentifier = "approval.deny"
        return button
    }()
    private lazy var allow: UIButton = {
        let button = UIButton.glass("Allow", symbol: "checkmark", prominent: true, tint: PiDesign.UIPalette.success) { [weak self] in self?.answer(true) }
        button.accessibilityIdentifier = "approval.allow"
        return button
    }()

    init(store: ChatStore, router: ChatRouter, request: ApprovalRequest, later: @escaping () -> Void) {
        self.store = store
        self.router = router
        self.request = request
        self.later = later
        super.init(appearance: .insetGrouped)
        title = "Approval"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Later", primaryAction: UIAction { [weak self] _ in self?.later() })

        for button in [deny, allow] { button.heightAnchor.constraint(greaterThanOrEqualToConstant: 32).isActive = true }
        let buttons = UIStackView(.horizontal, spacing: 12, distribution: .fillEqually, [deny, allow])
        bar.addSubview(buttons, insets: .init(top: 16, leading: 16, bottom: 16, trailing: 16))
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
        // The bar floats over the list's bottom edge, as `safeAreaBar` does, with a hard edge under it.
        let edge = UIScrollEdgeElementContainerInteraction()
        edge.scrollView = collectionView
        edge.edge = .bottom
        bar.addInteraction(edge)
        collectionView.bottomEdgeEffect.style = .hard

        guard request.tool == "publish_surface", let id = request.arguments["id"]?.string else { return }
        let conversationId = request.conversationId
        Task { [weak self, store] in
            let surface = await store.surfaces(of: conversationId).first { $0.id == id }
            self?.surface = surface
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height = bar.bounds.height
        if collectionView.contentInset.bottom != height {
            collectionView.contentInset.bottom = height
            collectionView.verticalScrollIndicatorInsets.bottom = height
        }
    }

    /// The header sits on the sheet's background, not in a row.
    @objc(collectionView:willDisplayCell:forItemAtIndexPath:)
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let cell = cell as? UICollectionViewListCell else { return }
        cell.backgroundConfiguration = indexPath.section == 0 ? .clear() : cell.defaultBackgroundConfiguration()
    }

    override func sections() -> [FormSection] {
        let title = ToolTitles.title(for: request.tool)
        let conversation = store.meta(request.conversationId)?.title ?? "Conversation \(request.conversationId)"
        var sections = [FormSection(id: "header", rows: [
            .custom(id: "header", make: { ApprovalHeaderView() }, update: { $0.set(title: title, conversation: conversation) }),
        ])]
        if let surface {
            sections.append(FormSection(header: "Widget", rows: [
                .custom(id: "surface", make: { [store] in SurfaceStripView(surface: surface, store: store) }, update: { $0.set(surface) }),
            ]))
        }
        if request.tool == "ssh_exec", let command = request.arguments["command"]?.string {
            // The whole command, as it will run.
            sections.append(FormSection(header: "Command", footer: footer, rows: [
                .value("Host", sshHostLabel),
                .custom(id: "command", make: { () -> SelectableLabel in
                    let label = SelectableLabel(font: .monospaced(.callout))
                    label.accessibilityIdentifier = "approval.command"
                    return label
                }, update: { $0.text = command }),
            ]))
        } else {
            let details = ApprovalDetails.rows(request.arguments)
            if !details.isEmpty {
                sections.append(FormSection(header: "Details", footer: footer, rows: details.map { row in
                    // Long values (a prompt, notes, a link) read better on their own lines.
                    let long = row.value.count > 40 || row.value.contains("\n")
                    return .custom(id: "detail.\(row.key)", make: { ApprovalDetailView(long: long) }, update: { $0.set(label: row.label, value: row.value) })
                }))
            }
        }
        return sections
    }

    private var footer: FormText {
        let font = UIFont.preferredFont(forTextStyle: .footnote)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.secondaryLabel]
        let text = NSMutableAttributedString(string: "Pi calls ", attributes: attributes)
        text.append(NSAttributedString(string: request.tool, attributes: attributes.merging([.font: UIFont.monospaced(.footnote)]) { $1 }))
        text.append(NSAttributedString(string: ". The conversation waits for your answer, even if Pi is closed in the meantime.", attributes: attributes))
        return .attributed(text)
    }

    private var sshHostLabel: String {
        let id = request.arguments["host"]?.string ?? "?"
        return store.sshHosts.first { $0.id == id }.map { "\($0.name) (\($0.address))" } ?? id
    }

    private func answer(_ allow: Bool) {
        answering = true
        Task { await store.answer(request, allow: allow) }
    }
}

/// What Pi wants to do, in words, and where; the tool's own name is in the footer, for those who want the exact call.
private final class ApprovalHeaderView: UIView {
    private let icon = SettingsIconView(symbol: "wrench.and.screwdriver.fill", tint: .systemGray, size: 46)
    private let action = UILabel(font: .preferred(.title3, weight: .semibold), lines: 0)
    private let conversation = UILabel(font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel, lines: 2)

    init() {
        super.init(frame: .zero)
        let text = UIStackView(.vertical, spacing: 2, [action, conversation])
        addSubview(UIStackView(.horizontal, spacing: 14, alignment: .center, [icon, text]), insets: .init(top: 4, leading: -12, bottom: 4, trailing: -12))
        accessibilityIdentifier = "approval.header"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(title: ToolTitles.Title, conversation: String) {
        icon.symbol = title.symbol
        icon.tint = title.tint
        action.text = title.action
        self.conversation.text = "In “\(conversation)”"
    }
}

/// One of a call's arguments: a label and its value side by side, or for a long value, the value under its label.
private final class ApprovalDetailView: UIView {
    private let label: UILabel
    private let value = SelectableLabel()

    init(long: Bool) {
        label = long ? UILabel(font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel, lines: 0) : UILabel(lines: 0)
        super.init(frame: .zero)
        if long {
            addSubview(UIStackView(.vertical, spacing: 4, [label, value]), insets: .init(top: 2, leading: 0, bottom: 2, trailing: 0))
        } else {
            value.textColor = .secondaryLabel
            value.textAlignment = .right
            label.hugging(.horizontal, .defaultHigh)
            addFilling(UIStackView(.horizontal, spacing: 12, alignment: .firstBaseline, [label, value]))
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(label: String, value: String) {
        self.label.text = label
        self.value.text = value
    }
}
