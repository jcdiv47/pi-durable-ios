import PiRuntime
import UIKit

/// Settings is an index: a few groups of rows, each opening one focused page, the way iOS Settings reads.
/// Chat (how new conversations start, your instructions and skills, archived ones, backups, links), Connections (model providers, web search, MCP servers, SSH hosts),
/// Permissions (tool approvals), and Pi itself (scheduled tasks, widgets, alarms, usage, diagnostics).
final class SettingsViewController: FormViewController {
    let store: ChatStore
    let router: ChatRouter
    /// This month's cost so far, across conversations.
    private var monthCost: Double? { didSet { reload() } }

    init(store: ChatStore, router: ChatRouter) {
        self.store = store
        self.router = router
        super.init()
        title = "Settings"
        navigationItem.largeTitleDisplayMode = .always
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var savedProviders: Int { ChatStore.providers.filter { store.hasKey($0.id) }.count }
    private var askingTools: Int { store.tools.filter { $0.server == nil && $0.policy == "ask" }.count }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        Task {
            await store.refreshTools()
            await store.refreshModels()
            let month = Calendar.current.dateInterval(of: .month, for: .now)!
            monthCost = await store.spending(month)?.cost
        }
    }

    override func sections() -> [FormSection] {
        [
            FormSection(header: "Chat", rows: [
                .navigation("Default Model", value: store.model(store.defaultModel)?.name ?? store.defaultModel.key, icon: FormIcon("cpu.fill", .systemPurple)) {
                    [weak self] in
                    guard let self else { return }
                    show(ModelSettingsViewController(store: store), sender: self)
                }.identifier("settings.model"),
                .navigation("Instructions", value: store.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "None" : "\(store.instructions.count.formatted()) characters", icon: FormIcon("doc.text.fill", .systemIndigo)) { [weak self] in
                    guard let self else { return }
                    show(InstructionsViewController(store: store, router: router), sender: self)
                }.identifier("settings.instructions"),
                .navigation("Skills", value: store.skills.isEmpty ? "None" : "\(store.skills.count)", icon: FormIcon("book.closed.fill", .systemBrown)) { [weak self] in
                    guard let self else { return }
                    show(SkillsViewController(store: store, router: router), sender: self)
                }.identifier("settings.skills"),
                // A route: its rows push conversations onto the same stack.
                .navigation("Archived Conversations", value: "\(store.archivedConversations.count)", icon: FormIcon("archivebox.fill", .systemGray)) { [weak self] in
                    self?.router.push(.archived)
                },
                .navigation("Backup & Export", icon: FormIcon("externaldrive.fill", .systemBlue)) { [weak self] in
                    guard let self else { return }
                    show(BackupViewController(store: store), sender: self)
                }.identifier("settings.backup"),
            ]),
            FormSection(id: "links", footer: .plain(store.openLinksInApp
                    ? "Links open over the chat; swipe from the left edge to come back. Map links open in Maps."
                    : "Links open in your default browser. Map links open in Maps."), rows: [
                .picker("Open Links In", icon: FormIcon("safari.fill", .systemBlue), options: [
                    FormOption(id: "pi", title: "Pi"),
                    FormOption(id: "browser", title: "Default Browser"),
                ], selection: store.openLinksInApp ? "pi" : "browser") { [weak self] in self?.store.openLinksInApp = $0 == "pi" }
                    .identifier("settings.links"),
            ]),
            FormSection(header: "Connections", footer: "Keys and tokens stay in the Keychain on this iPhone and go only to their own servers.", rows: [
                .navigation("Model Providers", value: savedProviders == 0 ? "No keys" : "\(savedProviders) saved", icon: FormIcon("key.fill", .systemOrange)) {
                    [weak self] in
                    guard let self else { return }
                    show(ProvidersSettingsViewController(store: store), sender: self)
                }.identifier("settings.providers"),
                .navigation("Apple Intelligence", value: store.intelligenceStatus == .available ? "On device" : "Unavailable",
                            icon: FormIcon("apple.intelligence", .systemPink)) { [weak self] in
                    guard let self else { return }
                    show(IntelligenceSettingsViewController(store: store), sender: self)
                }.identifier("settings.intelligence"),
                .navigation("Web Search", value: searchProviderName, icon: FormIcon("magnifyingglass", .systemTeal)) { [weak self] in
                    guard let self else { return }
                    show(WebSearchSettingsViewController(store: store), sender: self)
                }.identifier("settings.search"),
                .navigation("MCP Servers", value: store.mcpServers.isEmpty ? "None" : "\(store.mcpServers.count)", icon: FormIcon("server.rack", .systemGray)) {
                    [weak self] in
                    guard let self else { return }
                    show(MCPServersSettingsViewController(store: store, router: router), sender: self)
                }.identifier("settings.mcp"),
                .navigation("SSH Hosts", value: store.sshHosts.isEmpty ? "None" : "\(store.sshHosts.count)", icon: FormIcon("terminal.fill", .systemMint)) {
                    [weak self] in
                    guard let self else { return }
                    show(SSHHostsSettingsViewController(store: store, router: router), sender: self)
                }.identifier("settings.ssh"),
            ]),
            FormSection(header: "Permissions", rows: [
                .navigation("Tool Approvals", value: askingTools > 0 ? "\(askingTools) ask first" : nil, icon: FormIcon("hand.raised.fill", .systemGreen)) {
                    [weak self] in
                    guard let self else { return }
                    show(ToolApprovalsViewController(store: store), sender: self)
                }.identifier("settings.approvals"),
            ]),
            FormSection(header: "Pi", rows: [
                .navigation("Scheduled Tasks", icon: FormIcon("clock.arrow.circlepath", .systemRed)) { [weak self] in self?.router.push(.schedules) },
                .navigation("Widgets", icon: FormIcon("square.grid.2x2.fill", .systemCyan)) { [weak self] in self?.router.push(.surfaces) },
                .navigation("Alarms & Timers", icon: FormIcon("alarm.fill", .systemOrange)) { [weak self] in self?.router.push(.alarms) }
                    .identifier("settings.alarms"),
                .navigation("Talk to Pi", icon: FormIcon("waveform", .systemBlue)) { [weak self] in self?.show(VoiceSettingsViewController(), sender: self) }
                    .identifier("settings.voice"),
                .navigation("Photo Search", icon: FormIcon("photo.on.rectangle.angled", .systemIndigo)) { [weak self] in
                    self?.show(PhotoSearchSettingsViewController(), sender: self)
                }.identifier("settings.photos"),
                .navigation("Usage", value: monthCost.map(UsageFormat.cost), icon: FormIcon("chart.bar.fill", .systemTeal)) { [weak self] in
                    guard let self else { return }
                    show(UsageSettingsViewController(store: store, router: router), sender: self)
                }.identifier("settings.usage"),
                .navigation("Diagnostics", icon: FormIcon("stethoscope", .systemGray)) { [weak self] in self?.router.push(.diagnostics) },
            ]),
        ]
    }

