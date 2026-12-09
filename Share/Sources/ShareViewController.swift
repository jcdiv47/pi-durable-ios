import Observation
import UIKit
import UniformTypeIdentifiers

/// The share sheet's "Pi": takes what another app shares (screenshots, photos, selected text, links, files), lets the
/// user add a prompt and pick a conversation, and leaves it in the App Group inbox for PiApp, which it then opens.
/// Like the widget, it never loads JS or opens Pi storage.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let model = ShareModel(
            items: items,
            finish: { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) },
            cancel: { [weak self] in self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled)) },
            open: { [weak self] url in await self?.openApp(url) ?? false }
        )
        let navigation = UINavigationController(rootViewController: ShareFormController(model: model))
        addChild(navigation)
        navigation.view.frame = view.bounds
        navigation.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(navigation.view)
        navigation.didMove(toParent: self)
    }

    /// Extensions cannot call `UIApplication.shared.open`; the application object is still on the responder chain,
    /// and its `openURL:options:completionHandler:` opens Pi. False when iOS refuses.
    private func openApp(_ url: URL) async -> Bool {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                let selector = NSSelectorFromString("openURL:options:completionHandler:")
                guard application.responds(to: selector) else { return false }
                typealias Open = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, (@convention(block) (Bool) -> Void)?) -> Void
                let open = unsafeBitCast(application.method(for: selector), to: Open.self)
                return await withCheckedContinuation { continuation in
                    open(application, selector, url as NSURL, NSDictionary()) { continuation.resume(returning: $0) }
                }
            }
            responder = current.next
        }
        return false
    }
}

@MainActor
@Observable
final class ShareModel {
    enum Phase: Equatable {
        case loading
        case ready
        case empty
        /// Saved, but Pi did not open: it sends the item the next time it is opened.
        case saved
    }

    private(set) var phase = Phase.loading
    var attachments: [Attachment] = []
    var text = ""
    /// nil: a new conversation.
    var conversationId: Int?
    let recent = Array(RecentConversation.read().prefix(8))
    private let id = UUID().uuidString
    private let finish: () -> Void
    private let cancelRequest: () -> Void
    private let open: (URL) async -> Bool

    init(items: [NSExtensionItem], finish: @escaping () -> Void, cancel: @escaping () -> Void, open: @escaping (URL) async -> Bool) {
        self.finish = finish
        cancelRequest = cancel
        self.open = open
        // Item providers are not Sendable; only the loading task touches them from here on.
        nonisolated(unsafe) let providers = items.flatMap { $0.attachments ?? [] }
        // Safari puts the page title in the item's text; some apps put selected text there with no provider.
        let title = items.lazy.compactMap { $0.attributedTitle?.string ?? $0.attributedContentText?.string }.first
        let content = items.lazy.compactMap { $0.attributedContentText?.string }.first
        Task {
            attachments = await Attachments.load(providers, title: title)
            if attachments.isEmpty, let text = content, !text.isEmpty {
                attachments = [Attachment(content: .text(text))]
            }
            phase = attachments.isEmpty ? .empty : .ready
        }
    }

    func remove(_ attachment: Attachment) {
        attachments.removeAll { $0.id == attachment.id }
        if attachments.isEmpty { phase = .empty }
    }

    var canSend: Bool { phase == .ready && (!attachments.isEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }

    /// `draft`: open in Pi's composer instead of sending.
    func send(draft: Bool) async {
        let input = SharedInput(id: id, text: text.trimmingCharacters(in: .whitespacesAndNewlines), attachments: attachments, conversationId: conversationId, draft: draft)
        do { try ShareInbox.write(input) } catch { return }
        if await open(URL(string: "pidurable://share/\(id)")!) {
            finish()
        } else {
            phase = .saved
            try? await Task.sleep(for: .seconds(1.5))
            finish()
        }
    }

    func cancel() { cancelRequest() }
}

/// The share sheet's form: what was shared, a prompt, the conversation it goes to, and Open in Pi to Edit. Its cells are
/// made once and kept, so the prompt keeps the keyboard while the rest changes.
final class ShareFormController: UITableViewController, UITextViewDelegate {
    let model: ShareModel
    private let sharedCell = UITableViewCell()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let emptyLabel = UILabel()
    /// The shared items; set when they change, so its chips keep their removal action.
    private var strip: AttachmentStripView?
    private var stripRemoves = false
    private let promptCell = UITableViewCell()
    private let prompt = UITextView()
    private let placeholder = UILabel()
    private var promptHeight: NSLayoutConstraint!
    private let pickerCell = UITableViewCell()
    private let pickerButton = UIButton(configuration: .plain())
    private let openCell = UITableViewCell()
    private var shownSaved = false
    private lazy var sendItem: UIBarButtonItem = {
        let item = UIBarButtonItem(title: "Send", image: UIImage(systemName: "arrow.up"), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            Task { await self.model.send(draft: false) }
        })
        item.style = .prominent
        item.accessibilityIdentifier = "share.send"
        return item
    }()

