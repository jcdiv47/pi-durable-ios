import PhotosUI
import PiRuntime
import PiUI
import UIKit
import UniformTypeIdentifiers

/// A conversation: its transcript, and the composer under it, which rises with the keyboard. The header names the model,
/// or how long Pi has been working; the toolbar talks to Pi here, exports, archives and deletes.
final class ConversationViewController: UIViewController, PHPickerViewControllerDelegate, UIDocumentPickerDelegate {
    let store: ChatStore
    let router: ChatRouter
    let conversationId: Int
    private let context: TranscriptContext
    private let scrollView = TranscriptScrollView()
    private let transcript: TranscriptView
    private let composer: ComposerView
    private let welcome = ConversationWelcomeView()
    private let header: ConversationHeaderView
    private var welcomeShown = false
    /// The message a search hit opened the conversation at: marked until something is sent.
    private var found: Int? { didSet { transcript.found = found } }
    /// The transcript stays at the found message, rather than following its end, until the user scrolls or sends.
    private var atFound = false

    private lazy var voiceItem: UIBarButtonItem = {
        // Talk to Pi in this conversation: what is said and asked goes here.
        let item = UIBarButtonItem(image: UIImage(systemName: "waveform"), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.router.push(.voice(continuing: self.conversationId))
        })
        item.accessibilityLabel = "Talk to Pi here"
        item.accessibilityIdentifier = "conversation.voice"
        return item
    }()

    private lazy var moreItem: UIBarButtonItem = {
        let menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.moreActions() ?? [])
        }])
        let item = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: menu)
        item.accessibilityLabel = "More"
        item.accessibilityIdentifier = "conversation.more"
        return item
    }()

    private var state: ConversationState { store.state(conversationId) }
    private var meta: ConversationMeta? { store.meta(conversationId) }

    init(store: ChatStore, router: ChatRouter, conversationId: Int) {
        self.store = store
        self.router = router
        self.conversationId = conversationId
        context = TranscriptContext(store: store, conversationId: conversationId)
        transcript = TranscriptView(context: context)
        composer = ComposerView(store: store, conversationId: conversationId)
        header = ConversationHeaderView(store: store, conversationId: conversationId)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = "Conversation"
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.titleView = header
        navigationItem.rightBarButtonItems = [moreItem, voiceItem]

        scrollView.keyboardDismissMode = .interactive
        scrollView.alwaysBounceVertical = true
        scrollView.contentInsetAdjustmentBehavior = .automatic
        view.addSubview(scrollView, insets: .zero)
        scrollView.addSubview(transcript, pinnedTo: scrollView.contentLayoutGuide)
        transcript.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor).isActive = true
        setContentScrollView(scrollView)

        context.layoutRoot = scrollView
        context.hold = { [weak scrollView] in scrollView?.hold() }
        context.fork = { [weak self] item in self?.fork(at: item) }
        scrollView.anchor = { [weak self] in self?.foundFrame() }
        // The user takes over from the found message.
        scrollView.userScrolled = { [weak self] in self?.atFound = false }

        welcome.translatesAutoresizingMaskIntoConstraints = false
        welcome.isHidden = true
        welcome.alpha = 0
        welcome.pick = { [weak self] prompt in self?.composer.fill(prompt) }
        view.addSubview(welcome)

        composer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(composer)
        // The composer is the transcript's bottom bar: content scrolls under it with the scroll edge effect.
        let edge = UIScrollEdgeElementContainerInteraction()
        edge.scrollView = scrollView
        edge.edge = .bottom
        composer.addInteraction(edge)
        NSLayoutConstraint.activate([
            composer.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            composer.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            composer.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            welcome.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            welcome.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            welcome.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            welcome.bottomAnchor.constraint(equalTo: composer.topAnchor),
        ])
        composer.sent = { [weak self] in
            self?.found = nil
            self?.atFound = false
        }
        composer.idleChanged = { [weak self] in self?.setNeedsUpdateProperties() }
        composer.choosePhotos = { [weak self] in self?.choosePhotos() }
        composer.takePhoto = { [weak self] in self?.takePhoto() }
        composer.importFiles = { [weak self] in self?.importFiles() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if let message = store.takeFoundMessage(conversationId) {
            found = message
            atFound = true
        }
        store.conversationAppeared(conversationId)
        store.watch(conversationId)
        // What was left here last time; a screen that stayed alive under a pushed one still holds it.
        if let kept = store.takeComposerDraft(conversationId) { composer.restore(kept) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        BackSwipeStopsPlayback.install(on: navigationController)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        VoicePlayback.shared.stop()
        store.conversationDisappeared(conversationId)
        composer.voice.cancel()
        store.keepComposerDraft(composer.draftToKeep, for: conversationId)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The room the composer and the keyboard take; changed in the keyboard's animation, so the transcript moves with it.
        scrollView.setBottomInset(max(0, view.bounds.height - composer.frame.minY - view.safeAreaInsets.bottom))
        // The bar lays a title view out at its ideal width after a cancelled back swipe, and a long title's ideal width
        // runs past the screen. Capped to the room between the bar's buttons, the title truncates instead.
        header.maxWidth = max(view.bounds.width - 136, 120)
    }

    override func updateProperties() {
        super.updateProperties()
        let state = state
        let meta = meta
        title = meta?.title ?? "Conversation"
        voiceItem.isEnabled = store.phase == .ready
        moreItem.isEnabled = store.phase == .ready && meta != nil
        // A share sheet item opened to edit, whether this screen is new or was here already.
        if store.drafts[conversationId] != nil {
            Task { @MainActor [weak self] in self?.takeDraft() }
        }

        let showWelcome = state.loaded && state.items.isEmpty && !state.live.busy
        if showWelcome {
            welcome.modelLine = ConversationHeaderView.modelLine(store: store, state: state)
            // The suggestions step aside once something is typed or attached.
            welcome.set(suggestions: composer.isIdle ? ConversationWelcomeView.suggestions(offline: state.model?.provider == "scripted") : [])
        }
        if showWelcome != welcomeShown {
            welcomeShown = showWelcome
            if showWelcome {
                welcome.isHidden = false
                welcome.setNeedsLayout()
            }
            let animated = view.window != nil
            UIView.animate(withDuration: animated ? 0.2 : 0, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.welcome.alpha = showWelcome ? 1 : 0
            } completion: { _ in
                if !self.welcomeShown { self.welcome.isHidden = true }
            }
        }
    }

    /// Back to the screen under this conversation, once it is archived or deleted.
    private func leave() {
        router.pop(.conversation(conversationId))
    }

    /// A share sheet item opened to edit: its text goes ahead of anything typed, its attachments after the ones here.
    private func takeDraft() {
        guard let shared = store.takeDraft(conversationId) else { return }
        composer.prepend(text: shared.text, attachments: shared.attachments, after: true)
    }

    private func fork(at item: DisplayItem) {
        Task {
            if let fork = await store.fork(conversationId, at: item.id) { router.push(.conversation(fork.id)) }
        }
    }

    /// The found message's frame in the transcript, while the transcript keeps to it.
    private func foundFrame() -> CGRect? {
        guard atFound, let found, let row = transcript.view(forItem: found) else { return nil }
        transcript.layoutIfNeeded()
        return row.convert(row.bounds, to: scrollView)
    }

    private func moreActions() -> [UIMenuElement] {
        guard let meta else { return [] }
        var actions: [UIMenuElement] = [ShareSheet.exportAction(id: meta.id, title: meta.title, from: self) { [weak self] in self?.moreItem }]
        if meta.archivedAt == nil {
            actions.append(UIAction(title: "Archive", image: UIImage(systemName: "archivebox")) { [weak self] _ in
                guard let self else { return }
                Task {
                    await self.store.archive(meta.id)
                    self.leave()
                }
            })
        }
        actions.append(UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            guard let self else { return }
            ConversationDialogs.confirmDelete(meta, store: self.store, from: self) { [weak self] in self?.leave() }
        })
        return actions
    }

    // MARK: Attaching

    /// Photos: up to ten images.
    private func choosePhotos() {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 10
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        topPresented.present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        // Item providers load from any thread.
        nonisolated(unsafe) let providers = results.map(\.itemProvider)
        guard !providers.isEmpty else { return }
        composer.attach {
            var loaded: [Attachment] = []
            for provider in providers {
                if let data = await Self.imageData(provider), let image = Attachments.saveImage(data) { loaded.append(image) }
            }
            return loaded
        }
    }

    private nonisolated static func imageData(_ provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(for: .image) { data, _ in continuation.resume(returning: data) }
        }
    }

    /// Camera: one new photo.
    private func takePhoto() {
        CameraPicker.present(from: self) { [weak self] data in
            guard let data else { return }
            self?.composer.attach { Attachments.saveImage(data).map { [$0] } ?? [] }
        }
    }

    /// Files: images, PDFs and text files.
    private func importFiles() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image, .pdf, .text, .json, .sourceCode], asCopy: false)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        topPresented.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        composer.attach {
            urls.compactMap { url in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return Attachments.file(url)
            }
        }
    }
}

