import PiUI
import UIKit

/// A transcript entry as the conversation shows it: messages as they are, and each stretch of tool calls folded into one
/// "Worked" row, with the cards its results draw under it. A Talk to Pi session gets a header where it starts.
enum TranscriptRow: Identifiable {
    /// `resent`: an answer cut off by a crash or eviction, which Pi then asked for again.
    case item(DisplayItem, resent: Bool)
    /// Tool-calling answers in a row, and their results (looked up by call ID).
    case work(id: Int, steps: [DisplayItem])
    /// Where a voice session starts: when, and its spoken lines, which its Play plays in turn.
    case voiceSession(session: String, date: Date?, lines: [DisplayVoice])

    enum ID: Hashable {
        case item(Int)
        // An answer with text and calls is both an item and the start of a work row.
        case work(Int)
        case voice(String)
    }

    var id: ID {
        switch self {
        case let .item(item, _): .item(item.id)
        case let .work(id, _): .work(id)
        case let .voiceSession(session, _, _): .voice(session)
        }
    }

    static func rows(_ items: [DisplayItem]) -> [TranscriptRow] {
        let calls = Set(items.flatMap { $0.toolCalls ?? [] }.map(\.id))
        var rows: [TranscriptRow] = []
        var sessions: Set<String> = []
        let lines = Dictionary(grouping: items.filter { $0.kind == .voice }.compactMap(\.voice), by: \.session)
        for (index, item) in items.enumerated() {
            if let session = item.voice?.session, sessions.insert(session).inserted {
                rows.append(.voiceSession(session: session, date: item.date, lines: lines[session] ?? []))
            }
            switch item.kind {
            case .assistant:
                let hasCalls = !(item.toolCalls ?? []).isEmpty
                let stopped = ["aborted", "error", "length"].contains(item.stopReason ?? "")
                let shown = !(item.text ?? "").isEmpty || !(item.thinking ?? "").isEmpty || !hasCalls || stopped
                if shown {
                    let resent = item.stopReason == "aborted" && index + 1 < items.count && items[index + 1].kind == .assistant
                    rows.append(.item(item, resent: resent))
                }
                guard hasCalls else { continue }
                if !shown, case let .work(id, steps)? = rows.last {
                    rows[rows.count - 1] = .work(id: id, steps: steps + [item])
                } else {
                    rows.append(.work(id: item.id, steps: [item]))
                }
            case .toolResult:
                // Results show with their calls; one whose call is not in view shows on its own.
                if !calls.contains(item.callId ?? "") { rows.append(.item(item, resent: false)) }
            default:
                rows.append(.item(item, resent: false))
            }
        }
        return rows
    }

    /// The answers that end a turn: an assistant message with text whose next row is the user's (or nothing, once the run
    /// is over). These get the Copy, Share and Fork buttons; answers in the middle of a turn keep them in the long-press menu.
    static func turnEnds(_ rows: [TranscriptRow], busy: Bool) -> Set<Int> {
        var ends: Set<Int> = []
        for (index, row) in rows.enumerated() {
            guard case let .item(item, _) = row, item.kind == .assistant, item.noReply != true, !(item.text ?? "").isEmpty else { continue }
            let next = rows.dropFirst(index + 1).first
            switch next {
            case nil: if !busy { ends.insert(item.id) }
            case let .item(following, _)? where following.kind == .user || following.kind == .voice: ends.insert(item.id)
            case .voiceSession?: ends.insert(item.id)
            default: break
            }
        }
        return ends
    }

    /// "8s", "1m 25s".
    static func elapsed(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return total < 60 ? "\(total)s" : "\(total / 60)m \(total % 60)s"
    }
}

/// What a transcript's rows share: the store, the conversation, and the screen's hooks.
@MainActor
final class TranscriptContext {
    let store: ChatStore
    let conversationId: Int
    /// Called by a row the user opens or closes (thinking, tool calls), so the transcript stays where it is.
    var hold: () -> Void = {}
    /// Forks the conversation at a message and opens the fork.
    var fork: (DisplayItem) -> Void = { _ in }
    /// The view whose layout an opening row animates: the transcript's scroll view.
    weak var layoutRoot: UIView?

    init(store: ChatStore, conversationId: Int) {
        self.store = store
        self.conversationId = conversationId
    }

    var state: ConversationState { store.state(conversationId) }

    /// Lays out pending changes (views a row is about to show) without animation, so they open from where they sit.
    func settle(_ changes: () -> Void) {
        UIView.performWithoutAnimation {
            changes()
            layoutRoot?.layoutIfNeeded()
        }
    }

    /// Opens or closes part of a row: holds the transcript's position and animates with `Motion.disclose`.
    func disclose(_ changes: @escaping @MainActor @Sendable () -> Void) {
        hold()
        PiDesign.UIMotion.disclose { [weak self] in
            changes()
            self?.layoutRoot?.layoutIfNeeded()
        }
    }
}

// MARK: - The transcript

/// The transcript, top to bottom: where a fork came from, each `TranscriptRow`, the run's live part and the usage footer.
/// Not lazy (a list's estimated row heights put the end short on open): rows are kept by ID and updated in place, so a
/// streamed frame touches only what changed.
final class TranscriptView: UIView {
    private enum Key: Hashable {
        case row(TranscriptRow.ID)
        case answer(Int)
    }

    let context: TranscriptContext
    /// The message a search hit opened the conversation at: marked until something is sent.
    var found: Int? { didSet { if found != oldValue { setNeedsUpdateProperties() } } }