    init(model: ShareModel) {
        self.model = model
        super.init(style: .insetGrouped)
        title = "Pi"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Cancel", primaryAction: UIAction { [weak self] _ in self?.model.cancel() })
        navigationItem.rightBarButtonItem = sendItem
        tableView.keyboardDismissMode = .interactive
        tableView.allowsSelection = true
        setUpShared()
        setUpPrompt()
        setUpPicker()
        var open = UIListContentConfiguration.cell()
        open.text = "Open in Pi to Edit"
        open.image = UIImage(systemName: "square.and.pencil")
        open.textProperties.color = .tintColor
        openCell.contentConfiguration = open
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        prompt.becomeFirstResponder()
    }

    private func setUpShared() {
        sharedCell.selectionStyle = .none
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.font = .preferredFont(forTextStyle: .body)
        emptyLabel.adjustsFontForContentSizeCategory = true
        emptyLabel.numberOfLines = 0
        spinner.startAnimating()
        for view in [spinner, emptyLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            sharedCell.contentView.addSubview(view)
        }
        let margins = sharedCell.contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: sharedCell.contentView.centerXAnchor),
            spinner.topAnchor.constraint(equalTo: margins.topAnchor),
            spinner.bottomAnchor.constraint(lessThanOrEqualTo: margins.bottomAnchor),
            emptyLabel.topAnchor.constraint(equalTo: margins.topAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            emptyLabel.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            emptyLabel.bottomAnchor.constraint(lessThanOrEqualTo: margins.bottomAnchor),
        ])
    }

    private func setUpPrompt() {
        promptCell.selectionStyle = .none
        let font = UIFont.preferredFont(forTextStyle: .body)
        prompt.font = font
        prompt.adjustsFontForContentSizeCategory = true
        prompt.backgroundColor = .clear
        prompt.textContainerInset = .zero
        prompt.textContainer.lineFragmentPadding = 0
        prompt.isScrollEnabled = false
        prompt.delegate = self
        prompt.accessibilityLabel = "Ask about this (optional)"
        prompt.accessibilityIdentifier = "share.prompt"
        placeholder.text = "Ask about this (optional)"
        placeholder.font = font
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.textColor = .placeholderText
        placeholder.isAccessibilityElement = false
        for view in [prompt, placeholder] {
            view.translatesAutoresizingMaskIntoConstraints = false
            promptCell.contentView.addSubview(view)
        }
        let margins = promptCell.contentView.layoutMarginsGuide
        promptHeight = prompt.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            prompt.topAnchor.constraint(equalTo: margins.topAnchor),
            prompt.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            prompt.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            prompt.bottomAnchor.constraint(equalTo: margins.bottomAnchor),
            promptHeight,
            placeholder.topAnchor.constraint(equalTo: prompt.topAnchor),
            placeholder.leadingAnchor.constraint(equalTo: prompt.leadingAnchor),
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: prompt.trailingAnchor),
        ])
        sizePrompt()
    }

    /// Two to six lines, then it scrolls (`lineLimit(2...6)`).
    private func sizePrompt() {
        let line = prompt.font?.lineHeight ?? 20
        let width = max(prompt.bounds.width, 100)
        let fitting = prompt.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let height = min(max(fitting, line * 2), line * 6).rounded(.up)
        prompt.isScrollEnabled = fitting > line * 6
        if promptHeight.constant != height {
            promptHeight.constant = height
            if view.window != nil { tableView.performBatchUpdates(nil) }
        }
    }

    private func setUpPicker() {
        pickerCell.selectionStyle = .none
        var label = UIListContentConfiguration.cell()
        label.text = "Conversation"
        pickerCell.contentConfiguration = label
        pickerButton.configuration?.indicator = .popup
        pickerButton.configuration?.contentInsets = .zero
        pickerButton.configuration?.baseForegroundColor = .secondaryLabel
        pickerButton.configuration?.titleLineBreakMode = .byTruncatingTail
        pickerButton.showsMenuAsPrimaryAction = true
        pickerButton.accessibilityLabel = "Conversation"
        pickerButton.translatesAutoresizingMaskIntoConstraints = false
        pickerButton.widthAnchor.constraint(lessThanOrEqualToConstant: 220).isActive = true
        pickerCell.accessoryView = nil
        pickerCell.contentView.addSubview(pickerButton)
        NSLayoutConstraint.activate([
            pickerButton.trailingAnchor.constraint(equalTo: pickerCell.contentView.layoutMarginsGuide.trailingAnchor),
            pickerButton.centerYAnchor.constraint(equalTo: pickerCell.contentView.centerYAnchor),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        sizePrompt()
    }

    override func updateProperties() {
        super.updateProperties()
        let phase = model.phase
        sendItem.isEnabled = model.canSend
        openCell.isUserInteractionEnabled = phase == .ready
        if var open = openCell.contentConfiguration as? UIListContentConfiguration {
            open.textProperties.color = phase == .ready ? .tintColor : .tertiaryLabel
            open.imageProperties.tintColor = phase == .ready ? .tintColor : .tertiaryLabel
            openCell.contentConfiguration = open
        }
        showShared(phase, attachments: model.attachments)
        showPicker(model.conversationId)
        let saved = phase == .saved
        if saved != shownSaved {
            shownSaved = saved
            tableView.reloadSections([2], with: .automatic)
        }
    }

    private func showShared(_ phase: ShareModel.Phase, attachments: [Attachment]) {
        spinner.isHidden = phase != .loading
        emptyLabel.isHidden = phase != .empty
        // Hidden views still take part in the layout: an empty label takes no height.
        emptyLabel.text = phase == .empty ? "Nothing here Pi can read. It takes images, text, links, PDFs and text files." : nil
        let showsStrip = phase == .ready || phase == .saved
        // The last one stays: a share without anything is just Cancel.
        let removes = attachments.count > 1
        if showsStrip, strip == nil || removes != stripRemoves {
            strip?.removeFromSuperview()
            let strip = AttachmentStripView(remove: removes ? { [weak self] in self?.model.remove($0) } : nil)
            strip.translatesAutoresizingMaskIntoConstraints = false
            sharedCell.contentView.addSubview(strip)
            NSLayoutConstraint.activate([
                strip.topAnchor.constraint(equalTo: sharedCell.contentView.topAnchor, constant: 10),
                strip.leadingAnchor.constraint(equalTo: sharedCell.contentView.leadingAnchor, constant: 12),
                sharedCell.contentView.trailingAnchor.constraint(equalTo: strip.trailingAnchor, constant: 12),
                sharedCell.contentView.bottomAnchor.constraint(equalTo: strip.bottomAnchor, constant: 10),
                strip.heightAnchor.constraint(equalToConstant: 64),
            ])
            self.strip = strip
            stripRemoves = removes
            if view.window != nil { tableView.performBatchUpdates(nil) }
        } else if !showsStrip, let strip {
            strip.removeFromSuperview()
            self.strip = nil
            if view.window != nil { tableView.performBatchUpdates(nil) }
        }
        strip?.set(attachments)
    }

    private func showPicker(_ selection: Int?) {
        let recent = model.recent
        pickerButton.configuration?.title = recent.first { $0.id == selection }?.title ?? "New conversation"
        pickerButton.accessibilityValue = pickerButton.configuration?.title
        let choose = { [weak self] (id: Int?) in self?.model.conversationId = id }
        pickerButton.menu = UIMenu(options: .singleSelection, children: [
            UIAction(title: "New conversation", state: selection == nil ? .on : .off) { _ in choose(nil) },
        ] + recent.map { conversation in
            UIAction(title: conversation.title, state: selection == conversation.id ? .on : .off) { _ in choose(conversation.id) }
        })
    }

    func textViewDidChange(_ textView: UITextView) {
        placeholder.isHidden = !textView.text.isEmpty
        model.text = textView.text
        sizePrompt()
    }

    // MARK: Table

    override func numberOfSections(in tableView: UITableView) -> Int { 3 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { section == 1 ? 2 : 1 }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch (indexPath.section, indexPath.row) {
        case (0, _): sharedCell
        case (1, 0): promptCell
        case (1, _): pickerCell
        default: openCell
        }
    }

    override func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        indexPath.section == 2 && model.phase == .ready
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard indexPath.section == 2, model.phase == .ready else { return }
        Task { await model.send(draft: true) }
    }

    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        guard section == 2, model.phase == .saved else { return nil }
        let footer = UITableViewHeaderFooterView()
        var content = UIListContentConfiguration.footer()
        content.text = "Saved. Pi sends it the next time you open it."
        content.image = UIImage(systemName: "tray.and.arrow.down")
        content.imageProperties.tintColor = .secondaryLabel
        footer.contentConfiguration = content
        return footer
    }
}