// MARK: - Scrolling

/// The transcript's scroll view, which keeps to the end as Messages does: it follows the transcript as it grows unless
/// the user is dragging or a row was just opened, starts at the top while the transcript is short, and moves up as the
/// keyboard (or the composer) takes room and back down as it gives it back, on the keyboard's own curve. It keeps out of
/// the way while the user drags, or interactive dismissal gets stuck.
final class TranscriptScrollView: UIScrollView {
    /// What to keep in view instead of the end as the transcript grows (the found message, centred), in content coordinates.
    var anchor: (() -> CGRect?)?
    /// The user started a drag.
    var userScrolled: (() -> Void)?
    private var heldUntil = Date.distantPast
    private var followedHeight: CGFloat = -1
    private var userDragging = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Not while the user drags or the scroll settles, including a cancelled dismissal.
    var allowsAutomaticScrolling: Bool { !userDragging && !isTracking && !isDragging && !isDecelerating }

    /// Whether a change in the transcript's height should take it to the end.
    var followsContent: Bool { allowsAutomaticScrolling && Date() >= heldUntil }

    /// A row the user opens or closes changes the transcript's height too; don't follow it through its animation.
    func hold() { heldUntil = Date().addingTimeInterval(0.6) }

    @objc private func panned(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            userDragging = true
            userScrolled?()
        case .ended, .cancelled, .failed:
            userDragging = false
        default:
            break
        }
    }

    private var minOffset: CGFloat { -adjustedContentInset.top }
    private var maxOffset: CGFloat { max(minOffset, contentSize.height + adjustedContentInset.bottom - bounds.height) }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Follow the laid-out transcript, including thinking, tool calls and result cards. A row the user opens stays
        // where it is.
        guard contentSize.height != followedHeight else { return }
        followedHeight = contentSize.height
        if followsContent { follow() }
    }

    /// To the end, or to the anchor, centred.
    func follow() {
        if let rect = anchor?() {
            let visible = bounds.height - adjustedContentInset.top - adjustedContentInset.bottom
            contentOffset.y = min(max(rect.midY - adjustedContentInset.top - visible / 2, minOffset), maxOffset)
        } else {
            contentOffset.y = maxOffset
        }
    }

    /// The room under the transcript (the composer and the keyboard). The content moves with it unless the user is
    /// scrolling; called from layout in the keyboard's animation, it moves on the keyboard's curve.
    func setBottomInset(_ inset: CGFloat) {
        let old = contentInset.bottom
        guard inset != old else { return }
        let from = contentOffset.y
        contentInset.bottom = inset
        verticalScrollIndicatorInsets.bottom = inset
        guard allowsAutomaticScrolling, followedHeight >= 0 else { return }
        contentOffset.y = min(max(from + inset - old, minOffset), maxOffset)
    }
}

// MARK: - Header

/// The title, and under it the model, or while a run goes how long it has been working, or that it waits for you.
/// Until something is sent, the model line is a menu that picks this conversation's model and effort.
final class ConversationHeaderView: UIView {
    let store: ChatStore
    let conversationId: Int
    private let title = UILabel(nil, font: .preferredFont(forTextStyle: .headline), alignment: .center)
    private let subtitle = UILabel(nil, font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel, alignment: .center)
    private let modelButton = UIButton(configuration: .plain())
    private lazy var stack = UIStackView(.vertical, spacing: 0, alignment: .center, [title, subtitle, modelButton])
    private var ticker: Ticker?
    private var tickingSince: Date?

