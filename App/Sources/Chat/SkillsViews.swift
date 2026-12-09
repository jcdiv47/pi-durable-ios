import PiRuntime
import UIKit
import UniformTypeIdentifiers

/// Settings › Instructions: the user's AGENTS.md. Saved as it is typed (after a pause) and when the screen closes;
/// each conversation's next request has it.
final class InstructionsViewController: FormViewController {
    let store: ChatStore
    let router: ChatRouter
    private var text = "" { didSet { reload() } }
    private var loaded = false
    private var pendingSave: Task<Void, Never>?

    init(store: ChatStore, router: ChatRouter) {
        self.store = store
        self.router = router
        super.init()
        title = "Instructions"
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        text = store.instructions
        loaded = true
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        pendingSave?.cancel()
        let text = text
        Task { await store.setInstructions(text) }
    }

    override func sections() -> [FormSection] {
        let limit = InstructionsFile.promptLimit
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.preferredFont(forTextStyle: .footnote), .foregroundColor: UIColor.secondaryLabel]
        let footer = NSMutableAttributedString(string: """
            Markdown, as in an AGENTS.md. Pi reads it at the start of every conversation and follows it; what you ask in a conversation comes \
            first. Only you can change it.
            """, attributes: attributes)
        footer.append(NSAttributedString(string: "\n"))
        if text.count > limit {
            footer.append(NSAttributedString(string: "Pi gets the first \(limit.formatted()) characters of \(text.count.formatted()).",
                                             attributes: attributes.merging([.foregroundColor: UIColor.systemOrange]) { $1 }))
        } else {
            footer.append(NSAttributedString(string: "\(text.count.formatted()) of \(limit.formatted()) characters",
                                             attributes: attributes.merging([.font: UIFont.preferredFont(forTextStyle: .footnote).monospacedDigits()]) { $1 }))
        }
        let spacing = NSMutableParagraphStyle()
        spacing.paragraphSpacing = 4
        footer.addAttribute(.paragraphStyle, value: spacing, range: NSRange(location: 0, length: footer.length))
        return [FormSection(id: "instructions", footer: .attributed(footer), rows: [
            IntegrationsUI.field(.textView(id: "editor", text: text, font: .monospaced(.body), minHeight: 320) { [weak self] in self?.changed($0) },
                                 identifier: "instructions.editor"),
        ])]
    }

    /// Keeps the text, and saves it once typing pauses for a second.
    private func changed(_ new: String) {
        text = new
        guard loaded else { return }
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            await self.store.setInstructions(new)
        }
    }
}