    private var searchProviderName: String {
        switch store.searchProvider {
        case "deepseek": "DeepSeek"
        case "brave": "Brave Search"
        case "scripted": "Offline"
        default: "Off"
        }
    }
}

extension UIViewController {
    /// Asks before a destructive action (SwiftUI's `confirmationDialog`): `button` runs `perform`, Cancel `cancelled`.
    func confirmDestructive(_ title: String?, message: String? = nil, button: String, cancelled: (@MainActor () -> Void)? = nil,
                            perform: @escaping @MainActor () -> Void) {
        let sheet = UIAlertController(title: title, message: message, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: button, style: .destructive) { _ in perform() })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in cancelled?() })
        sheet.popoverPresentationController?.sourceView = view
        topPresented.present(sheet, animated: true)
    }
}

/// Settings › Default Model: the model and effort new conversations start with.
final class ModelSettingsViewController: FormViewController {
    let store: ChatStore
    /// Checking pi.dev for newer model lists, then what came of it.
    private var checking = false { didSet { reload() } }
    private var checkResult: String? { didSet { reload() } }

    init(store: ChatStore) {
        self.store = store
        super.init()
        title = "Default Model"
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The efforts the default model supports; just `off` for one without reasoning, which gets no effort picker.
    private var defaultLevels: [String] { store.model(store.defaultModel)?.thinkingLevels ?? [] }

    /// The model picker's choices: every model, and the default when it's no longer listed.
    private var modelOptions: [FormOption] {
        var options = store.models.map { FormOption(id: $0.ref.key, title: "\($0.name) · \($0.providerName)") }
        if !store.models.contains(where: { $0.ref == store.defaultModel }) {
            options.append(FormOption(id: store.defaultModel.key, title: store.defaultModel.key))
        }
        return options
    }

    override func sections() -> [FormSection] {
        var sections: [FormSection] = []
        var rows: [FormRow] = [
            .navigation("Model", value: modelOptions.first { $0.id == store.defaultModel.key }?.title) { [weak self] in
                guard let self else { return }
                let choice = FormChoiceViewController(title: "Model", options: { [weak self] in self?.modelOptions ?? [] },
                                                      selection: { [weak self] in self?.store.defaultModel.key ?? "" }) { [weak self] key in
                    guard let self, let model = store.models.first(where: { $0.ref.key == key }) else { return }
                    store.defaultModel = model.ref
                }
                show(choice, sender: self)
            },
        ]
        let levels = defaultLevels
        if levels.count > 1 {
            rows.append(.picker("Effort", options: levels.map { FormOption(id: $0, title: ThinkingLevel.name($0), symbol: ThinkingLevel.symbol($0)) },
                                selection: ThinkingLevel.clamp(store.defaultThinking, to: levels)) { [weak self] in self?.store.defaultThinking = $0 }
                .identifier("settings.effort"))
        }
        sections.append(FormSection(id: "model", footer: "New conversations start with this model and effort, and keep them. Conversations already started don't change.",
                                    rows: rows))
        if store.models.contains(where: { !["scripted", "apple", "custom"].contains($0.provider) }) {
            let check = FormRow(id: "check", kind: .content(.init(title: "Check for New Models", titleColor: .tintColor, accessory: checking ? .spinner : .none)),
                                action: { [weak self] in Task { await self?.checkForModels() } })
            sections.append(FormSection(id: "check", footer: .plain(checkResult ?? "Pi asks pi.dev for newer model lists every few hours, as the pi command line does."),
                                        rows: [check.enabled(!checking).identifier("settings.checkModels")]))
        }
        if store.models.count <= 1 {
            sections.append(FormSection(id: "add", footer: "Only the offline demo model is available until a provider has a key.", rows: [
                .navigation("Add a Provider Key") { [weak self] in
                    guard let self else { return }
                    show(ProvidersSettingsViewController(store: store), sender: self)
                },
            ]))
        }
        return sections
    }

    private func checkForModels() async {
        guard !checking else { return }
        checking = true
        let before = store.models.count
        let failed = await store.refreshModelCatalogs()
        checking = false
        let added = store.models.count - before
        if !failed.isEmpty {
            checkResult = "Couldn't check \(failed.keys.sorted().joined(separator: ", ")). Try again later."
        } else if added > 0 {
            checkResult = added == 1 ? "1 new model." : "\(added) new models."
        } else {
            checkResult = "No new models."
        }
    }
}

/// A choice on a page of its own, checked, that goes back once made (a `Picker` with `.pickerStyle(.navigationLink)`).
/// `options` and `selection` are read on every rebuild, so an observable source keeps the page current.
final class FormChoiceViewController: FormViewController {
    private let options: @MainActor () -> [FormOption]
    private let selection: @MainActor () -> String
    private let choose: @MainActor (String) -> Void