    /// The widest the header may be: the room between the bar's buttons.
    var maxWidth: CGFloat = .greatestFiniteMagnitude {
        didSet { if maxWidth != oldValue { invalidateIntrinsicContentSize() } }
    }

    init(store: ChatStore, conversationId: Int) {
        self.store = store
        self.conversationId = conversationId
        super.init(frame: .zero)
        title.lineBreakMode = .byTruncatingTail
        subtitle.lineBreakMode = .byTruncatingTail
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "chevron.down")
        config.imagePlacement = .trailing
        config.imagePadding = 2
        config.preferredSymbolConfigurationForImage = .init(font: .preferredFont(forTextStyle: .caption1), scale: .small)
        config.contentInsets = .zero
        config.baseForegroundColor = .secondaryLabel
        config.titleLineBreakMode = .byTruncatingTail
        config.titleTextAttributesTransformer = .init { var a = $0; a.font = .preferredFont(forTextStyle: .caption1); return a }
        modelButton.configuration = config
        modelButton.showsMenuAsPrimaryAction = true
        modelButton.accessibilityIdentifier = "conversation.modelMenu"
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            title.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),
            subtitle.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),
            modelButton.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),
        ])
        accessibilityIdentifier = "conversation.header"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        let size = stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        return CGSize(width: min(size.width, maxWidth), height: size.height)
    }

    /// The model the conversation started with, and its effort unless thinking is off. New conversations start with
    /// Settings' defaults, and the header's menu changes them until something is sent.
    static func modelLine(store: ChatStore, state: ConversationState) -> String {
        // Nothing until the transcript has loaded, rather than a moment of "No model".
        guard state.model != nil else { return state.loaded ? store.modelName(nil) : " " }
        let name = store.modelName(state.model)
        return state.thinkingLevel == "off" ? name : "\(name) · \(ThinkingLevel.name(state.thinkingLevel)) effort"
    }

    override func updateProperties() {
        super.updateProperties()
        let meta = store.meta(conversationId)
        let state = store.state(conversationId)
        let line = Self.modelLine(store: store, state: state)
        title.text = meta?.title ?? "Conversation"
        let waiting = store.approvals.contains { $0.conversationId == conversationId }
        let workingSince = state.live.busy ? state.busySince : nil
        let menu = !waiting && workingSince == nil && meta?.started == false && state.model != nil
        subtitle.isHidden = menu
        modelButton.isHidden = !menu
        subtitle.textColor = waiting ? .systemOrange : .secondaryLabel
        let caption = UIFont.preferredFont(forTextStyle: .caption1)
        subtitle.font = workingSince != nil ? caption.monospacedDigits() : caption
        if workingSince != tickingSince || waiting {
            tickingSince = waiting ? nil : workingSince
            ticker = nil
        }
        if waiting {
            subtitle.text = "Waiting for you"
        } else if let since = workingSince {
            if ticker == nil {
                ticker = Ticker { [weak self] in
                    self?.subtitle.text = "Working · \(TranscriptRow.elapsed(Date().timeIntervalSince(since)))"
                    self?.refreshAccessibility()
                }
            }
        } else if menu {
            modelButton.configuration?.title = line
            modelButton.menu = modelMenu(state: state)
        } else {
            subtitle.text = line
        }
        // The model menu of a new conversation stays its own element, so VoiceOver can open it.
        isAccessibilityElement = !menu
        refreshAccessibility()
        invalidateIntrinsicContentSize()
    }

    private func refreshAccessibility() {
        accessibilityLabel = [title.text, subtitle.isHidden ? nil : subtitle.text].compactMap { $0 }.joined(separator: ", ")
    }

    /// The model picker and, for a model that thinks, the effort picker. The effort carries over to a new model, clamped
    /// to what it supports; Settings' defaults stay.
    private func modelMenu(state: ConversationState) -> UIMenu {
        let store = store
        let id = conversationId
        let levels = store.model(state.model)?.thinkingLevels ?? []
        let selected = state.model ?? store.defaultModel
        let current = levels.count > 1 ? state.thinkingLevel : store.defaultThinking
        let models = UIMenu(title: "Model", options: [.displayInline, .singleSelection], children: store.models.map { model in
            UIAction(title: "\(model.name) · \(model.providerName)", state: model.ref == selected ? .on : .off) { _ in
                let supported = store.model(model.ref)?.thinkingLevels ?? []
                let level = ThinkingLevel.clamp(current, to: supported)
                Task { await store.setModel(id, model.ref, thinking: level) }
            }
        })
        var children: [UIMenuElement] = [models]
        if levels.count > 1, let model = state.model {
            let chosen = ThinkingLevel.clamp(state.thinkingLevel, to: levels)
            children.append(UIMenu(title: "Effort", subtitle: ThinkingLevel.name(chosen), image: UIImage(systemName: ThinkingLevel.symbol(chosen)),
                                   options: .singleSelection, children: levels.map { level in
                UIAction(title: ThinkingLevel.name(level), image: UIImage(systemName: ThinkingLevel.symbol(level)),
                         state: level == chosen ? .on : .off) { _ in
                    Task { await store.setModel(id, model, thinking: level) }
                }
            }))
        }
        return UIMenu(children: children)
    }
}

// MARK: - Welcome

/// A new conversation's empty page: the logo, the model it runs on, and a few things to try, each of which fills the
/// composer (to edit before sending) rather than sending, so nothing reaches a provider without the user's say.
final class ConversationWelcomeView: UIView {
    struct Suggestion: Hashable {
        let symbol: String
        let tint: UIColor
        let title: String
        let prompt: String
    }