/// Settings › Skills: the installed skills, buttons to write or import one, and each skill's page.
final class SkillsViewController: FormViewController, UIDocumentPickerDelegate {
    let store: ChatStore
    let router: ChatRouter
    private let empty: UIContentUnavailableView = {
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "book.closed")
        config.text = "No Skills"
        config.secondaryText = "Write a skill, or import a skill folder or a SKILL.md from Files."
        let view = UIContentUnavailableView(configuration: config)
        view.isUserInteractionEnabled = false
        return view
    }()

    /// Folders, and Markdown files (a lone SKILL.md).
    static let types: [UTType] = [.folder, UTType(filenameExtension: "md") ?? .plainText, .plainText]

    init(store: ChatStore, router: ChatRouter) {
        self.store = store
        self.router = router
        super.init()
        title = "Skills"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Over the list, which keeps its buttons: SwiftUI's overlay that lets taps through.
        view.addFilling(empty)
    }

    override func updateProperties() {
        super.updateProperties()
        empty.isHidden = !store.skills.isEmpty
    }

    override func sections() -> [FormSection] {
        let skills: [FormRow] = store.skills.map { skill in
            .custom(id: "skill.\(skill.name)", action: { [weak self] in self?.open(skill) }, make: { SkillRowView() }, update: { row in row.set(skill) })
                .swipe([UIContextualAction(style: .destructive, title: "Delete") { [weak self] _, _, done in
                    guard let self else { return done(false) }
                    Task { await self.store.removeSkill(skill.name) }
                    done(true)
                }])
        }
        return [FormSection(id: "skills", footer: """
            A skill is a folder with a SKILL.md: instructions, and files they refer to. Pi reads one when a task matches its description, or you \
            run it by typing / in a message. Write one here, or import one from Files. Scripts in a skill don't run on iPhone. Unzip a .zip or \
            .skill file in Files first. Only you can add or change skills.
            """, rows: skills + [
            .button("New Skill", symbol: "square.and.pencil", id: "new") { [weak self] in self?.create() }.identifier("skills.new"),
            .button("Import Skill…", symbol: "square.and.arrow.down", id: "import") { [weak self] in self?.pickImport() }.identifier("skills.import"),
        ])]
    }

    private func open(_ skill: SkillLibrary.Skill) {
        navigationController?.pushViewController(SkillDetailViewController(store: store, skill: skill), animated: true)
    }

    private func create() {
        present(UINavigationController(rootViewController: SkillEditorViewController(store: store, original: nil)), animated: true)
    }

    private func pickImport() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: Self.types)
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        pick(url)
    }

    private func pick(_ url: URL) {
        do {
            let skill = try SkillLibrary.preview(url)
            if store.skills.contains(where: { $0.name == skill.name }) {
                IntegrationsUI.confirm(
                    "Replace “\(skill.name)”?", message: "A skill with this name is installed. Messages that already ran it keep what they sent.",
                    button: "Replace", from: self
                ) { [weak self] in self?.run(url, replace: true) }
            } else {
                run(url, replace: false)
            }
        } catch {
            topPresented.showAlert("Can't import the skill", message: String(describing: error))
        }
    }

    private func run(_ url: URL, replace: Bool) {
        Task {
            do {
                let imported = try await store.importSkill(from: url, replace: replace)
                if !imported.warnings.isEmpty {
                    topPresented.showAlert("Imported “\(imported.name)”", message: imported.warnings.joined(separator: "\n\n"))
                }
            } catch {
                topPresented.showAlert("Can't import the skill", message: String(describing: error))
            }
        }
    }
}

/// A skill in the list: its name, "/ only" when Pi doesn't read it on its own, a warning sign, and its description.
final class SkillRowView: UIView {
    private let name = UILabel(font: .monospaced(.body))
    private let slashOnly = PiChipView(content: UILabel("/ only", font: .preferredFont(forTextStyle: .caption2)),
                                       insets: .init(top: 1, leading: 5, bottom: 1, trailing: 5))
    private let warning = UIImageView(symbol: "exclamationmark.triangle", style: .caption1, color: .systemOrange)
    private let detail = UILabel(font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel, lines: 2)

    init() {
        super.init(frame: .zero)
        slashOnly.hugging(.horizontal)
        let title = UIStackView(.horizontal, spacing: 6, alignment: .center, [name, slashOnly, warning, SpacerView()])
        addFilling(UIStackView(.vertical, spacing: 2, alignment: .fill, [title, detail]))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ skill: SkillLibrary.Skill) {
        name.text = skill.name
        slashOnly.isHidden = skill.modelInvocable
        warning.isHidden = skill.warnings.isEmpty
        detail.text = skill.description
    }
}

/// One skill: what the model sees, how it runs, its files, and its SKILL.md as written. Edit opens the editor; a
/// rename there keeps this page on the skill. Presented as a sheet's root, it has Done.
final class SkillDetailViewController: FormViewController {
    let store: ChatStore
    private var name: String { didSet { title = name; reload() } }
    private var source = ""
    /// The skill whose source `source` is, to read it again when the skill changes.
    private var shown: SkillLibrary.Skill?