    init(title: String, options: @escaping @MainActor () -> [FormOption], selection: @escaping @MainActor () -> String,
         choose: @escaping @MainActor (String) -> Void) {
        self.options = options
        self.selection = selection
        self.choose = choose
        super.init()
        self.title = title
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func sections() -> [FormSection] {
        let selected = selection()
        return [FormSection(id: "options", rows: options().map { option in
            .check(option.title, subtitle: option.subtitle, checked: option.id == selected, id: option.id) { [weak self] in
                self?.choose(option.id)
                self?.navigationController?.popViewController(animated: true)
            }
        })]
    }
}

/// Settings › Model Providers: one row per provider, each opening its key page.
final class ProvidersSettingsViewController: FormViewController {
    let store: ChatStore

    init(store: ChatStore) {
        self.store = store
        super.init()
        title = "Model Providers"
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func sections() -> [FormSection] {
        [FormSection(id: "providers", footer: "Keys stay in the Keychain on this iPhone. Pi's JavaScript never sees them: the app adds a key only to requests going to that provider's own servers.",
                     rows: ChatStore.providers.map { provider in
            .keyStatus(provider.name, saved: store.hasKey(provider.id), id: provider.id) { [weak self] in
                guard let self else { return }
                show(ProviderKeyViewController(store: store, provider: provider.id, name: provider.name), sender: self)
            }
        })]
    }
}

/// Settings › Web Search: the search provider, the keyed services and their monthly usage.
final class WebSearchSettingsViewController: FormViewController {
    let store: ChatStore