    /// With the offline demo model, prompts that start with the words it answers to (js/src/app/scripted.ts).
    static func suggestions(offline: Bool) -> [Suggestion] {
        offline ? [
            Suggestion(symbol: "calendar", tint: .systemRed, title: "What's on my calendar today?", prompt: "Calendar for today"),
            Suggestion(symbol: "checklist", tint: .systemOrange, title: "Make a checklist card", prompt: "Card with a checklist for my errands"),
            Suggestion(symbol: "square.grid.2x2.fill", tint: .systemCyan, title: "Design a morning widget", prompt: "Widget for my morning"),
            Suggestion(symbol: "text.alignleft", tint: .systemIndigo, title: "Show what answers look like", prompt: "Markdown sample"),
        ] : [
            Suggestion(symbol: "calendar", tint: .systemRed, title: "What's on my calendar today?", prompt: "What's on my calendar today?"),
            Suggestion(symbol: "checklist", tint: .systemOrange, title: "Remind me to water the plants",
                       prompt: "Remind me to water the plants at 6 pm"),
            Suggestion(symbol: "square.grid.2x2.fill", tint: .systemCyan, title: "Make a widget for my day",
                       prompt: "Make a Home Screen widget with my steps and my next event"),
            Suggestion(symbol: "timer", tint: .systemPink, title: "Set a 10 minute timer", prompt: "Set a timer for 10 minutes"),
        ]
    }

    var pick: ((String) -> Void)?
    var modelLine = "" {
        didSet { if modelLine != oldValue { model.text = modelLine } }
    }

    private let model = UILabel(nil, font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel, lines: 0, alignment: .center)
    private let list = UIStackView(.vertical, spacing: 8)
    private lazy var listRow: UIView = {
        let row = UIView()
        list.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(list)
        let width = list.widthAnchor.constraint(equalTo: row.widthAnchor)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: row.topAnchor, constant: 28),
            list.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            list.centerXAnchor.constraint(equalTo: row.centerXAnchor),
            list.widthAnchor.constraint(lessThanOrEqualToConstant: 380),
            list.widthAnchor.constraint(lessThanOrEqualTo: row.widthAnchor),
            width,
        ])
        return row
    }()
    private lazy var content: UIStackView = {
        let logo = PiLogoView(size: 44)
        logo.isAccessibilityElement = false
        logo.isUserInteractionEnabled = false
        let heading = UILabel("Ask Pi anything", font: .preferred(.title2, weight: .semibold), lines: 0, alignment: .center)
        let stack = UIStackView(.vertical, spacing: 0, alignment: .center, [logo, heading, model, listRow])
        stack.setCustomSpacing(16, after: logo)
        stack.setCustomSpacing(4, after: heading)
        listRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }()
    private var suggestions: [Suggestion] = []
    /// Whether the suggestions fit under the rest; without them when they don't (`ViewThatFits`).
    private var fits = true
    private var measured: (width: CGFloat, height: CGFloat, count: Int)?
    private var appeared = false

    init() {
        super.init(frame: .zero)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: 24),
            content.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
        ])
        listRow.isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The page takes touches only on its buttons; the transcript under it keeps the rest.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        var view: UIView? = hit
        while let current = view, current !== self {
            if current is UIControl { return hit }
            view = current.superview
        }
        return nil
    }

    func set(suggestions: [Suggestion]) {
        guard suggestions != self.suggestions else { return }
        let wasEmpty = self.suggestions.isEmpty
        self.suggestions = suggestions
        if !suggestions.isEmpty {
            list.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for suggestion in suggestions { list.addArrangedSubview(button(suggestion)) }
        }
        // Only the suggestions come and go here; nothing else in the conversation animates with them.
        if wasEmpty != suggestions.isEmpty, appeared, window != nil {
            UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                self.showList()
                self.layoutIfNeeded()
            }
        } else {
            setNeedsLayout()
        }
    }

    private func showList() {
        let hidden = suggestions.isEmpty || !fits
        if listRow.isHidden != hidden { listRow.isHidden = hidden }
        listRow.alpha = hidden ? 0 : 1
    }

    override func layoutSubviews() {
        let count = list.arrangedSubviews.count
        if count > 0, bounds.width > 48, measured.map({ $0 != (bounds.width, bounds.height, count) }) ?? true {
            measured = (bounds.width, bounds.height, count)
            let width = bounds.width - 48
            let list = self.list.systemLayoutSizeFitting(CGSize(width: min(width, 380), height: 0), withHorizontalFittingPriority: .required,
                                                         verticalFittingPriority: .fittingSizeLevel).height + 28
            let all = content.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required,
                                                      verticalFittingPriority: .fittingSizeLevel).height
            fits = (listRow.isHidden ? all + list : all) <= bounds.height
        }
        showList()
        super.layoutSubviews()
        if !listRow.isHidden, !appeared, !isHidden, window != nil {
            appeared = true
            reveal()
        }
    }

    /// The suggestions rise in one after another the first time they show.
    private func reveal() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        for (index, view) in list.arrangedSubviews.enumerated() {
            view.alpha = 0
            view.transform = CGAffineTransform(translationX: 0, y: 8)
            UIView.animate(withDuration: 0.3, delay: 0.05 * Double(index), options: [.curveEaseOut, .allowUserInteraction]) {
                view.alpha = 1
                view.transform = .identity
            }
        }
    }

    private func button(_ suggestion: Suggestion) -> UIView {
        let glassEffect = UIGlassEffect(style: .regular)
        glassEffect.isInteractive = true
        let glass = UIVisualEffectView(effect: glassEffect)
        glass.cornerConfiguration = .corners(radius: .fixed(Self.radius))
        let icon = UIImageView(symbol: suggestion.symbol, style: .body, weight: .medium, color: suggestion.tint)
        icon.size(width: 24)
        let title = UILabel(suggestion.title, lines: 0)
        let arrow = UIImageView(symbol: "arrow.up.left", style: .footnote, weight: .semibold, color: .tertiaryLabel)
        let row = UIStackView(.horizontal, spacing: 12, alignment: .center, [icon, title, SpacerView(), arrow])
        row.isUserInteractionEnabled = false
        let control = UIControl()
        control.addSubview(row, insets: .init(top: 13, leading: 16, bottom: 13, trailing: 16))
        control.on(.touchUpInside) { [weak self] in self?.pick?(suggestion.prompt) }
        control.isAccessibilityElement = true
        control.accessibilityLabel = suggestion.title
        control.accessibilityTraits = .button
        control.accessibilityHint = "Puts it in the message field"
        control.accessibilityIdentifier = "welcome.suggestion"
        glass.contentView.addFilling(control)
        return glass
    }

    private static let radius: CGFloat = 18
}