    private let stack = UIStackView(.vertical, spacing: 12)
    private let forkLabel = IconLabel("", symbol: "arrow.triangle.branch", font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel,
                                      lines: 0)
    private lazy var forkRow = centeredRow(forkLabel)
    private lazy var live = LiveView(context: context)
    private let usage = ConversationUsageFooterView()
    private var views: [Key: UIView] = [:]
    private var shown: (items: [DisplayItem], busy: Bool, found: Int?)?

    init(context: TranscriptContext) {
        self.context = context
        super.init(frame: .zero)
        addSubview(stack, insets: .init(top: 8, leading: 16, bottom: 8, trailing: 16))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// A committed message's row, for scrolling to it.
    func view(forItem id: Int) -> UIView? { views[.row(.item(id))] }

    override func updateProperties() {
        super.updateProperties()
        let store = context.store
        let state = context.state
        let forkOf = store.meta(context.conversationId)?.forkOf
        if let forkOf {
            forkLabel.set("Forked from \(store.meta(forkOf.conversationId)?.title ?? "a conversation")")
        }
        let busy = state.live.busy
        usage.set(usage: state.usage, contextWindow: store.model(state.model)?.contextWindow)
        usage.isHidden = busy || usage.isEmpty
        let items = state.items
        if let shown, shown.busy == busy, shown.found == found, shown.items == items, (forkOf != nil) == (stack.arrangedSubviews.first === forkRow) {
            return
        }
        shown = (items, busy, found)

        let rows = TranscriptRow.rows(items)
        let answers = TranscriptRow.turnEnds(rows, busy: busy)
        var arranged: [UIView] = forkOf != nil ? [forkRow] : []
        var kept: [Key: UIView] = [:]
        for row in rows {
            let key = Key.row(row.id)
            switch row {
            case let .item(item, resent):
                let view = views[key] as? TranscriptItemView ?? TranscriptItemView(context: context)
                view.set(item: item, resent: resent)
                view.highlighted = found == item.id
                kept[key] = view
                arranged.append(view)
                if answers.contains(item.id), let text = item.text, !text.isEmpty {
                    let actions = views[.answer(item.id)] as? AnswerActionsView ?? AnswerActionsView()
                    actions.set(text: text) { [weak context] in context?.fork(item) }
                    kept[.answer(item.id)] = actions
                    arranged.append(actions)
                }
            case let .work(_, steps):
                let view = views[key] as? WorkRowView ?? WorkRowView(context: context)
                view.set(steps: steps)
                kept[key] = view
                arranged.append(view)
            case let .voiceSession(session, date, lines):
                let view = views[key] as? VoiceSessionHeaderView ?? VoiceSessionHeaderView()
                view.set(session: session, date: date, lines: lines)
                kept[key] = view
                arranged.append(view)
            }
        }
        arranged += [live, usage]
        views = kept
        stack.setArranged(arranged)
    }
}

/// `view` centred in a full-width row (`.frame(maxWidth: .infinity)`).
@MainActor
private func centeredRow(_ view: UIView) -> UIView {
    let row = UIView()
    view.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(view)
    NSLayoutConstraint.activate([
        view.topAnchor.constraint(equalTo: row.topAnchor),
        view.bottomAnchor.constraint(equalTo: row.bottomAnchor),
        view.centerXAnchor.constraint(equalTo: row.centerXAnchor),
        view.leadingAnchor.constraint(greaterThanOrEqualTo: row.leadingAnchor),
    ])
    return row
}

/// `view` at the leading side of a full-width row, as wide as it needs.
@MainActor
private func leadingRow(_ view: UIView) -> UIView {
    let row = UIView()
    view.translatesAutoresizingMaskIntoConstraints = false
    row.addSubview(view)
    NSLayoutConstraint.activate([
        view.topAnchor.constraint(equalTo: row.topAnchor),
        view.bottomAnchor.constraint(equalTo: row.bottomAnchor),
        view.leadingAnchor.constraint(equalTo: row.leadingAnchor),
        view.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor),
    ])
    return row
}

/// A chevron that turns down when its row opens.
@MainActor
private func chevron(_ style: UIFont.TextStyle) -> UIImageView {
    let chevron = UIImageView(symbol: "chevron.right", style: style, weight: .semibold, color: .tertiaryLabel)
    chevron.isAccessibilityElement = false
    return chevron
}

/// A `PiChipView` that is a button: the "Worked" and "Thought" rows.
private final class ChipButton: UIControl {
    let chip: PiChipView

    init(content: UIView) {
        chip = PiChipView(content: content)
        super.init(frame: .zero)
        content.isUserInteractionEnabled = false
        chip.isUserInteractionEnabled = false
        addFilling(chip)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isHighlighted: Bool {
        didSet { chip.alpha = isHighlighted ? 0.6 : 1 }
    }
}

// MARK: - Answer actions

/// Under an answer that ends a turn: Copy (which turns into a check for a moment), Share and Fork, small and quiet so
/// they read as tools for the answer above, not as part of it.
final class AnswerActionsView: UIView {
    private var text = ""
    private var fork: () -> Void = {}
    private var copied = false
    private var reset: Task<Void, Never>?
    private lazy var copy = button("doc.on.doc") { [weak self] in self?.copyText() }
    private lazy var share = button("square.and.arrow.up") { [weak self] in self?.shareText() }
    private lazy var forkButton = button("arrow.triangle.branch") { [weak self] in self?.fork() }