    init(store: ChatStore) {
        self.store = store
        super.init()
        title = "Web Search"
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var capped: [(id: String, name: String)] {
        ChatStore.services.filter { store.hasKey($0.id) && ServiceUsage.shared.cap(for: $0.id) != nil }.map { ($0.id, $0.name) }
    }

    override func sections() -> [FormSection] {
        var options = [FormOption(id: "off", title: "Off"), FormOption(id: "deepseek", title: "DeepSeek"), FormOption(id: "brave", title: "Brave Search")]
        #if DEBUG
        options.append(FormOption(id: "scripted", title: "Offline (scripted)"))
        #endif
        var sections = [
            FormSection(id: "provider", footer: "DeepSeek search uses the DeepSeek provider key, and reading pages always goes through DeepSeek. Pi asks before reading a page whose link didn't come from you or a search.", rows: [
                .picker("Search With", options: options, selection: store.searchProvider) { [weak self] in self?.store.searchProvider = $0 },
            ]),
            FormSection(header: "Service Keys", rows: ChatStore.services.map { service in
                .keyStatus(service.name, saved: store.hasKey(service.id), id: service.id) { [weak self] in
                    guard let self else { return }
                    show(ProviderKeyViewController(store: store, provider: service.id, name: service.name), sender: self)
                }
            }),
        ]
        if !capped.isEmpty {
            sections.append(FormSection(header: "This Month", rows: capped.map { service in
                .value(service.name, "\(ServiceUsage.shared.count(for: service.id)) of \(ServiceUsage.shared.cap(for: service.id)!) requests", id: service.id)
            }))
        }
        return sections
    }
}

/// Settings › Tool Approvals: Pi's own tools (MCP servers' tools are under their server).
final class ToolApprovalsViewController: FormViewController {
    let store: ChatStore

    init(store: ChatStore) {
        self.store = store
        super.init()
        title = "Tool Approvals"
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        Task { await store.refreshTools() }
    }

    override func sections() -> [FormSection] {
        [FormSection(id: "tools", footer: "“Ask” pauses the conversation until you allow or deny the call.",
                     rows: store.tools.filter { $0.server == nil }.map { .toolPolicy($0, store: store, from: self) })]
    }
}

extension FormRow {
    /// A provider or service row: its name and whether its key is saved; it opens the key's page.
    static func keyStatus(_ name: String, saved: Bool, id: String, action: @escaping @MainActor () -> Void) -> FormRow {
        .settingsLines(id: id, [SettingsLine(name)],
                       value: SettingsLine(saved ? "Key saved" : "No key", color: saved ? .systemGreen : .secondaryLabel), action: action)
    }

    /// A tool's approval policy: Allow, Ask or Never. A row with the description's first line and the policy; it opens
    /// the tool's page (`ToolPolicyViewController`), which has the whole description (written for the model, so often
    /// long) and the choice. `title` is shown instead of the name, such as an MCP tool's own name without its server prefix.
    static func toolPolicy(_ tool: ToolInfo, title: String? = nil, store: ChatStore, from controller: UIViewController) -> FormRow {
        .settingsLines(id: "tool.\(tool.name)", [
            SettingsLine(title ?? tool.name, font: .monospaced(.body)),
            SettingsLine(tool.description, font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel),
        ], value: SettingsLine(ToolPolicy.name(tool.policy), color: tool.policy == "ask" ? .systemOrange : .secondaryLabel)) { [weak controller] in
            controller?.show(ToolPolicyViewController(store: store, name: tool.name, title: title ?? tool.name), sender: controller)
        }
        .identifier("tool.\(tool.name)")
    }
}

/// One tool: its policy, then its whole description.
final class ToolPolicyViewController: FormViewController {
    let store: ChatStore
    let name: String