// MARK: - Composer

/// Attach in a circle before the field, and Send (or Stop) in one after it, always there; over them, the queue and the
/// "/" menu. Holds the draft: its text, attachments and skill.
final class ComposerView: UIView {
    let store: ChatStore
    let conversationId: Int
    let voice = VoiceInput()

    /// A message went (the screen lets go of the found message).
    var sent: (() -> Void)?
    /// The composer became empty, or stopped being.
    var idleChanged: (() -> Void)?
    var choosePhotos: (() -> Void)?
    var takePhoto: (() -> Void)?
    var importFiles: (() -> Void)?

    private var draft = "" {
        didSet { if draft != oldValue { changed(wasIdle: oldValue.isEmpty && attachments.isEmpty && skill == nil) } }
    }
    /// Photos, camera shots and files for the next message.
    private var attachments: [Attachment] = [] {
        didSet { if attachments != oldValue { changed(wasIdle: draft.isEmpty && oldValue.isEmpty && skill == nil) } }
    }
    /// A skill picked from the "/" menu: the next message runs it.
    private var skill: String? {
        didSet { if skill != oldValue { changed(wasIdle: draft.isEmpty && attachments.isEmpty && oldValue == nil) } }
    }
    /// Attachments being read and downscaled.
    private var attaching = 0 { didSet { setNeedsUpdateProperties() } }
    /// Queued messages with a withdraw or steer in flight.
    private var queueActions: Set<Int> = [] { didSet { setNeedsUpdateProperties() } }

    /// The height of a one-line field, and of the Attach button beside it.
    static let fieldHeight: CGFloat = 44