    init(store: ChatStore, skill: SkillLibrary.Skill) {
        self.store = store
        name = skill.name
        super.init()
        title = skill.name
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var skill: SkillLibrary.Skill? { store.skills.first { $0.name == name } }
    private var isSheetRoot: Bool { navigationController?.viewControllers.first === self && navigationController?.presentingViewController != nil }

    override func updateProperties() {
        let skill = skill
        if skill != shown || shown == nil {
            shown = skill
            source = (try? store.skillLibrary.source(name)) ?? ""
        }
        super.updateProperties()
        var items: [UIBarButtonItem] = []
        if isSheetRoot {
            let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
            items.append(done)
        }
        if let skill {
            let edit = UIBarButtonItem(title: "Edit", primaryAction: UIAction { [weak self] _ in self?.edit(skill) })
            edit.accessibilityIdentifier = "skill.edit"
            items.append(edit)
        }
        navigationItem.rightBarButtonItems = items
    }

    override func emptyState() -> UIContentUnavailableConfiguration? {
        guard skill == nil else { return nil }
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "book.closed")
        config.text = "Skill Removed"
        return config
    }

    override func sections() -> [FormSection] {
        guard let skill else { return [] }
        var sections = [
            FormSection(header: "Description", rows: [.text(skill.description, id: "description")]),
        ]
        var invocation: [FormRow] = [
            .value("Pi reads it when it fits", skill.modelInvocable ? "Yes" : "No"),
            .value("In the / menu", skill.userInvocable ? "Yes" : "No"),
        ]
        if let license = skill.license { invocation.append(.value("License", license)) }
        if let compatibility = skill.compatibility { invocation.append(.value("Compatibility", compatibility)) }
        sections.append(FormSection(id: "invocation", footer: "Set with disable-model-invocation and user-invocable in its frontmatter.", rows: invocation))
        if !skill.warnings.isEmpty {
            sections.append(FormSection(header: "Notes", rows: skill.warnings.map { warning in
                .text(warning, symbol: "exclamationmark.triangle", tint: .systemOrange, color: .systemOrange)
            }))
        }
        if !skill.files.isEmpty {
            sections.append(FormSection(header: "Files", rows: skill.files.map { file in .text(file, font: .monospaced(.footnote)) }))
        }
        sections.append(FormSection(header: "SKILL.md", rows: [
            IntegrationsUI.selectable(id: "source", text: source, font: .monospaced(.footnote), color: .label),
        ]))
        sections.append(FormSection(id: "remove", rows: [
            .button("Remove Skill", role: .destructive) { [weak self] in self?.confirmRemove(skill) },
        ]))
        return sections
    }

    private func edit(_ skill: SkillLibrary.Skill) {
        // The skill as it was when Edit was tapped, so a rename doesn't empty the sheet before it closes.
        let editor = SkillEditorViewController(store: store, original: skill) { [weak self] saved in
            guard let self else { return }
            // `Skill` holds no body, so an instructions-only edit leaves it equal: reload here.
            self.name = saved.name
            self.source = (try? self.store.skillLibrary.source(saved.name)) ?? ""
            self.shown = self.skill
            self.reload()
        }
        present(UINavigationController(rootViewController: editor), animated: true)
    }

    private func confirmRemove(_ skill: SkillLibrary.Skill) {
        IntegrationsUI.confirm("Remove “\(skill.name)”?", message: "Messages that already ran it keep what they sent.", button: "Remove", from: self) {
            [weak self] in
            guard let self else { return }
            Task {
                await self.store.removeSkill(skill.name)
                if self.isSheetRoot { self.dismiss(animated: true) } else { self.navigationController?.popViewController(animated: true) }
            }
        }
    }
}