    init() {
        super.init(frame: .zero)
        copy.accessibilityLabel = "Copy"
        share.accessibilityLabel = "Share"
        forkButton.accessibilityLabel = "Fork from here"
        let row = UIStackView(.horizontal, spacing: 4, [copy, share, forkButton])
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: -6),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -8),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
        ])
        accessibilityIdentifier = "answer.actions"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { reset?.cancel() }

    func set(text: String, fork: @escaping () -> Void) {
        self.text = text
        self.fork = fork
    }

    private func button(_ symbol: String, action: @escaping () -> Void) -> UIButton {
        let button = UIButton.plain(symbol: symbol, font: .preferred(.footnote, weight: .medium), color: .secondaryLabel, action: action)
        button.configuration?.symbolContentTransition = UISymbolContentTransition(.replace)
        button.size(width: 32, height: 32)
        return button
    }

    private func copyText() {
        UIPasteboard.general.string = text
        Haptics.success()
        setCopied(true)
        reset?.cancel()
        reset = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.setCopied(false)
        }
    }

    private func setCopied(_ copied: Bool) {
        self.copied = copied
        copy.configuration?.image = UIImage(systemName: copied ? "checkmark" : "doc.on.doc")
        copy.accessibilityLabel = copied ? "Copied" : "Copy"
    }

    private func shareText() {
        guard let controller = owningViewController else { return }
        ShareSheet.present([text], from: controller, source: share)
    }
}

// MARK: - Items

/// One committed transcript entry. Long-press for Copy and Fork from here.
final class TranscriptItemView: UIView, UIContextMenuInteractionDelegate {
    private let context: TranscriptContext
    private(set) var item: DisplayItem?
    private var resent = false
    private var content: UIView?
    private let highlight = UIView()

    /// The found message's mark.
    var highlighted = false {
        didSet { highlight.isHidden = !highlighted }
    }

    init(context: TranscriptContext) {
        self.context = context
        super.init(frame: .zero)
        highlight.backgroundColor = UIColor.systemYellow.withAlphaComponent(0.22)
        highlight.layer.cornerRadius = Self.highlightRadius
        highlight.layer.cornerCurve = .continuous
        highlight.isHidden = true
        highlight.isUserInteractionEnabled = false
        highlight.translatesAutoresizingMaskIntoConstraints = false
        addSubview(highlight)
        NSLayoutConstraint.activate([
            highlight.topAnchor.constraint(equalTo: topAnchor, constant: -6),
            highlight.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -6),
            trailingAnchor.constraint(equalTo: highlight.trailingAnchor, constant: -6),
            bottomAnchor.constraint(equalTo: highlight.bottomAnchor, constant: -6),
        ])
        addInteraction(UIContextMenuInteraction(delegate: self))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static let highlightRadius: CGFloat = 16

    func set(item: DisplayItem, resent: Bool) {
        guard item != self.item || resent != self.resent else { return }
        let previous = self.item
        self.item = item
        self.resent = resent
        // An answer and a lone tool result update in place; anything else is drawn again.
        if previous?.kind == item.kind, previous?.noReply == item.noReply, let view = content as? AssistantAnswerView {
            view.set(item: item, resent: resent)
            return
        }
        if previous?.kind == .toolResult, item.kind == .toolResult, let card = content as? ToolCallCardView {
            card.set(call: Self.call(for: item), result: item, live: nil, approval: nil)
            return
        }
        content?.removeFromSuperview()
        let view = makeContent(item, resent: resent)
        content = view
        addSubview(view, insets: .zero)
    }

    private static func call(for result: DisplayItem) -> ToolCallItem {
        ToolCallItem(id: result.callId ?? "", name: result.toolName ?? "tool", arguments: "{}")
    }

    private func makeContent(_ item: DisplayItem, resent: Bool) -> UIView {
        switch item.kind {
        case .user where item.voice != nil:
            return VoiceHandoffView(text: item.text ?? "")
        case .voice:
            guard let voice = item.voice else { return UIView() }
            return VoiceLineView(text: item.text ?? "", voice: voice)
        case .user:
            return userMessage(item)
        case .assistant where item.noReply == true:
            let label = IconLabel(item.text ?? "Nothing to report", symbol: "checkmark.circle", font: .preferredFont(forTextStyle: .caption1),
                                  color: .secondaryLabel, lines: 0)
            return centeredRow(label)
        case .assistant:
            let view = AssistantAnswerView(context: context)
            view.set(item: item, resent: resent)
            return view
        case .toolResult:
            let card = ToolCallCardView(context: context, call: Self.call(for: item))
            card.set(call: Self.call(for: item), result: item, live: nil, approval: nil)
            return card
        case .notice:
            return UILabel(item.text ?? "", font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel, lines: 0, alignment: .center)
        }
    }