    private let queueStack = UIStackView(.vertical)
    private lazy var queueBox = glass(radius: 20, content: queueStack)
    private lazy var suggestions = SkillSuggestionsView { [weak self] picked in
        guard let self else { return }
        self.skill = picked.name
        self.setDraft("")
        self.field.wantsFocus = true
    }
    private lazy var attachButton = makeAttachButton()
    private let primary = UIButton(configuration: .glass())
    private let field = ComposerTextView()
    private let mic = UIButton(configuration: .plain())
    private lazy var micBox: UIView = {
        let box = UIView()
        box.addSubview(mic, insets: .init(top: 6, leading: 6, bottom: 6, trailing: 6))
        return box
    }()
    private lazy var skillChip = SkillChipView(name: "") { [weak self] in self?.skill = nil }
    private lazy var skillRow: UIView = {
        let row = UIView()
        skillChip.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(skillChip)
        NSLayoutConstraint.activate([
            skillChip.topAnchor.constraint(equalTo: row.topAnchor, constant: 8),
            skillChip.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            skillChip.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 8),
            skillChip.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor, constant: -8),
        ])
        return row
    }()
    private lazy var strip = AttachmentStripView { [weak self] removed in self?.attachments.removeAll { $0.id == removed.id } }
    private let attachSpinner = UIActivityIndicatorView(style: .medium)
    private let unseen = IconLabel("This model can't see images", symbol: "eye.slash", font: .preferredFont(forTextStyle: .caption1),
                                   color: .secondaryLabel)
    private lazy var attachmentsBox: UIView = {
        strip.size(height: 64)
        attachSpinner.hugging(.horizontal)
        let row = UIStackView(.horizontal, spacing: 8, alignment: .center, [strip, attachSpinner])
        let column = UIStackView(.vertical, spacing: 6, alignment: .leading, [row, unseen])
        row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
        let box = UIView()
        box.addSubview(column, insets: .init(top: 8, leading: 8, bottom: 0, trailing: 8))
        return box
    }()
    private lazy var textRow: UIView = {
        let text = UIView()
        text.addSubview(field, insets: .init(top: 11, leading: 16, bottom: 11, trailing: 0))
        let row = UIStackView(.horizontal, spacing: 4, alignment: .bottom, [text, micBox])
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.fieldHeight).isActive = true
        return row
    }()
    private lazy var recording = RecordingView(voice: voice)
    private lazy var transcribing: UIView = {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        let row = UIStackView(.horizontal, spacing: 8, alignment: .center, [spinner, UILabel("Transcribing…", color: .secondaryLabel), SpacerView()])
        let box = UIView()
        box.addSubview(row, insets: .init(top: 0, leading: 16, bottom: 0, trailing: 16))
        box.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.fieldHeight).isActive = true
        box.accessibilityIdentifier = "voice.transcribing"
        return box
    }()
    private lazy var fieldStack = UIStackView(.vertical, spacing: 0, [skillRow, attachmentsBox, textRow, recording, transcribing])
    private lazy var fieldBox = glass(radius: Self.fieldHeight / 2, content: fieldStack)
    private lazy var stack = UIStackView(.vertical, spacing: 8, [queueBox, suggestions])

    private struct Shape: Equatable {
        var queue: [Int]
        var suggestions: Bool
        var skill: Bool
        var attachments: [UUID]
        var attaching: Bool
        var unseen: Bool
        var phase: VoiceInput.Phase
        var stops: Bool
        var enabled: Bool
    }

    private var shape: Shape?
    private var shownQueue: ([QueuedMessage], Set<Int>)?
    private var shownPhase = VoiceInput.Phase.idle
    private var alerting = false

    init(store: ChatStore, conversationId: Int) {
        self.store = store
        self.conversationId = conversationId
        super.init(frame: .zero)
        field.changed = { [weak self] text in self?.draft = text }
        field.pasteImages = { [weak self] providers in
            // Item providers load from any thread.
            nonisolated(unsafe) let providers = providers
            self?.attach { await Attachments.load(providers) }
        }

        var micConfig = UIButton.Configuration.plain()
        micConfig.image = UIImage(systemName: "mic")
        micConfig.preferredSymbolConfigurationForImage = .init(pointSize: 18, weight: .medium)
        micConfig.baseForegroundColor = .secondaryLabel
        micConfig.contentInsets = .zero
        mic.configuration = micConfig
        mic.size(width: 32, height: 32)
        mic.accessibilityLabel = "Dictate"
        mic.accessibilityIdentifier = "voice.start"
        mic.addAction(UIAction { [weak self] _ in self?.startVoice() }, for: .primaryActionTriggered)

        primary.size(width: Self.fieldHeight, height: Self.fieldHeight)
        primary.addAction(UIAction { [weak self] _ in self?.primaryTapped() }, for: .primaryActionTriggered)

        attachSpinner.hidesWhenStopped = false
        attachSpinner.startAnimating()
        recording.cancel = { [weak self] in self?.voice.cancel() }
        recording.done = { [weak self] in self?.voice.finish() }

        let row = UIStackView(.horizontal, spacing: 8, alignment: .bottom, [attachButton, fieldBox, primary])
        let merging = UIGlassContainerEffect()
        merging.spacing = 8
        let container = UIVisualEffectView(effect: merging)
        container.contentView.addFilling(row)
        stack.addArrangedSubview(container)
        addSubview(stack, insets: .init(top: 8, leading: 16, bottom: 8, trailing: 16))
        for view in [queueBox, suggestions, skillRow, attachmentsBox, recording, transcribing] { view.isHidden = true }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var state: ConversationState { store.state(conversationId) }

    /// Nothing typed, attached or picked, and no voice input.
    var isIdle: Bool { draft.isEmpty && attachments.isEmpty && skill == nil && voice.phase == .idle }

    /// What to keep for when the conversation opens again.
    var draftToKeep: ChatStore.Draft { .init(text: draft, attachments: attachments, skill: skill) }

    private var hasDraft: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty || skill != nil }

    private func changed(wasIdle: Bool) {
        setNeedsUpdateProperties()
        if wasIdle != (draft.isEmpty && attachments.isEmpty && skill == nil) { idleChanged?() }
    }

    private func setDraft(_ text: String) {
        draft = text
        field.text = text
    }

    /// A suggestion from the welcome page: in the field, to edit before sending.
    func fill(_ prompt: String) {
        setDraft(prompt)
        field.wantsFocus = true
    }

    /// Text and attachments put back in the composer: `text` ahead of what is typed; `attachments` after the ones here
    /// when `after`, else ahead of them.
    func prepend(text: String, attachments: [Attachment], skill: String? = nil, after: Bool) {
        setDraft([text, draft].filter { !$0.isEmpty }.joined(separator: "\n"))
        self.attachments = after ? self.attachments + attachments : attachments + self.attachments
        if let skill { self.skill = skill }
        field.wantsFocus = true
    }

    /// What was left here last time, unless it is what the composer already holds.
    func restore(_ kept: ChatStore.Draft) {
        guard kept != draftToKeep else { return }
        setDraft([draft, kept.text].filter { !$0.isEmpty }.joined(separator: "\n"))
        attachments += kept.attachments
        skill = skill ?? kept.skill
    }

    func attach(_ work: @escaping @Sendable () async -> [Attachment]) {
        attaching += 1
        Task {
            let loaded = await Task.detached(operation: work).value
            attachments += loaded
            attaching -= 1
        }
    }

    // MARK: Updating

    /// The "/" menu's skills while a "/" command is typed at the start of an otherwise empty composer.
    private var suggestedSkills: [SkillLibrary.Skill] {
        guard skill == nil, attachments.isEmpty, let query = SkillSuggestionsView.query(draft) else { return [] }
        return SkillSuggestionsView.matches(store.invocableSkills, query)
    }

    private var imagesUnseen: Bool {
        store.model(state.model)?.images == false && attachments.contains { if case .image = $0.content { true } else { false } }
    }

    override func updateProperties() {
        super.updateProperties()
        let state = state
        let busy = state.live.busy
        let phase = voice.phase
        voiceFeedback(phase)

        let queue = state.queue
        if shownQueue == nil || shownQueue!.0 != queue || shownQueue!.1 != queueActions {
            shownQueue = (queue, queueActions)
            layoutQueue(queue)
        }
        let suggested = suggestedSkills
        if !suggested.isEmpty { suggestions.set(suggested) }
        if let skill { skillChip.name = skill }
        strip.set(attachments)
        field.placeholder = skill.map { "Add to /\($0)" } ?? (busy ? "Queue a message" : "Message")

        // Send, or Stop while an answer runs and the field is empty. Text typed during an answer is queued. Dimmed while
        // there is nothing to send, attachments are loading, or voice input is on.
        let stops = busy && !hasDraft
        let enabled = stops || (hasDraft && attaching == 0 && phase == .idle)
        primary.accessibilityLabel = stops ? "Stop" : busy ? "Queue" : "Send"
        primary.accessibilityIdentifier = stops ? "stop" : "send"
        // The mic while the field is empty; typing doesn't animate the composer.
        micBox.isHidden = !draft.isEmpty

        let shape = Shape(queue: queue.map(\.id), suggestions: !suggested.isEmpty, skill: skill != nil, attachments: attachments.map(\.id),
                          attaching: attaching > 0, unseen: imagesUnseen, phase: phase, stops: stops, enabled: enabled)
        guard shape != self.shape else { return }
        let animated = self.shape != nil && window != nil
        self.shape = shape
        if animated {
            PiDesign.UIMotion.snappy { [weak self] in
                self?.apply(shape)
                self?.superview?.layoutIfNeeded()
            }
        } else {
            apply(shape)
        }
    }

    private func apply(_ shape: Shape) {
        queueBox.isHidden = shape.queue.isEmpty
        queueBox.alpha = shape.queue.isEmpty ? 0 : 1
        suggestions.isHidden = !shape.suggestions
        suggestions.alpha = shape.suggestions ? 1 : 0
        skillRow.isHidden = !shape.skill
        attachmentsBox.isHidden = shape.attachments.isEmpty && !shape.attaching
        attachSpinner.isHidden = !shape.attaching
        unseen.isHidden = !shape.unseen
        textRow.isHidden = shape.phase != .idle
        recording.isHidden = shape.phase != .recording
        transcribing.isHidden = shape.phase != .transcribing

        var config: UIButton.Configuration = shape.enabled ? .prominentGlass() : .glass()
        config.image = UIImage(systemName: shape.stops ? "stop.fill" : "arrow.up")
        config.preferredSymbolConfigurationForImage = .init(pointSize: shape.stops ? 15 : 18, weight: .bold)
        config.symbolContentTransition = UISymbolContentTransition(.replace)
        config.baseForegroundColor = shape.enabled ? .white : .tertiaryLabel
        config.contentInsets = .zero
        config.cornerStyle = .capsule
        primary.configuration = config
        primary.isEnabled = shape.enabled
    }

    /// The composer's haptics and alert for voice input.
    private func voiceFeedback(_ phase: VoiceInput.Phase) {
        if phase != shownPhase {
            if phase == .recording { Haptics.impact(.medium) } else if shownPhase == .recording { Haptics.impact(.light) }
            shownPhase = phase
        }
        if let error = voice.error, !alerting {
            alerting = true
            // Out of the update: presenting changes the screen.
            Task { @MainActor [weak self] in self?.alert(error) }
        }
    }

    private func alert(_ error: String) {
        guard let controller = owningViewController else {
            alerting = false
            return
        }
        let alert = UIAlertController(title: "Voice input", message: error, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            self?.voice.error = nil
            self?.alerting = false
        })
        controller.topPresented.present(alert, animated: true)
    }

    // MARK: Actions

    private func makeAttachButton() -> UIButton {
        var config = UIButton.Configuration.glass()
        config.image = UIImage(systemName: "plus")
        config.preferredSymbolConfigurationForImage = .init(pointSize: 20, weight: .medium)
        config.baseForegroundColor = .label
        config.contentInsets = .zero
        config.cornerStyle = .capsule
        let button = UIButton(configuration: config)
        button.size(width: Self.fieldHeight, height: Self.fieldHeight)
        button.showsMenuAsPrimaryAction = true
        // Photos, Camera (one new photo) and Files (images, PDFs, text files).
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
                completion([
                    UIAction(title: "Photos", image: UIImage(systemName: "photo.on.rectangle")) { _ in self?.choosePhotos?() },
                    UIAction(title: "Camera", image: UIImage(systemName: "camera"), attributes: CameraPicker.isAvailable ? [] : .disabled) { _ in
                        self?.takePhoto?()
                    },
                    UIAction(title: "Files", image: UIImage(systemName: "folder")) { _ in self?.importFiles?() },
                ])
        }])
        button.accessibilityLabel = "Attach"
        button.accessibilityIdentifier = "attach.menu"
        return button
    }

    /// Starts voice input; the transcript goes into the field, to edit before sending.
    private func startVoice() {
        field.wantsFocus = false
        let store = store
        let id = conversationId
        Task {
            await voice.start(diagnostics: store.diagnostics) { text in store.addDraft(text, to: id) }
        }
    }

    private func primaryTapped() {
        guard let shape, shape.enabled else { return }
        if shape.stops {
            let store = store
            let id = conversationId
            Task { await store.abort(id) }
            return
        }
        let text = draft
        let sending = attachments
        let ran = skill
        field.wantsFocus = false
        setDraft("")
        attachments = []
        skill = nil
        Haptics.impact(.light)
        sent?()
        let store = store
        let id = conversationId
        Task { await store.send(text, attachments: sending, skill: ran, to: id) }
    }

    // MARK: Queue

    /// Messages waiting for the answer to finish. Each can steer the answer, go back to the composer, or be removed.
    private func layoutQueue(_ queue: [QueuedMessage]) {
        let store = store
        let id = conversationId
        var rows: [UIView] = []
        for (index, message) in queue.enumerated() {
            if index > 0 { rows.append(ComposerDividerView(leading: 40)) }
            rows.append(QueuedRowView(
                message: message,
                working: queueActions.contains(message.id),
                steer: { [weak self] in self?.act(on: message) { await store.steer(message, in: id) } },
                edit: { [weak self] in self?.edit(message) },
                remove: { [weak self] in self?.act(on: message) { _ = await store.withdraw(message, from: id) } }
            ))
        }
        queueStack.setArranged(rows)
    }

    private func act(on message: QueuedMessage, _ action: @escaping @MainActor () async -> Void) {
        guard queueActions.insert(message.id).inserted else { return }
        Task {
            await action()
            queueActions.remove(message.id)
        }
    }

    /// Withdraws a queued message into the composer, its text and attachments ahead of what is already there.
    private func edit(_ message: QueuedMessage) {
        let store = store
        let id = conversationId
        act(on: message) { [weak self] in
            guard let taken = await store.takeBack(message, from: id) else { return }
            self?.prepend(text: taken.text, attachments: taken.attachments, skill: taken.skill, after: false)
        }
    }

    private func glass(radius: CGFloat, content: UIView) -> UIVisualEffectView {
        let view = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
        view.cornerConfiguration = .corners(radius: .fixed(radius))
        view.contentView.addFilling(content)
        return view
    }
}