/// Writes a new skill or edits one: its name, description, how it runs, and its instructions (the SKILL.md body).
/// Saving composes the SKILL.md (`SkillLibrary.compose`, keeping other frontmatter fields of an edited skill) and checks
/// it like an import; an edited skill keeps its other files.
final class SkillEditorViewController: FormViewController {
    let store: ChatStore
    /// The skill being edited; nil for a new one.
    let original: SkillLibrary.Skill?
    private let saved: (SkillLibrary.Skill) -> Void
    private var name = "" {
        didSet {
            // Names are folder names and "/" commands: lowercase, hyphens for spaces.
            let normalized = name.lowercased().replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "_", with: "-")
            if normalized != name { name = normalized }
            reload()
        }
    }
    private var summary = "" { didSet { reload() } }
    private var modelInvocable = true { didSet { reload() } }
    private var userInvocable = true { didSet { reload() } }
    private var instructions = "" { didSet { reload() } }
    /// The SKILL.md being edited, as read when the editor opened.
    private var source: String?
    private var initial: [String] = []
    private var loaded = false
    private var saving = false { didSet { reload() } }

    private lazy var saveItem: UIBarButtonItem = {
        let item = UIBarButtonItem(title: "Save", primaryAction: UIAction { [weak self] _ in self?.save() })
        item.style = .prominent
        item.accessibilityIdentifier = "skill.editor.save"
        return item
    }()

    init(store: ChatStore, original: SkillLibrary.Skill?, saved: @escaping (SkillLibrary.Skill) -> Void = { _ in }) {
        self.store = store
        self.original = original
        self.saved = saved
        super.init()
        title = original == nil ? "New Skill" : "Edit Skill"
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = saveItem
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var fields: [String] { [name, summary, String(modelInvocable), String(userInvocable), instructions] }
    private var changed: Bool { loaded && fields != initial }
    private var trimmedSummary: String { summary.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var nameProblem: String? {
        if name.isEmpty { return nil }
        if !SkillLibrary.validName(name) {
            return "Lowercase letters, digits and single hyphens, not at the start or end, at most \(SkillLibrary.maxNameLength) characters."
        }
        if name != original?.name, store.skills.contains(where: { $0.name == name }) { return "A skill named “\(name)” is installed." }
        return nil
    }

    private var canSave: Bool {
        !saving && changed && !name.isEmpty && nameProblem == nil && !trimmedSummary.isEmpty
            && trimmedSummary.count <= SkillLibrary.maxDescriptionLength
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        load()
    }

    override func updateProperties() {
        super.updateProperties()
        saveItem.isEnabled = canSave
        // Swiping the sheet away would lose the edits. The sheet is the navigation controller around the editor.
        isModalInPresentation = changed
        navigationController?.isModalInPresentation = changed
    }

    override func sections() -> [FormSection] {
        let command = name.isEmpty ? "name" : name
        let nameFooter: FormText = if let nameProblem {
            IntegrationsUI.footer(nameProblem, color: .systemOrange)
        } else if let original, name != original.name, !name.isEmpty {
            .plain("Renames “\(original.name)”. Type /\(name) to run it.")
        } else {
            .plain("You run it by typing /\(command).")
        }
        let descriptionFooter: FormText = trimmedSummary.count > SkillLibrary.maxDescriptionLength
            ? IntegrationsUI.footer("\(trimmedSummary.count.formatted()) of \(SkillLibrary.maxDescriptionLength.formatted()) characters", color: .systemOrange)
            : "Every conversation's prompt lists it, so Pi knows when the skill fits."
        let lines = instructions.isEmpty ? 0 : instructions.components(separatedBy: "\n").count
        let instructionsFooter: FormText? = if lines > SkillLibrary.suggestedBodyLines {
            IntegrationsUI.footer("\(lines.formatted()) lines; skills over \(SkillLibrary.suggestedBodyLines) lines are cut when read.", color: .systemOrange)
        } else if let original, !original.files.isEmpty {
            .plain("Its other files (\(original.files.count.formatted())) are kept. Messages that already ran the skill keep what they sent.")
        } else if original != nil {
            "Messages that already ran the skill keep what they sent."
        } else {
            nil
        }
        return [
            FormSection(header: "Name", footer: nameFooter, rows: [
                IntegrationsUI.field(.textField(id: "name", placeholder: "name", text: name, autocapitalization: .none, autocorrection: false,
                                                monospaced: true) { [weak self] in self?.name = $0 }, identifier: "skill.editor.name"),
            ]),
            FormSection(header: "Description", footer: descriptionFooter, rows: [
                IntegrationsUI.field(.textView(id: "description", text: summary, placeholder: "What it does, and when Pi should use it") { [weak self] in
                    self?.summary = $0
                }, identifier: "skill.editor.description"),
            ]),
            FormSection(id: "invocation", footer: modelInvocable
                ? "Pi may read the skill on its own when a task matches the description."
                : "Only you run it, with /; the prompt doesn't list it.", rows: [
                .toggle("Pi reads it when it fits", isOn: modelInvocable) { [weak self] in self?.modelInvocable = $0 },
                .toggle("In the / menu", isOn: userInvocable) { [weak self] in self?.userInvocable = $0 },
            ]),
            FormSection(header: "Instructions", footer: instructionsFooter, rows: [
                IntegrationsUI.field(.textView(id: "instructions", text: instructions,
                                               placeholder: "Markdown: the steps to follow. $ARGUMENTS is replaced with what you type after /\(command).",
                                               font: .monospaced(.body), minHeight: 280, autocapitalization: .none) { [weak self] in self?.instructions = $0 },
                                     identifier: "skill.editor.instructions"),
            ]),
        ]
    }

    private func load() {
        guard !loaded else { return }
        if let original {
            let text = (try? store.skillLibrary.source(original.name)) ?? ""
            source = text
            name = original.name
            summary = original.description
            modelInvocable = original.modelInvocable
            userInvocable = original.userInvocable
            instructions = SkillLibrary.parse(text)?.body ?? ""
        }
        initial = fields
        loaded = true
        reload()
    }

    private func save() {
        let text = SkillLibrary.compose(
            name: name, description: trimmedSummary, modelInvocable: modelInvocable, userInvocable: userInvocable,
            body: instructions, keeping: source
        )
        saving = true
        Task {
            defer { saving = false }
            do {
                let skill = try await store.saveSkill(text, replacing: original?.name)
                saved(skill)
                dismiss(animated: true)
            } catch {
                showAlert("Can't save the skill", message: String(describing: error))
            }
        }
    }
}

// MARK: - Shared by the integrations' screens

/// What Settings' MCP server, SSH host and skill screens share on top of FormKit.
@MainActor
enum IntegrationsUI {
    /// A text field or editor row whose own field carries `identifier` (and `label` for VoiceOver, where the placeholder
    /// is an example), as `.accessibilityIdentifier` on a SwiftUI `TextField` did. FormKit's rows label only the cell.
    static func field(_ row: FormRow, label: String? = nil, identifier: String? = nil) -> FormRow {
        let enabled = row.isEnabled
        switch row.kind {
        case let .textField(config):
            return row.with {
                $0.kind = .custom(make: { FormTextFieldView() }, update: { view in
                    guard let view = view as? FormTextFieldView else { return }
                    view.configure(config, enabled: enabled)
                    if let label { view.field.accessibilityLabel = label }
                    view.field.accessibilityIdentifier = identifier
                })
            }
        case let .textView(config):
            return row.with {
                $0.kind = .custom(make: { FormTextView() }, update: { view in
                    guard let view = view as? FormTextView else { return }
                    view.configure(config, enabled: enabled)
                    if let label { view.textView.accessibilityLabel = label }
                    view.textView.accessibilityIdentifier = identifier
                })
            }
        default:
            return row
        }
    }

    /// Read-only text that can be selected and copied (`.textSelection(.enabled)`): an error, a SKILL.md.
    static func selectable(id: String, text: String, font: UIFont, color: UIColor) -> FormRow {
        .custom(id: id, make: { SelectableLabel() }, update: { label in
            label.font = font
            label.textColor = color
            label.text = text
        })
    }

    /// A footer in a color: an error, a warning.
    static func footer(_ text: String, color: UIColor) -> FormText {
        .attributed(NSAttributedString(string: text, attributes: [.font: UIFont.preferredFont(forTextStyle: .footnote), .foregroundColor: color]))
    }

    /// Asks before a destructive step (SwiftUI's `confirmationDialog`). An alert, as `ConversationDialogs` asks: iOS 26
    /// draws an action sheet from a list row as a popover with no Cancel.
    static func confirm(_ title: String, message: String, button: String, from controller: UIViewController, action: @escaping @MainActor () -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: button, style: .destructive) { _ in action() })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        controller.topPresented.present(alert, animated: true)
    }
}