    private func userMessage(_ item: DisplayItem) -> UIView {
        let column = UIStackView(.vertical, spacing: 3, alignment: .trailing)
        if let origin = item.origin {
            column.addArrangedSubview(IconLabel(origin, symbol: Self.originSymbol(origin), font: .preferredFont(forTextStyle: .caption2),
                                                color: .secondaryLabel))
        }
        if let skill = item.skill {
            column.addArrangedSubview(SentSkillChipView(store: context.store, name: skill))
        }
        if let attachments = item.attachments, !attachments.isEmpty {
            let strip = SentAttachmentsView(attachments: attachments)
            column.addArrangedSubview(strip)
            strip.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        if (item.attachments == nil && item.skill == nil) || !(item.text ?? "").isEmpty {
            let bubble = UIView()
            bubble.backgroundColor = item.origin == nil ? .tintColor : .systemIndigo
            bubble.layer.cornerRadius = PiDesign.Radius.bubble
            bubble.layer.cornerCurve = .continuous
            let label = UILabel(item.text ?? "", color: .white, lines: 0)
            bubble.addSubview(label, insets: .init(top: 9, leading: 14, bottom: 9, trailing: 14))
            let row = UIView()
            bubble.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(bubble)
            NSLayoutConstraint.activate([
                bubble.topAnchor.constraint(equalTo: row.topAnchor),
                bubble.bottomAnchor.constraint(equalTo: row.bottomAnchor),
                bubble.trailingAnchor.constraint(equalTo: row.trailingAnchor),
                bubble.leadingAnchor.constraint(greaterThanOrEqualTo: row.leadingAnchor, constant: 48),
            ])
            column.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        }
        return column
    }

    private static func originSymbol(_ origin: String) -> String {
        if origin.hasPrefix("Widget") { return "square.grid.2x2" }
        if origin.hasPrefix("Scheduled") || origin.hasPrefix("Run now") { return "clock.arrow.circlepath" }
        if origin.hasPrefix("Notification") { return "bell" }
        if origin.hasPrefix("Share") { return "square.and.arrow.up" }
        return "waveform"
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let item else { return nil }
        var actions: [UIMenuElement] = []
        if let text = item.text, !text.isEmpty {
            actions.append(UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { _ in UIPasteboard.general.string = text })
        }
        if item.kind == .assistant || item.kind == .user {
            actions.append(UIAction(title: "Fork from here", image: UIImage(systemName: "arrow.triangle.branch")) { [weak self] _ in
                self?.context.fork(item)
            })
        }
        guard !actions.isEmpty else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in UIMenu(children: actions) })
    }
}

/// A committed answer: the text (and thinking), and under it why it stopped, when it didn't finish.
private final class AssistantAnswerView: UIView {
    private let answer: AssistantView
    private let note = IconLabel("", symbol: "stop.circle", font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel, lines: 0)

    init(context: TranscriptContext) {
        answer = AssistantView(context: context)
        super.init(frame: .zero)
        addFilling(UIStackView(.vertical, spacing: 12, [answer, note]))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(item: DisplayItem, resent: Bool) {
        answer.set(text: item.text ?? "", thinking: item.thinking ?? "", streaming: false)
        let caption = UIFont.preferredFont(forTextStyle: .caption1)
        let stop: (String, String, UIFont, UIColor)? = switch item.stopReason {
        case "aborted" where resent: ("Interrupted when Pi was closed; asked again", "arrow.clockwise.circle", caption, .secondaryLabel)
        case "aborted": ("Stopped", "stop.circle", caption, .secondaryLabel)
        case "error": (item.error ?? "The model request failed", "exclamationmark.triangle.fill", .preferredFont(forTextStyle: .footnote), .systemRed)
        case "length": ("The answer hit the length limit", "scissors", caption, .secondaryLabel)
        default: nil
        }
        note.isHidden = stop == nil
        guard let stop else { return }
        note.set(stop.0, symbol: stop.1)
        note.label.font = stop.2
        note.label.textColor = stop.3
        note.imageView.preferredSymbolConfiguration = .init(font: stop.2)
        note.imageView.tintColor = stop.3
    }
}

/// A user message's attachments above its bubble: images open full size, links open like any link (Settings › Links).
private final class SentAttachmentsView: UIView {
    private let scroll = UIScrollView()
    private let row = UIStackView(.horizontal, spacing: 6, alignment: .center)
    private var placed = false

    init(attachments: [DisplayAttachment]) {
        super.init(frame: .zero)
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = false
        scroll.addSubview(row, pinnedTo: scroll.contentLayoutGuide)
        row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor).isActive = true
        addSubview(scroll, insets: .init(top: 0, leading: 48, bottom: 0, trailing: 0))
        var height: CGFloat = 0
        for attachment in attachments {
            let look = attachment.look
            let chip: AttachmentChipView
            switch look {
            case let .image(file):
                chip = AttachmentChipView(look: .image(file: file), height: 120)
                chip.isAccessibilityElement = true
                chip.accessibilityLabel = "Image"
                chip.accessibilityTraits = [.image, .button]
                chip.addGestureRecognizer(Tap { [weak self] in self?.view(file) })
                height = max(height, 120)
            case let .link(_, url):
                chip = AttachmentChipView(look: look)
                chip.accessibilityTraits = .link
                chip.addGestureRecognizer(Tap { ChatRouter.openLink(url) })
                height = max(height, 64)
            case .text:
                chip = AttachmentChipView(look: look)
                height = max(height, 64)
            }
            row.addArrangedSubview(chip)
        }
        heightAnchor.constraint(equalToConstant: height).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Trailing, as the bubble: chips narrower than the row sit at its end, and a wider row starts scrolled to it.
        let width = row.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        let inset = max(0, scroll.bounds.width - width)
        if scroll.contentInset.left != inset { scroll.contentInset.left = inset }
        if !placed, scroll.bounds.width > 0, width > 0 {
            placed = true
            scroll.contentOffset.x = max(-inset, width - scroll.bounds.width)
        }
    }

    private func view(_ file: String) {
        guard let controller = owningViewController else { return }
        let navigation = UINavigationController(rootViewController: AttachmentViewerController(file: file))
        controller.topPresented.present(navigation, animated: true)
    }

    /// A tap that runs a closure.
    private final class Tap: UITapGestureRecognizer {
        private let action: () -> Void

        init(_ action: @escaping () -> Void) {
            self.action = action
            super.init(target: nil, action: nil)
            addTarget(self, action: #selector(fire))
        }

        @objc private func fire() { action() }
    }
}

/// A sent image, full size, with Done.
private final class AttachmentViewerController: UIViewController {
    private let file: String