/// In place of the text while voice input records: Cancel, the input level, the time, and Done.
private final class RecordingView: UIView {
    var cancel: (() -> Void)?
    var done: (() -> Void)?
    private let voice: VoiceInput
    private let time = UILabel(nil, font: UIFont.preferredFont(forTextStyle: .subheadline).monospacedDigits(), color: .secondaryLabel)
    private var ticker: Ticker?
    private var tickingFrom: Date?

    init(voice: VoiceInput) {
        self.voice = voice
        super.init(frame: .zero)
        let cancel = UIButton.plain(symbol: "xmark", font: .systemFont(ofSize: 15, weight: .semibold), color: .secondaryLabel) { [weak self] in
            self?.cancel?()
        }
        cancel.size(width: 32, height: 32)
        cancel.accessibilityLabel = "Cancel"
        cancel.accessibilityIdentifier = "voice.cancel"
        var doneConfig = UIButton.Configuration.filled()
        doneConfig.image = UIImage(systemName: "checkmark")
        doneConfig.preferredSymbolConfigurationForImage = .init(pointSize: 15, weight: .bold)
        doneConfig.baseForegroundColor = .white
        doneConfig.cornerStyle = .capsule
        doneConfig.contentInsets = .zero
        let done = UIButton(configuration: doneConfig, primaryAction: UIAction { [weak self] _ in self?.done?() })
        done.size(width: 32, height: 32)
        done.accessibilityLabel = "Done"
        done.accessibilityIdentifier = "voice.done"
        time.hugging(.horizontal)
        let levels = VoiceLevelsView(voice: voice)
        let row = UIStackView(.horizontal, spacing: 8, alignment: .center, [cancel, levels, time, done])
        addSubview(row, insets: .init(top: 0, leading: 6, bottom: 0, trailing: 6))
        heightAnchor.constraint(greaterThanOrEqualToConstant: ComposerView.fieldHeight).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateProperties() {
        super.updateProperties()
        let since = voice.phase == .recording ? voice.startedAt : nil
        guard since != tickingFrom else { return }
        tickingFrom = since
        time.isHidden = since == nil
        ticker = since.map { since in
            Ticker { [weak self] in
                self?.time.text = Duration.seconds(Date().timeIntervalSince(since)).formatted(.time(pattern: .minuteSecond))
            }
        }
    }
}

/// The microphone's recent input levels as bars, newest on the right.
private final class VoiceLevelsView: UIView {
    private let voice: VoiceInput
    private let row = UIStackView(.horizontal, spacing: 3, alignment: .center)
    private var bars: [UIView] = []