    init(store: ChatStore, name: String, title: String) {
        self.store = store
        self.name = name
        super.init()
        self.title = title
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Read from the store, so the choice shows once `setPolicy` has refreshed the tools.
    private var tool: ToolInfo? { store.tools.first { $0.name == name } }

    override func sections() -> [FormSection] {
        guard let tool else { return [] }
        let (store, name) = (store, name)
        return [
            FormSection(id: "policy", footer: .plain(ToolPolicy.explanation(tool.policy)), rows: [
                .custom(id: "policy", make: {
                    let control = UISegmentedControl(items: ToolPolicy.all.map(ToolPolicy.name))
                    control.accessibilityLabel = "Approval"
                    control.on(.valueChanged) { [weak control] in
                        guard let index = control?.selectedSegmentIndex, ToolPolicy.all.indices.contains(index) else { return }
                        Task { await store.setPolicy(ToolPolicy.all[index], for: name) }
                    }
                    return BareRowView(control)
                }, update: { (row: BareRowView) in
                    (row.content as? UISegmentedControl)?.selectedSegmentIndex = ToolPolicy.all.firstIndex(of: tool.policy) ?? UISegmentedControl.noSegment
                }),
            ]),
            FormSection(header: "What Pi Is Told", rows: [
                .custom(id: "description", make: { SelectableLabel(font: .preferredFont(forTextStyle: .callout)) }, update: { $0.text = tool.description }),
            ]),
        ]
    }
}

enum ToolPolicy {
    static let all = ["auto", "ask", "deny"]

    static func name(_ policy: String) -> String {
        switch policy {
        case "auto": "Allow"
        case "ask": "Ask"
        case "deny": "Never"
        default: policy
        }
    }

    static func explanation(_ policy: String) -> String {
        switch policy {
        case "auto": "Pi runs this tool without asking."
        case "ask": "Pi pauses the conversation until you allow or deny each call."
        case "deny": "Pi can’t use this tool: a call is refused, and Pi is told you turned it off."
        default: ""
        }
    }
}

/// Settings › Archived Conversations: each opens like any conversation; swipe or touch and hold one to unarchive,
/// export or delete it.
final class ArchivedConversationsViewController: FormViewController {
    let store: ChatStore
    let router: ChatRouter

    init(store: ChatStore, router: ChatRouter) {
        self.store = store
        self.router = router
        super.init()
        title = "Archived"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func sections() -> [FormSection] {
        [FormSection(id: "archived", rows: store.archivedConversations.map(row))]
    }

    override func emptyState() -> UIContentUnavailableConfiguration? {
        guard store.archivedConversations.isEmpty else { return nil }
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "archivebox")
        config.text = "No Archived Conversations"
        config.secondaryText = "Swipe left on a conversation to archive it."
        return config
    }

    private func row(_ meta: ConversationMeta) -> FormRow {
        var lines = [SettingsLine(meta.title)]
        if let archived = meta.archived {
            lines.append(SettingsLine("Archived \(archived.formatted(date: .abbreviated, time: .shortened))",
                                      font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel))
        }
        let unarchive = UIContextualAction(style: .normal, title: nil) { [weak self] _, _, done in
            guard let self else { return done(false) }
            Task { await self.store.unarchive(meta.id) }
            done(true)
        }
        unarchive.image = UIImage(systemName: "tray.and.arrow.up")
        unarchive.backgroundColor = .systemIndigo
        unarchive.accessibilityLabel = "Unarchive"
        let delete = UIContextualAction(style: .normal, title: nil) { [weak self] _, _, done in
            guard let self else { return done(false) }
            ConversationDialogs.confirmDelete(meta, store: store, from: self)
            done(true)
        }
        delete.image = UIImage(systemName: "trash")
        delete.backgroundColor = .systemRed
        delete.accessibilityLabel = "Delete"
        return FormRow.settingsLines(id: "\(meta.id)", lines) { [weak self] in self?.router.push(.conversation(meta.id)) }
            .swipe([unarchive, delete])
            .menu { [weak self] in
                guard let self else { return nil }
                return UIMenu(children: [
                    UIAction(title: "Unarchive", image: UIImage(systemName: "tray.and.arrow.up")) { [weak self] _ in
                        guard let self else { return }
                        Task { await self.store.unarchive(meta.id) }
                    },
                    ShareSheet.exportAction(id: meta.id, title: meta.title, from: self),
                    UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                        guard let self else { return }
                        ConversationDialogs.confirmDelete(meta, store: store, from: self)
                    },
                ])
            }
    }
}

/// A provider's or service's key page; the custom provider's also has its endpoint.
final class ProviderKeyViewController: FormViewController {
    let store: ChatStore
    let provider: String
    let name: String
    private var key = "" { didSet { reload() } }
    private var customName = "" { didSet { reload() } }
    private var baseUrl = "" { didSet { reload() } }
    private var modelIds = "" { didSet { reload() } }