    init(file: String) {
        self.file = file
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.addSubview(AttachmentImageView(file: file, maxPixel: 2400, fit: true), pinnedTo: view.safeAreaLayoutGuide)
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }
}

// MARK: - Work

/// A stretch of tool calls as one row: "Worked 11s · 2 steps", which opens to each call's card. Calls waiting for
/// approval stay open, and the results' cards (native ones and the agent's surfaces) always show under it.
final class WorkRowView: UIView {
    private let context: TranscriptContext
    private(set) var steps: [DisplayItem] = []
    private var expanded = false
    private let stack = UIStackView(.vertical, spacing: 10)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let icon = UIImageView(symbol: "apple.terminal", style: .subheadline, color: .secondaryLabel)
    private let summary = UILabel(nil, font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel)
    private let shimmer = ShimmerLabel(text: "", active: true)
    private let turn = chevron(.caption2)
    private lazy var header = ChipButton(content: UIStackView(.horizontal, spacing: 8, alignment: .center, [spinner, icon, summary, shimmer, turn]))
    private lazy var headerRow = leadingRow(header)
    private let chips = ToolChipsView()
    private let sources = ContextCardsView()
    private var cards: [String: ToolCallCardView] = [:]
    private var results: [String: (result: DisplayItem, view: UIView)] = [:]
    private var ticker: Ticker?
    private var shownSources: [ContextSource] = []
    private var shownChips: [String] = []
    /// What the last update found, for opening and closing between updates.
    private var waiting: Set<String> = []
    private var running = false