    init(voice: VoiceInput) {
        self.voice = voice
        super.init(frame: .zero)
        let centered = UIView()
        row.translatesAutoresizingMaskIntoConstraints = false
        centered.addSubview(row)
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: centered.centerXAnchor),
            row.topAnchor.constraint(equalTo: centered.topAnchor),
            row.bottomAnchor.constraint(equalTo: centered.bottomAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: centered.leadingAnchor),
        ])
        addFilling(centered)
        heightAnchor.constraint(equalToConstant: 24).isActive = true
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        bars.forEach { $0.backgroundColor = tintColor }
    }

    override func updateProperties() {
        super.updateProperties()
        let levels = voice.levels
        while bars.count < levels.count {
            let bar = UIView()
            bar.backgroundColor = tintColor
            bar.layer.cornerRadius = 1.5
            bar.size(width: 3, height: 24)
            bars.append(bar)
            row.addArrangedSubview(bar)
        }
        // Full height, scaled: a scale is drawn, not laid out, so each level update moves no other view.
        let apply = { [bars] in
            for (bar, level) in zip(bars, levels) {
                bar.transform = CGAffineTransform(scaleX: 1, y: (4 + CGFloat(level) * 20) / 24)
            }
        }
        if window != nil {
            UIView.animate(withDuration: 0.06, delay: 0, options: [.curveLinear, .beginFromCurrentState, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }
}

/// A message waiting in the queue: tap to edit it; Steer sends it now; ✕ removes it.
private final class QueuedRowView: UIView, UIContextMenuInteractionDelegate {
    private let message: QueuedMessage
    private let working: Bool
    private let steer: () -> Void
    private let edit: () -> Void
    private let remove: () -> Void

    init(message: QueuedMessage, working: Bool, steer: @escaping () -> Void, edit: @escaping () -> Void, remove: @escaping () -> Void) {
        self.message = message
        self.working = working
        self.steer = steer
        self.edit = edit
        self.remove = remove
        super.init(frame: .zero)
        let icon = UIImageView(symbol: message.steering ? "arrow.turn.down.right" : "clock", style: .footnote,
                               color: message.steering ? .tintColor : .secondaryLabel)
        icon.size(width: 20)
        icon.isAccessibilityElement = false
        let subtitle = message.steering ? "Sent when the running tools finish" : "Sent when this answer finishes"
        let text = UIStackView(.vertical, spacing: 1, [
            UILabel(message.text, font: .preferredFont(forTextStyle: .subheadline), lines: 2),
            UILabel(subtitle, font: .preferredFont(forTextStyle: .caption2), color: .secondaryLabel),
        ])
        text.isUserInteractionEnabled = false
        let body = UIControl()
        body.addFilling(text)
        body.on(.touchUpInside) { [weak self] in self?.edit() }
        body.isAccessibilityElement = true
        body.accessibilityLabel = "\(message.text), \(subtitle)"
        body.accessibilityTraits = .button
        body.accessibilityHint = "Edits the message"
        var views: [UIView] = [icon, body]
        if working {
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            views.append(spinner)
        } else {
            if !message.steering {
                let steerButton = UIButton.glass("Steer", size: .small) { [weak self] in self?.steer() }
                steerButton.configuration?.titleTextAttributesTransformer = .init { attributes in
                    var attributes = attributes
                    attributes.font = .preferred(.footnote, weight: .semibold)
                    return attributes
                }
                steerButton.accessibilityHint = "Sends it now: after the running tools, or by stopping the answer"
                steerButton.accessibilityIdentifier = "queue.steer"
                steerButton.hugging(.horizontal)
                views.append(steerButton)
            }
            let font = UIFont.preferred(.footnote, weight: .semibold)
            let removeButton = UIButton.plain(symbol: "xmark", font: font, color: .secondaryLabel) { [weak self] in
                self?.remove()
            }
            removeButton.size(width: 28, height: 28)
            removeButton.accessibilityLabel = "Remove"
            removeButton.accessibilityIdentifier = "queue.remove"
            views.append(removeButton)
        }
        let row = UIStackView(.horizontal, spacing: 10, alignment: .center, views)
        addSubview(row, insets: .init(top: 8, leading: 12, bottom: 8, trailing: 8))
        body.isEnabled = !working
        addInteraction(UIContextMenuInteraction(delegate: self))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard !working else { return nil }
        let message = message
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            var actions: [UIMenuElement] = []
            if !message.steering {
                actions.append(UIAction(title: "Steer", image: UIImage(systemName: "arrow.turn.down.right")) { _ in self?.steer() })
            }
            actions.append(UIAction(title: "Edit", image: UIImage(systemName: "pencil")) { _ in self?.edit() })
            actions.append(UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { _ in UIPasteboard.general.string = message.text })
            actions.append(UIAction(title: "Remove", image: UIImage(systemName: "xmark"), attributes: .destructive) { _ in self?.remove() })
            return UIMenu(children: actions)
        })
    }
}