    init(store: ChatStore, provider: String, name: String) {
        self.store = store
        self.provider = provider
        self.name = name
        super.init()
        title = name
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        customName = store.custom?.name ?? ""
        baseUrl = store.custom?.baseUrl ?? ""
        modelIds = store.custom?.modelIds.joined(separator: ", ") ?? ""
    }

    override func sections() -> [FormSection] {
        var sections: [FormSection] = []
        let provider = provider
        if provider == "custom" {
            sections.append(FormSection(header: "OpenAI-compatible endpoint",
                                        footer: "Any server that speaks the OpenAI chat completions API. Its key is sent only to this URL's host.", rows: [
                .textField(id: "name", placeholder: "Name", text: customName) { [weak self] in self?.customName = $0 },
                .textField(id: "baseUrl", placeholder: "https://example.com/v1", text: baseUrl, keyboard: .URL, autocapitalization: .none,
                           autocorrection: false) { [weak self] in self?.baseUrl = $0 },
                .textView(id: "modelIds", text: modelIds, placeholder: "Model IDs, comma separated", minHeight: 22, autocapitalization: .none,
                          autocorrection: false) { [weak self] in self?.modelIds = $0 },
                FormRow.button("Save endpoint") { [weak self] in
                    guard let self else { return }
                    let ids = modelIds.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    store.custom = baseUrl.isEmpty ? nil : .init(name: customName, baseUrl: baseUrl, modelIds: ids)
                    Task { await self.store.applyProviders() }
                }.enabled(!(URL(string: baseUrl)?.host() == nil && !baseUrl.isEmpty)),
            ]))
        }
        if store.hasKey(provider) {
            sections.append(FormSection(header: "\(name) API key", rows: [
                .text("Stored in the Keychain", symbol: "key.fill", tint: .tintColor),
                .button("Remove key", role: .destructive) { [weak self] in
                    guard let self else { return }
                    Task { await self.store.removeKey(for: provider) }
                },
            ]))
        } else {
            sections.append(FormSection(header: "\(name) API key", rows: [
                // Its own field, so the identifier is the field's.
                .custom(id: "key", make: { FormTextFieldView() }, update: { [weak self] (view: FormTextFieldView) in
                    view.configure(.init(placeholder: "API key", text: self?.key ?? "", secure: true, autocapitalization: .none, autocorrection: false,
                                         changed: { [weak self] in self?.key = $0 }), enabled: true)
                    view.field.accessibilityIdentifier = "key.field"
                }),
                FormRow.button("Save to Keychain") { [weak self] in
                    guard let self else { return }
                    let value = key
                    key = ""
                    Task { await self.store.setKey(value, for: provider) }
                }.enabled(!key.isEmpty),
            ]))
        }
        if store.hasKey(provider), ChatStore.providers.contains(where: { $0.id == provider }) {
            sections.append(FormSection(header: "Models", rows: store.models.filter { $0.provider == provider }.prefix(200).map { model in
                .settingsLines(id: model.id, [SettingsLine(model.name)],
                               value: SettingsLine(model.id, font: .monospaced(.caption1), color: .secondaryLabel))
            }))
        }
        return sections
    }
}

// MARK: - Rows

/// A line of text in a `SettingsLinesView`.
struct SettingsLine {
    var text: String
    var font: UIFont
    var color: UIColor
    var lines: Int

    init(_ text: String, font: UIFont = .preferredFont(forTextStyle: .body), color: UIColor = .label, lines: Int = 1) {
        self.text = text
        self.font = font
        self.color = color
        self.lines = lines
    }
}

/// Lines of text stacked in a row, each in its own font and color, and an optional value on the trailing side, centred:
/// a row's `VStack` of `Text`s, or `LabeledContent` with a colored value. VoiceOver reads it as one element.
final class SettingsLinesView: UIView {
    private let stack = UIStackView(.vertical, spacing: 2, alignment: .leading)
    private let value = UILabel()
    private var labels: [UILabel] = []