    init(context: TranscriptContext) {
        self.context = context
        super.init(frame: .zero)
        spinner.transform = CGAffineTransform(scaleX: 0.7, y: 0.7)
        spinner.hidesWhenStopped = true
        header.accessibilityIdentifier = "work.row"
        header.on(.touchUpInside) { [weak self] in self?.toggle() }
        chips.accessibilityIdentifier = "work.chips"
        addFilling(stack)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(steps: [DisplayItem]) {
        guard steps != self.steps else { return }
        self.steps = steps
        setNeedsUpdateProperties()
    }

    /// "8s", "1m 25s".
    static func elapsed(_ seconds: TimeInterval) -> String { TranscriptRow.elapsed(seconds) }

    override func updateProperties() {
        super.updateProperties()
        update()
        applyVisibility()
    }

    /// Everything but what is open: the header, chips, cards and result cards.
    private func update() {
        let store = context.store
        let state = context.state
        let calls = steps.flatMap { $0.toolCalls ?? [] }
        let all = state.results
        let results = calls.compactMap { all[$0.id] }
        // Only an unfinished row reads the live state, so finished rows are not redrawn with every streamed frame.
        running = results.count < calls.count && state.live.busy
        let approvals = store.approvals.filter { $0.conversationId == state.id }
        waiting = Set(approvals.map(\.callId))
        let failed = results.contains(where: \.isFailure)

        if running { spinner.startAnimating() } else { spinner.stopAnimating() }
        icon.isHidden = running
        let declined = results.contains(where: \.isDeclined)
        icon.image = UIImage(systemName: failed ? "exclamationmark.triangle" : declined ? "hand.raised" : "apple.terminal")
        icon.tintColor = failed ? PiDesign.UIPalette.warning : .secondaryLabel
        header.chip.tint = failed && !running ? PiDesign.UIPalette.warning : nil
        summary.isHidden = running
        shimmer.isHidden = !running
        if running, let start = steps.first?.date {
            // Ticks every second; a new step shows at once.
            let text = Self.summary(calls: calls, results: results, running: true, seconds: Date().timeIntervalSince(start))
            if shimmer.text != text { shimmer.text = text }
            header.accessibilityLabel = text
            if ticker == nil {
                ticker = Ticker { [weak self] in
                    guard let self else { return }
                    let calls = self.steps.flatMap { $0.toolCalls ?? [] }
                    let results = calls.compactMap { self.context.state.results[$0.id] }
                    self.shimmer.text = Self.summary(calls: calls, results: results, running: true, seconds: Date().timeIntervalSince(start))
                    self.header.accessibilityLabel = self.shimmer.text
                }
            }
        } else {
            ticker = nil
            summary.text = Self.summary(calls: calls, results: results, running: running, seconds: duration(results))
            if running { shimmer.text = summary.text ?? "" }
            header.accessibilityLabel = summary.text
        }

        // While it runs, each step as a chip, so the work can be followed without opening the row.
        if running {
            let statuses: [(id: String, name: String, status: ToolStatus)] = calls.map { call in
                let status = ToolStatus(result: all[call.id], waiting: waiting.contains(call.id), live: state.liveTool(call.id))
                return (id: call.id, name: call.name, status: status)
            }
            let signature = statuses.map { "\($0.id)\($0.status)" }
            if signature != shownChips {
                let grew = signature.count != shownChips.count && !shownChips.isEmpty
                shownChips = signature
                if grew, window != nil {
                    PiDesign.UIMotion.state { [chips] in chips.set(statuses) }
                } else {
                    chips.set(statuses)
                }
            }
        }
        let sources = ContextSource.sources(calls, results: all)
        if sources != shownSources {
            shownSources = sources
            self.sources.set(sources)
        }

        // Each call's card, built when first shown; open while expanded or waiting for approval.
        for call in calls where expanded || waiting.contains(call.id) || cards[call.id] != nil {
            let card = cards[call.id] ?? ToolCallCardView(context: context, call: call)
            cards[call.id] = card
            card.set(call: call, result: all[call.id], live: running ? state.liveTool(call.id) : nil,
                     approval: approvals.first { $0.callId == call.id })
        }

        // The results' cards.
        for call in calls {
            guard let result = all[call.id] else { continue }
            if let shown = self.results[call.id], shown.result == result, !(shown.view is SurfaceStripView || shown.view is UILabel) { continue }
            self.results[call.id] = (result, card(call, result, reusing: self.results[call.id]?.view))
        }

        arrange(calls: calls)
    }

    private func arrange(calls: [ToolCallItem]) {
        var arranged: [UIView] = [headerRow, chips]
        if !shownSources.isEmpty { arranged.append(sources) }
        arranged += calls.compactMap { cards[$0.id] }
        arranged += calls.compactMap { results[$0.id]?.view }.filter { !($0 is EmptyResult) }
        stack.setArranged(arranged)
    }

    /// Shows what is open: every card while expanded, else only those waiting for approval.
    private func applyVisibility(expanded: Bool? = nil) {
        let expanded = expanded ?? self.expanded
        chips.isHidden = !(running && !expanded)
        for (id, card) in cards {
            let open = expanded || waiting.contains(id)
            card.isHidden = !open
            card.alpha = open ? 1 : 0
        }
        turn.transform = expanded ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
    }

    private func toggle() {
        let was = expanded
        expanded.toggle()
        // The cards are made, as they were, before the animation, so they open from where they sit.
        context.settle {
            update()
            applyVisibility(expanded: was)
        }
        context.disclose { [weak self] in self?.applyVisibility() }
    }

    private func card(_ call: ToolCallItem, _ result: DisplayItem, reusing view: UIView?) -> UIView {
        if let surface = result.surface {
            if context.store.states[surface.conversationId]?.latestSurfaceCall[surface.id].map({ $0 == call.id }) ?? true {
                if let strip = view as? SurfaceStripView {
                    strip.set(surface)
                    return strip
                }
                return SurfaceStripView(surface: surface, store: context.store)
            }
            let text = "\(surface.id) version \(surface.version); newer below"
            if let label = view as? UILabel, label.text == text { return label }
            return UILabel(text, font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel, lines: 0)
        }
        guard let content = ResultCardContent(call: call, result: result) else { return EmptyResult() }
        if let card = view as? ResultCardView {
            card.set(content)
            return card
        }
        return ResultCardView(content: content, store: context.store)
    }

    /// A result with no card.
    private final class EmptyResult: UIView {}

    /// From the first answer to the last result; nil without timestamps (entries from before they were shown).
    private func duration(_ results: [DisplayItem]) -> TimeInterval? {
        guard let start = steps.first?.date, let end = results.compactMap(\.date).max(), end >= start else { return nil }
        return end.timeIntervalSince(start)
    }

    private static func summary(calls: [ToolCallItem], results: [DisplayItem], running: Bool, seconds: TimeInterval?) -> String {
        let time = seconds.map { " \(elapsed($0))" } ?? ""
        var parts = ["\(running ? "Working" : "Worked")\(time)", calls.count == 1 ? "1 step" : "\(calls.count) steps"]
        let failed = results.filter(\.isFailure).count
        if failed > 0 { parts.append("\(failed) failed") }
        let declined = results.filter(\.isDeclined).count
        if declined > 0 { parts.append("\(declined) declined") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Live

/// The streamed partial answer of the current run, and what the run is doing.
final class LiveView: UIView {
    private let context: TranscriptContext
    private let stack = UIStackView(.vertical, spacing: 12)
    private lazy var answer = AssistantView(context: context)
    private let retry = IconLabel("", symbol: "arrow.clockwise", font: .preferredFont(forTextStyle: .caption1), color: .systemOrange, lines: 0)
    private let compaction = IconLabel("", symbol: "exclamationmark.triangle", font: .preferredFont(forTextStyle: .caption1), color: .systemOrange,
                                       lines: 0)
    private lazy var status = LiveStatusRowView(context: context)

    init(context: TranscriptContext) {
        self.context = context
        super.init(frame: .zero)
        stack.addArrangedSubview(answer)
        stack.addArrangedSubview(retry)
        stack.addArrangedSubview(compaction)
        stack.addArrangedSubview(status)
        addFilling(stack)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateProperties() {
        super.updateProperties()
        let live = context.state.live
        if let generation = live.generation, !(generation.text.isEmpty && generation.thinking.isEmpty) {
            answer.set(text: generation.text, thinking: generation.thinking, streaming: true)
            answer.isHidden = false
        } else {
            answer.isHidden = true
        }
        if let error = live.generation?.retry?.error { retry.set("Retrying: \(error)") }
        retry.isHidden = live.generation?.retry == nil
        if let error = live.compactionError { compaction.set("Summarizing failed: \(error)") }
        compaction.isHidden = live.compactionError == nil
        status.isHidden = !live.busy
        isHidden = answer.isHidden && retry.isHidden && compaction.isHidden && status.isHidden
    }
}

/// The run's step and how long it has been going ("Thinking 8s", "Waiting for you"), the same words as its Live Activity.
final class LiveStatusRowView: UIView {
    private let context: TranscriptContext
    private var chip: PiChipView!
    private let icon = UIImageView(symbol: "sparkle", style: .subheadline)
    private let waitingLabel = UILabel("Waiting for you", font: .preferredFont(forTextStyle: .subheadline))
    private let shimmer = ShimmerLabel(text: "", active: true)
    private let time = UILabel(nil, font: UIFont.preferredFont(forTextStyle: .subheadline).monospacedDigits(), color: .secondaryLabel)
    private var ticker: Ticker?
    private var tickingSince: Date?
    private var pulsing = false

    init(context: TranscriptContext) {
        self.context = context
        super.init(frame: .zero)
        icon.size(width: 22)
        time.hugging(.horizontal)
        let row = UIStackView(.horizontal, spacing: 10, alignment: .center, [icon, waitingLabel, shimmer, SpacerView(), time])
        chip = PiChipView(content: row, insets: .init(top: 10, leading: 14, bottom: 10, trailing: 14))
        addFilling(chip)
        accessibilityIdentifier = "live.status"
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateProperties() {
        super.updateProperties()
        let store = context.store
        let state = context.state
        let approval = store.approvals.first { $0.conversationId == state.id }
        let status = RunActivities.status(state.live, approval: approval, waitingForNetwork: store.waitingForNetwork)
        icon.image = UIImage(systemName: approval != nil ? "hand.raised.fill" : status.symbol)
        icon.tintColor = approval != nil ? PiDesign.UIPalette.warning : .tintColor
        let pulse = approval == nil && !UIAccessibility.isReduceMotionEnabled
        if pulse != pulsing {
            pulsing = pulse
            if pulse { icon.addSymbolEffect(.pulse) } else { icon.removeAllSymbolEffects() }
        }
        waitingLabel.isHidden = approval == nil
        shimmer.isHidden = approval != nil
        let text = status.status.replacingOccurrences(of: "…", with: "")
        if shimmer.text != text { shimmer.text = text }
        chip.tint = approval != nil ? PiDesign.UIPalette.warning : nil
        accessibilityLabel = approval != nil ? "Waiting for you" : text
        let since = state.busySince
        if since != tickingSince {
            tickingSince = since
            ticker = since.map { since in
                Ticker { [weak self] in
                    self?.time.text = TranscriptRow.elapsed(Date().timeIntervalSince(since))
                    self?.accessibilityValue = self?.time.text
                }
            }
        }
        time.isHidden = since == nil
    }
}

// MARK: - Answers and tool calls

/// An answer: its thinking behind a "Thought" chip that opens to it, and its text as Markdown.
final class AssistantView: UIView {
    private let context: TranscriptContext
    private(set) var text = ""
    private(set) var thinking = ""
    private(set) var streaming = false
    private var showThinking = false
    private var configured = false
    private let stack = UIStackView(.vertical, spacing: 8)
    private let shimmer = ShimmerLabel(text: "Thought", active: false)
    private let turn = chevron(.caption2)
    private lazy var chipButton: ChipButton = {
        let brain = UIImageView(symbol: "brain", style: .subheadline, color: .secondaryLabel)
        return ChipButton(content: UIStackView(.horizontal, spacing: 8, alignment: .center, [brain, shimmer, turn]))
    }()
    private lazy var chipRow = leadingRow(chipButton)
    private let thoughts = SelectableLabel(font: .preferredFont(forTextStyle: .footnote), color: .secondaryLabel)
    private lazy var quote: UIView = {
        // The reasoning as a quote: a rule down its side, so it reads as Pi's notes, not its answer.
        let rule = UIView()
        rule.backgroundColor = PiDesign.UIPalette.hairlineStrong
        rule.layer.cornerRadius = 1
        rule.size(width: 2)
        let row = UIStackView(.horizontal, spacing: 10, alignment: .fill, [rule, thoughts])
        let container = UIView()
        container.addSubview(row, insets: .init(top: 0, leading: 6, bottom: 0, trailing: 0))
        return container
    }()
    private let markdown = MarkdownView()

    init(context: TranscriptContext) {
        self.context = context
        super.init(frame: .zero)
        chipButton.on(.touchUpInside) { [weak self] in self?.toggle() }
        quote.isHidden = true
        stack.setArranged([chipRow, quote, markdown])
        addFilling(stack)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(text: String, thinking: String, streaming: Bool) {
        guard !configured || text != self.text || thinking != self.thinking || streaming != self.streaming else { return }
        configured = true
        self.text = text
        self.thinking = thinking
        self.streaming = streaming
        chipRow.isHidden = thinking.isEmpty
        let thinkingNow = streaming && text.isEmpty
        let label = thinkingNow ? "Thinking" : "Thought"
        if shimmer.text != label { shimmer.text = label }
        if shimmer.active != thinkingNow { shimmer.active = thinkingNow }
        chipButton.accessibilityLabel = label
        if showThinking, thoughts.text != thinking { thoughts.text = thinking }
        if showThinking, thinking.isEmpty { quote.isHidden = true }
        markdown.isHidden = text.isEmpty
        if markdown.source != text { markdown.source = text }
    }

    private func toggle() {
        showThinking.toggle()
        let open = showThinking
        if open { context.settle { thoughts.text = thinking } }
        context.disclose { [weak self] in
            guard let self else { return }
            self.quote.isHidden = !open
            self.quote.alpha = open ? 1 : 0
            self.turn.transform = open ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
        }
    }
}

/// One tool call: its status, and when opened its arguments and output. A call waiting for approval asks inline, with
/// the approval sheet's glass buttons.
final class ToolCallCardView: UIView {
    private let context: TranscriptContext
    private(set) var call: ToolCallItem
    private var result: DisplayItem?
    private var live: LiveTool?
    private var approval: ApprovalRequest?
    private var configured = false
    private var expanded = false
    private var status: ToolStatus?
    private let surface = PiSurfaceView(elevation: .flat, radius: PiDesign.Radius.control)
    private let stack = UIStackView(.vertical, spacing: 8)
    private let statusIcon = ToolStatusIconView(status: .pending)
    private let name = UILabel(nil, font: .monospaced(.subheadline, weight: .medium))
    private let statusLabel = UILabel(nil, font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel)
    private let turn = chevron(.caption1)
    private let header = UIControl()
    private let approvalBox = UIStackView(.vertical, spacing: 8)
    private let detail = UIStackView(.vertical, spacing: 8)
    private let code = SelectableLabel(font: PiDesign.UIType.codeSmall, color: .secondaryLabel)
    private let declined = UILabel("You declined this, so Pi didn't run it.", font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel,
                                   lines: 0)
    private lazy var output = ToolOutputBlockView()

    init(context: TranscriptContext, call: ToolCallItem) {
        self.context = context
        self.call = call
        super.init(frame: .zero)
        name.adjustsFontSizeToFitWidth = true
        name.minimumScaleFactor = 0.7
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.hugging(.horizontal)
        let headerRow = UIStackView(.horizontal, spacing: 8, alignment: .center, [statusIcon, name, SpacerView(), statusLabel, turn])
        headerRow.isUserInteractionEnabled = false
        header.addFilling(headerRow)
        header.isAccessibilityElement = true
        header.accessibilityTraits = .button
        header.on(.touchUpInside) { [weak self] in self?.toggle() }

        let codeBox = UIView()
        codeBox.backgroundColor = PiDesign.UIPalette.sunken
        codeBox.layer.cornerRadius = PiDesign.Radius.chip
        codeBox.layer.cornerCurve = .continuous
        let s = PiDesign.Space.s, m = PiDesign.Space.m
        codeBox.addSubview(code, insets: .init(top: s, leading: s, bottom: s, trailing: s))
        detail.setArranged([codeBox, declined])
        detail.isHidden = true
        approvalBox.isHidden = true

        stack.setArranged([header, approvalBox, detail])
        surface.addSubview(stack, insets: .init(top: m, leading: m, bottom: m, trailing: m))
        addFilling(surface)
        accessibilityIdentifier = "tool.\(call.name)"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(call: ToolCallItem, result: DisplayItem?, live: LiveTool?, approval: ApprovalRequest?) {
        guard !configured || call != self.call || result != self.result || live != self.live || approval != self.approval else { return }
        let approvalChanged = !configured || approval != self.approval
        configured = true
        self.call = call
        self.result = result
        self.live = live
        self.approval = approval
        accessibilityIdentifier = "tool.\(call.name)"
        name.text = call.name
        let status = ToolStatus(result: result, waiting: approval != nil, live: live)
        if status != self.status {
            let animated = self.status != nil && window != nil
            self.status = status
            let apply = { [statusIcon, statusLabel] in
                statusIcon.status = status
                statusLabel.text = status.label
                statusLabel.textColor = status == .failed ? status.tint : .secondaryLabel
            }
            if animated {
                UIView.transition(with: statusLabel, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction], animations: apply)
            } else {
                apply()
            }
        }
        header.accessibilityLabel = "\(call.name), \(status.label)"
        if approvalChanged { layoutApproval() }
        surface.fill = approval != nil ? PiDesign.UIPalette.warning.withAlphaComponent(0.08) : nil
        if expanded { fillDetail() }
    }

    private func layoutApproval() {
        approvalBox.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard let approval else {
            approvalBox.isHidden = true
            return
        }
        approvalBox.isHidden = false
        // A Code Mode script's call asks on the codemode row: name the script's tool and what it would do.
        let question = UILabel("\(ToolTitles.action(for: approval.tool))?", font: .preferred(.subheadline, weight: .semibold), lines: 0)
        approvalBox.addArrangedSubview(question)
        if approval.tool != call.name {
            var lines: [UIView] = [UILabel("From the script: \(approval.tool)", font: .monospaced(.caption1), color: .secondaryLabel, lines: 0)]
            lines += ApprovalDetails.rows(approval.arguments).map { row in
                UILabel("\(row.label): \(row.value)", font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel, lines: 2)
            }
            approvalBox.addArrangedSubview(UIStackView(.vertical, spacing: 2, lines))
        }
        // The same glass buttons as the approval sheet, Deny first as there.
        let store = context.store
        let deny = UIButton.glass("Deny", size: .small) { Task { await store.answer(approval, allow: false) } }
        deny.configuration?.baseForegroundColor = .systemRed
        let allow = UIButton.glass("Allow", prominent: true, tint: PiDesign.UIPalette.success, size: .small) {
            Task { await store.answer(approval, allow: true) }
        }
        let glass = UIVisualEffectView(effect: UIGlassContainerEffect())
        glass.contentView.addFilling(UIStackView(.horizontal, spacing: 8, [deny, allow]))
        approvalBox.addArrangedSubview(leadingRow(glass))
    }

    /// The arguments and output, filled in while open.
    private func fillDetail() {
        let text = call.name == "codemode" ? scriptCode(call.arguments) : prettyJSON(call.arguments)
        if code.text != text { code.text = text }
        declined.isHidden = result?.isDeclined != true
        if result?.isDeclined != true, let output = result?.text ?? live?.output, !output.isEmpty {
            self.output.set(output: output, isError: result?.isError == true)
            if self.output.superview == nil { detail.addArrangedSubview(self.output) }
            self.output.isHidden = false
        } else if self.output.superview != nil {
            self.output.isHidden = true
        }
    }

    private func toggle() {
        expanded.toggle()
        let open = expanded
        if open { context.settle { fillDetail() } }
        context.disclose { [weak self] in
            guard let self else { return }
            self.detail.isHidden = !open
            self.detail.alpha = open ? 1 : 0
            self.turn.transform = open ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
            self.surface.elevation = open ? .raised : .flat
        }
    }
}