    init() {
        super.init(frame: .zero)
        value.adjustsFontForContentSizeCategory = true
        value.textAlignment = .right
        value.setContentHuggingPriority(.required, for: .horizontal)
        value.setContentCompressionResistancePriority(.defaultHigh + 1, for: .horizontal)
        let row = UIStackView(.horizontal, spacing: 12, alignment: .center, [stack, SpacerView(), value])
        addFilling(row)
        isAccessibilityElement = true
        heightAnchor.constraint(greaterThanOrEqualToConstant: 22).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ lines: [SettingsLine], spacing: CGFloat = 2, value line: SettingsLine? = nil) {
        while labels.count < lines.count { labels.append(UILabel()) }
        for (label, line) in zip(labels, lines) {
            label.text = line.text
            label.font = line.font
            label.textColor = line.color
            label.numberOfLines = line.lines
            label.adjustsFontForContentSizeCategory = true
        }
        stack.spacing = spacing
        stack.setArranged(Array(labels.prefix(lines.count)))
        value.isHidden = line == nil
        value.text = line?.text
        if let line {
            value.font = line.font
            value.textColor = line.color
        }
        accessibilityLabel = lines.map(\.text).joined(separator: ", ")
        accessibilityValue = line?.text
    }
}

extension FormRow {
    /// Lines of text, and an optional trailing value (`SettingsLinesView`); with an action, it opens something.
    static func settingsLines(id: String, _ lines: [SettingsLine], spacing: CGFloat = 2, value: SettingsLine? = nil,
                              action: (@MainActor () -> Void)? = nil) -> FormRow {
        .custom(id: id, action: action, make: { SettingsLinesView() }, update: { $0.set(lines, spacing: spacing, value: value) })
    }

    /// A progress bar filled to `fraction`, or a spinner when there is none (`ProgressView` in a `Form`).
    static func settingsProgress(id: String, fraction: Double?) -> FormRow {
        .custom(id: id, make: { SettingsProgressView() }, update: { $0.set(fraction) })
    }
}

/// A bar, or a centred spinner when the amount isn't known.
final class SettingsProgressView: UIView {
    private let bar = UIProgressView(progressViewStyle: .default)
    private let spinner = UIActivityIndicatorView(style: .medium)

    init() {
        super.init(frame: .zero)
        bar.translatesAutoresizingMaskIntoConstraints = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)
        addSubview(spinner)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor),
            bar.centerYAnchor.constraint(equalTo: centerYAnchor),
            spinner.centerXAnchor.constraint(equalTo: centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 22),
            heightAnchor.constraint(greaterThanOrEqualTo: spinner.heightAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ fraction: Double?) {
        bar.isHidden = fraction == nil
        spinner.isHidden = fraction != nil
        if let fraction {
            bar.progress = Float(fraction)
            spinner.stopAnimating()
        } else {
            spinner.startAnimating()
        }
    }
}

/// A row's content without the row's background or side margins (`.listRowBackground(Color.clear)` and
/// `.listRowInsets(EdgeInsets())`), such as a segmented control as wide as the section. Gives the cell back as it was.
final class BareRowView: UIView {
    let content: UIView
    private weak var cell: UICollectionViewListCell?
    private var savedBackground: UIBackgroundConfiguration?
    private var leading: NSLayoutConstraint!
    private var trailing: NSLayoutConstraint!

    init(_ content: UIView) {
        self.content = content
        super.init(frame: .zero)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        leading = content.leadingAnchor.constraint(equalTo: leadingAnchor)
        trailing = trailingAnchor.constraint(equalTo: content.trailingAnchor)
        NSLayoutConstraint.activate([leading, trailing, content.topAnchor.constraint(equalTo: topAnchor), bottomAnchor.constraint(equalTo: content.bottomAnchor)])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, cell == nil else { return }
        var view = superview
        while let current = view, !(current is UICollectionViewListCell) { view = current.superview }
        guard let cell = view as? UICollectionViewListCell else { return }
        self.cell = cell
        savedBackground = cell.backgroundConfiguration
        cell.backgroundConfiguration = .clear()
        setNeedsLayout()
    }

    override func willMove(toSuperview newSuperview: UIView?) {
        super.willMove(toSuperview: newSuperview)
        guard newSuperview == nil, let cell else { return }
        cell.backgroundConfiguration = savedBackground
        self.cell = nil
    }

    /// Reaches past the cell's margins to its edges.
    override func layoutSubviews() {
        if let margins = cell?.contentView.directionalLayoutMargins, leading.constant != -margins.leading || trailing.constant != -margins.trailing {
            leading.constant = -margins.leading
            trailing.constant = -margins.trailing
        }
        super.layoutSubviews()
    }
}
