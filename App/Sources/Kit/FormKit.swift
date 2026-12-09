import UIKit

// A form or list screen in UIKit (SwiftUI's `Form` and `List`): subclass `FormViewController` and return the screen's
// sections from `sections()`. It's called from `updateProperties()`, so whatever it reads from `ChatStore` (or any
// `@Observable`) rebuilds the screen when it changes; for a screen's own state, call `reload()` from its `didSet`.
// Rows keep their cells across rebuilds by `id`, so a text field being edited keeps the keyboard.
//
//     final class ExampleViewController: FormViewController {
//         private var name = "" { didSet { reload() } }
//         override func sections() -> [FormSection] {
//             [FormSection(header: "Name", footer: "Shown in the list.", rows: [
//                 .textField(id: "name", placeholder: "Name", text: name) { [weak self] in self?.name = $0 },
//                 .toggle("Enabled", isOn: store.enabled) { [weak self] in self?.store.enabled = $0 },
//                 .navigation("Details", icon: .init("info.circle.fill", .systemBlue)) { [weak self] in self?.router.push(.settings) },
//             ])]
//         }
//     }

/// A white symbol on a colored rounded square, as iOS Settings draws its rows' icons (SwiftUI's `SettingsIcon`).
struct FormIcon: Hashable {
    let symbol: String
    let tint: UIColor

    init(_ symbol: String, _ tint: UIColor) {
        self.symbol = symbol
        self.tint = tint
    }
}

struct FormOption: Hashable {
    let id: String
    let title: String
    var subtitle: String? = nil
    var symbol: String? = nil
}

/// A footer or header's text: plain, or inline Markdown whose links open like any link in the chat.
enum FormText: ExpressibleByStringLiteral {
    case plain(String)
    case markdown(String)
    case attributed(NSAttributedString)

    init(stringLiteral value: String) { self = .plain(value) }
}

struct FormSection {
    var id: String
    var header: String?
    var footer: FormText?
    var rows: [FormRow]

    /// `id` defaults to the header; give one when two sections share a header or have none.
    init(id: String? = nil, header: String? = nil, footer: FormText? = nil, rows: [FormRow]) {
        self.id = id ?? header ?? "section"
        self.header = header
        self.footer = footer
        self.rows = rows
    }
}

struct FormRow {
    enum Role { case normal, destructive, prominent }

    enum Kind {
        /// A list content row: `UIListContentConfiguration` plus accessories.
        case content(Content)
        case toggle(Content, isOn: Bool, changed: @MainActor (Bool) -> Void)
        case textField(TextField)
        case textView(TextView)
        case menu(Content, value: String, menu: @MainActor () -> UIMenu)
        case custom(make: @MainActor () -> UIView, update: @MainActor (UIView) -> Void)
    }

    struct Content {
        var title: String
        var subtitle: String?
        var value: String?
        /// The value under the title rather than at the trailing side, for long values.
        var valueBelow = false
        var icon: FormIcon?
        var symbol: (name: String, tint: UIColor)?
        var titleColor: UIColor?
        var titleFont: UIFont?
        var alignment: UIListContentConfiguration.TextProperties.TextAlignment = .natural
        var accessory: Accessory = .none
    }

    enum Accessory { case none, disclosure, checkmark, spinner, detail(String), symbol(String, UIColor) }

    struct TextField {
        var title: String?
        var placeholder: String
        var text: String
        var secure = false
        var keyboard: UIKeyboardType = .default
        var contentType: UITextContentType?
        var autocapitalization: UITextAutocapitalizationType = .sentences
        var autocorrection = true
        var monospaced = false
        var returnKey: UIReturnKeyType = .default
        var changed: @MainActor (String) -> Void
        var submitted: (@MainActor () -> Void)?
    }

    struct TextView {
        var text: String
        var placeholder: String?
        var font: UIFont
        var minHeight: CGFloat
        var autocapitalization: UITextAutocapitalizationType = .sentences
        var autocorrection = true
        var changed: @MainActor (String) -> Void
    }

    var id: String
    var kind: Kind
    /// Tapping the row; rows without one don't highlight.
    var action: (@MainActor () -> Void)?
    var isEnabled = true
    var trailingSwipe: [UIContextualAction] = []
    var leadingSwipe: [UIContextualAction] = []
    var contextMenu: (@MainActor () -> UIMenu?)?
    /// On the row's control when it has one (a switch, a field, a menu), else on the cell.
    var accessibilityIdentifier: String?
    /// A chevron on a custom row with an action; off for rows that act in place rather than push.
    var showsChevron = true
    /// No background and no insets: a custom row's view reaches the section's edges (`.listRowBackground(Color.clear)`
    /// with `.listRowInsets(EdgeInsets())`), as a header over the list or a control as wide as the section.
    var isBare = false

    func with(_ change: (inout FormRow) -> Void) -> FormRow {
        var row = self
        change(&row)
        return row
    }

    /// Swipe actions (trailing first is the full-swipe one).
    func swipe(_ actions: [UIContextualAction], leading: [UIContextualAction] = []) -> FormRow { with { $0.trailingSwipe = actions; $0.leadingSwipe = leading } }
    func menu(_ menu: @escaping @MainActor () -> UIMenu?) -> FormRow { with { $0.contextMenu = menu } }
    func enabled(_ enabled: Bool) -> FormRow { with { $0.isEnabled = enabled } }
    func identifier(_ identifier: String) -> FormRow { with { $0.accessibilityIdentifier = identifier } }
    func chevron(_ shown: Bool) -> FormRow { with { $0.showsChevron = shown } }
    func bare() -> FormRow { with { $0.isBare = true } }
}

// MARK: - Row factories

extension FormRow {
    /// A row that pushes a screen: a chevron, an optional value on the trailing side.
    static func navigation(_ title: String, subtitle: String? = nil, value: String? = nil, icon: FormIcon? = nil, id: String? = nil,
                           action: @escaping @MainActor () -> Void) -> FormRow {
        FormRow(id: id ?? title, kind: .content(Content(title: title, subtitle: subtitle, value: value, icon: icon, accessory: .disclosure)), action: action)
    }

    /// A label and its value (`LabeledContent`); `below` puts a long value under the label.
    static func value(_ title: String, _ value: String?, subtitle: String? = nil, icon: FormIcon? = nil, below: Bool = false, id: String? = nil,
                      action: (@MainActor () -> Void)? = nil) -> FormRow {
        FormRow(id: id ?? title, kind: .content(Content(title: title, subtitle: subtitle, value: value, valueBelow: below, icon: icon)), action: action)
    }

    /// Text, with an optional secondary line and a symbol.
    static func text(_ title: String, subtitle: String? = nil, symbol: String? = nil, tint: UIColor = .secondaryLabel, icon: FormIcon? = nil,
                     color: UIColor? = nil, font: UIFont? = nil, accessory: Accessory = .none, id: String? = nil,
                     action: (@MainActor () -> Void)? = nil) -> FormRow {
        FormRow(id: id ?? title, kind: .content(Content(title: title, subtitle: subtitle, icon: icon, symbol: symbol.map { ($0, tint) },
                                                        titleColor: color, titleFont: font, accessory: accessory)), action: action)
    }

    static func toggle(_ title: String, subtitle: String? = nil, icon: FormIcon? = nil, isOn: Bool, id: String? = nil,
                       changed: @escaping @MainActor (Bool) -> Void) -> FormRow {
        FormRow(id: id ?? title, kind: .toggle(Content(title: title, subtitle: subtitle, icon: icon), isOn: isOn, changed: changed))
    }

    /// A button row: centered and tinted, or red for `.destructive`.
    static func button(_ title: String, symbol: String? = nil, role: Role = .normal, centered: Bool = false, id: String? = nil,
                       action: @escaping @MainActor () -> Void) -> FormRow {
        let color: UIColor = role == .destructive ? .systemRed : .tintColor
        return FormRow(id: id ?? title, kind: .content(Content(title: title, symbol: symbol.map { ($0, color) }, titleColor: color,
                                                               titleFont: role == .prominent ? .preferred(.body, weight: .semibold) : nil,
                                                               alignment: centered ? .center : .natural)), action: action)
    }

    /// A choice among options, as a pop-up menu on the trailing side (`Picker` in a `Form`).
    static func picker(_ title: String, subtitle: String? = nil, icon: FormIcon? = nil, options: [FormOption], selection: String, id: String? = nil,
                       changed: @escaping @MainActor (String) -> Void) -> FormRow {
        let selected = options.first { $0.id == selection }
        return FormRow(id: id ?? title, kind: .menu(Content(title: title, subtitle: subtitle, icon: icon), value: selected?.title ?? "", menu: {
            UIMenu(options: .singleSelection, children: options.map { option in
                UIAction(title: option.title, subtitle: option.subtitle, image: option.symbol.flatMap { UIImage(systemName: $0) },
                         state: option.id == selection ? .on : .off) { _ in changed(option.id) }
            })
        }))
    }

    /// A row with a trailing pull-down menu of actions.
    static func menu(_ title: String, value: String, icon: FormIcon? = nil, id: String? = nil, menu: @escaping @MainActor () -> UIMenu) -> FormRow {
        FormRow(id: id ?? title, kind: .menu(Content(title: title, icon: icon), value: value, menu: menu))
    }

    /// One option of an inline choice: a checkmark when chosen.
    static func check(_ title: String, subtitle: String? = nil, icon: FormIcon? = nil, checked: Bool, id: String? = nil,
                      action: @escaping @MainActor () -> Void) -> FormRow {
        FormRow(id: id ?? title, kind: .content(Content(title: title, subtitle: subtitle, icon: icon, accessory: checked ? .checkmark : .none)), action: action)
    }

    /// A spinner and a line of text.
    static func progress(_ title: String, id: String? = nil) -> FormRow {
        FormRow(id: id ?? title, kind: .content(Content(title: title, titleColor: .secondaryLabel, accessory: .spinner)))
    }

    static func textField(id: String, title: String? = nil, placeholder: String, text: String, secure: Bool = false, keyboard: UIKeyboardType = .default,
                          contentType: UITextContentType? = nil, autocapitalization: UITextAutocapitalizationType = .sentences, autocorrection: Bool = true,
                          monospaced: Bool = false, returnKey: UIReturnKeyType = .default,
                          submitted: (@MainActor () -> Void)? = nil, changed: @escaping @MainActor (String) -> Void) -> FormRow {
        FormRow(id: id, kind: .textField(TextField(title: title, placeholder: placeholder, text: text, secure: secure, keyboard: keyboard,
                                                   contentType: contentType, autocapitalization: autocapitalization, autocorrection: autocorrection,
                                                   monospaced: monospaced, returnKey: returnKey, changed: changed, submitted: submitted)))
    }

    /// A multi-line editor that grows with its text (`TextField(axis: .vertical)` / `TextEditor`).
    static func textView(id: String, text: String, placeholder: String? = nil, font: UIFont = .preferredFont(forTextStyle: .body), minHeight: CGFloat = 44,
                         autocapitalization: UITextAutocapitalizationType = .sentences, autocorrection: Bool = true,
                         changed: @escaping @MainActor (String) -> Void) -> FormRow {
        FormRow(id: id, kind: .textView(TextView(text: text, placeholder: placeholder, font: font, minHeight: minHeight,
                                                 autocapitalization: autocapitalization, autocorrection: autocorrection, changed: changed)))
    }

    /// Any view. `make` runs once per cell; `update` on every rebuild, with the view `make` returned.
    static func custom<V: UIView>(id: String, action: (@MainActor () -> Void)? = nil, make: @escaping @MainActor () -> V,
                                  update: @escaping @MainActor (V) -> Void = { _ in }) -> FormRow {
        FormRow(id: id, kind: .custom(make: make, update: { view in if let view = view as? V { update(view) } }), action: action)
    }
}

// MARK: - Controller

class FormViewController: UIViewController, UICollectionViewDelegate {
    private(set) var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<String, String>!
    private var current: [FormSection] = []
    private var rows: [String: FormRow] = [:]
    private var applied = false
    private let appearance: UICollectionLayoutListConfiguration.Appearance

    init(appearance: UICollectionLayoutListConfiguration.Appearance = .insetGrouped) {
        self.appearance = appearance
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The screen's content. Read observable state here; it's called again when that changes.
    func sections() -> [FormSection] { [] }

    /// Shown instead of the list (`ContentUnavailableView`), or nil.
    func emptyState() -> UIContentUnavailableConfiguration? { nil }

    /// Rebuilds the sections: call when the screen's own state changes.
    func reload() { setNeedsUpdateProperties() }

    override func viewDidLoad() {
        super.viewDidLoad()
        var config = UICollectionLayoutListConfiguration(appearance: appearance)
        config.headerMode = .supplementary
        config.footerMode = .supplementary
        config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let row = self?.row(at: indexPath), !row.trailingSwipe.isEmpty else { return nil }
            return UISwipeActionsConfiguration(actions: row.trailingSwipe)
        }
        config.leadingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let row = self?.row(at: indexPath), !row.leadingSwipe.isEmpty else { return nil }
            return UISwipeActionsConfiguration(actions: row.leadingSwipe)
        }
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            var config = config
            let section = self?.current[safe: index]
            config.headerMode = section?.header == nil ? .none : .supplementary
            config.footerMode = section?.footer == nil ? .none : .supplementary
            return NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
        }
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.delegate = self
        collectionView.keyboardDismissMode = .interactive
        collectionView.selfSizingInvalidation = .enabledIncludingConstraints
        view.addSubview(collectionView)

        let cell = UICollectionView.CellRegistration<FormCell, String> { [weak self] cell, _, id in
            guard let row = self?.rows[id] else { return }
            cell.configure(row)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: id)
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) {
            [weak self] view, _, indexPath in
            var content = UIListContentConfiguration.header()
            content.text = self?.current[safe: indexPath.section]?.header
            view.contentConfiguration = content
        }
        let footer = UICollectionView.SupplementaryRegistration<FormFooterView>(elementKind: UICollectionView.elementKindSectionFooter) {
            [weak self] view, _, indexPath in
            view.set(self?.current[safe: indexPath.section]?.footer)
        }
        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            kind == UICollectionView.elementKindSectionHeader
                ? collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
                : collectionView.dequeueConfiguredReusableSupplementary(using: footer, for: indexPath)
        }
    }

    override func updateProperties() {
        super.updateProperties()
        guard isViewLoaded else { return }
        apply(sections())
        contentUnavailableConfiguration = emptyState()
        collectionView.isHidden = contentUnavailableConfiguration != nil
    }

    private func apply(_ sections: [FormSection]) {
        var seenSections = Set<String>()
        var built: [FormSection] = []
        var newRows: [String: FormRow] = [:]
        var snapshot = NSDiffableDataSourceSnapshot<String, String>()
        for var section in sections {
            while !seenSections.insert(section.id).inserted { section.id += "+" }
            var ids: [String] = []
            for row in section.rows {
                var key = "\(section.id)\u{1F}\(row.id)"
                while newRows[key] != nil { key += "+" }
                newRows[key] = row
                ids.append(key)
            }
            snapshot.appendSections([section.id])
            snapshot.appendItems(ids, toSection: section.id)
            built.append(section)
        }
        let kept = snapshot.itemIdentifiers.filter { rows[$0] != nil }
        snapshot.reconfigureItems(kept)
        // The layout asks whether a section has a header and footer only when it lays the section out anew.
        let ends = { (sections: [FormSection]) in sections.map { "\($0.id)\($0.header != nil)\($0.footer != nil)" } }
        let endsChanged = ends(current) != ends(built)
        current = built
        rows = newRows
        dataSource.apply(snapshot, animatingDifferences: applied && view.window != nil)
        if endsChanged { collectionView.collectionViewLayout.invalidateLayout() }
        applied = true
        refreshSupplementaries()
    }

    /// Headers and footers of sections that stayed don't reload with the snapshot.
    private func refreshSupplementaries() {
        for kind in [UICollectionView.elementKindSectionHeader, UICollectionView.elementKindSectionFooter] {
            for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: kind) {
                guard let section = current[safe: indexPath.section] else { continue }
                if let view = collectionView.supplementaryView(forElementKind: kind, at: indexPath) as? UICollectionViewListCell {
                    var content = UIListContentConfiguration.header()
                    content.text = section.header
                    view.contentConfiguration = content
                } else if let view = collectionView.supplementaryView(forElementKind: kind, at: indexPath) as? FormFooterView {
                    view.set(section.footer)
                }
            }
        }
    }

    private func row(at indexPath: IndexPath) -> FormRow? {
        dataSource.itemIdentifier(for: indexPath).flatMap { rows[$0] }
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        guard let row = row(at: indexPath) else { return false }
        return row.action != nil && row.isEnabled
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let row = row(at: indexPath), row.isEnabled else { return }
        row.action?()
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let row = row(at: indexPath), let make = row.contextMenu, make() != nil else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in make() })
    }
}

// MARK: - Cells

final class FormCell: UICollectionViewListCell {
    private var customID: String?
    private var customView: UIView?
    private var bare = false
    private lazy var toggle = UISwitch()
    private var toggleChanged: (@MainActor (Bool) -> Void)?
    private lazy var menuButton: UIButton = {
        var config = UIButton.Configuration.plain()
        config.indicator = .popup
        config.contentInsets = .zero
        config.baseForegroundColor = .secondaryLabel
        let button = UIButton(configuration: config)
        button.showsMenuAsPrimaryAction = true
        return button
    }()
    private lazy var spinner = UIActivityIndicatorView(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        toggle.on(.valueChanged) { [weak self] in
            guard let self else { return }
            self.toggleChanged?(self.toggle.isOn)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ row: FormRow) {
        accessibilityIdentifier = row.accessibilityIdentifier
        toggle.accessibilityIdentifier = nil
        menuButton.accessibilityIdentifier = nil
        bare = row.isBare
        backgroundConfiguration = row.isBare ? .clear() : defaultBackgroundConfiguration()
        switch row.kind {
        case let .content(content):
            removeCustom()
            contentConfiguration = Self.listContent(content, enabled: row.isEnabled)
            accessories = accessories(for: content.accessory)
        case let .toggle(content, isOn, changed):
            removeCustom()
            contentConfiguration = Self.listContent(content, enabled: row.isEnabled)
            toggleChanged = changed
            if toggle.isOn != isOn { toggle.setOn(isOn, animated: window != nil) }
            toggle.isEnabled = row.isEnabled
            toggle.accessibilityLabel = content.title
            toggle.accessibilityIdentifier = row.accessibilityIdentifier
            accessibilityIdentifier = nil
            accessories = [.customView(configuration: .init(customView: toggle, placement: .trailing()))]
        case let .menu(content, value, menu):
            removeCustom()
            contentConfiguration = Self.listContent(content, enabled: row.isEnabled)
            menuButton.configuration?.title = value
            menuButton.menu = menu()
            menuButton.isEnabled = row.isEnabled
            menuButton.accessibilityLabel = content.title
            menuButton.accessibilityValue = value
            menuButton.accessibilityIdentifier = row.accessibilityIdentifier
            accessibilityIdentifier = nil
            accessories = [.customView(configuration: .init(customView: menuButton, placement: .trailing(), reservedLayoutWidth: .actual))]
        case let .textField(field):
            let view: FormTextFieldView = custom(id: row.id) { FormTextFieldView() }
            view.configure(field, enabled: row.isEnabled)
            view.field.accessibilityIdentifier = row.accessibilityIdentifier
            accessibilityIdentifier = nil
            accessories = []
        case let .textView(editor):
            let view: FormTextView = custom(id: row.id) { FormTextView() }
            view.configure(editor, enabled: row.isEnabled)
            view.textView.accessibilityIdentifier = row.accessibilityIdentifier
            accessibilityIdentifier = nil
            accessories = []
        case let .custom(make, update):
            let view: UIView = custom(id: row.id, make: make)
            update(view)
            accessories = row.action != nil && row.showsChevron ? [.disclosureIndicator()] : []
        }
    }

    private func accessories(for accessory: FormRow.Accessory) -> [UICellAccessory] {
        switch accessory {
        case .none: return []
        case .disclosure: return [.disclosureIndicator()]
        case .checkmark: return [.checkmark()]
        case .spinner:
            spinner.startAnimating()
            return [.customView(configuration: .init(customView: spinner, placement: .trailing()))]
        case let .detail(text): return [.label(text: text)]
        case let .symbol(name, tint):
            let image = UIImageView(symbol: name, style: .body, color: tint)
            return [.customView(configuration: .init(customView: image, placement: .trailing()))]
        }
    }

    private static func listContent(_ content: FormRow.Content, enabled: Bool) -> UIListContentConfiguration {
        var config: UIListContentConfiguration
        if content.value != nil, !content.valueBelow {
            config = .valueCell()
            config.secondaryText = content.value
            config.prefersSideBySideTextAndSecondaryText = true
        } else if content.subtitle != nil || content.value != nil {
            config = .subtitleCell()
            config.secondaryText = content.valueBelow ? content.value : content.subtitle
            config.secondaryTextProperties.color = .secondaryLabel
            config.secondaryTextProperties.font = .preferredFont(forTextStyle: content.valueBelow ? .body : .footnote)
            config.textToSecondaryTextVerticalPadding = 2
        } else {
            config = .cell()
        }
        config.text = content.title
        if content.value != nil, content.subtitle != nil, !content.valueBelow {
            // A value and a subtitle: the subtitle goes under the title.
            config = .subtitleCell()
            config.text = content.title
            config.secondaryText = content.subtitle
            config.secondaryTextProperties.color = .secondaryLabel
            config.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
        }
        if let color = content.titleColor { config.textProperties.color = color }
        if let font = content.titleFont { config.textProperties.font = font }
        config.textProperties.alignment = content.alignment
        if let icon = content.icon {
            config.image = SettingsIconRenderer.image(symbol: icon.symbol, tint: icon.tint)
            config.imageProperties.reservedLayoutSize = CGSize(width: UIListContentConfiguration.ImageProperties.standardDimension, height: 0)
        } else if let symbol = content.symbol {
            config.image = UIImage(systemName: symbol.name)
            config.imageProperties.tintColor = symbol.tint
        }
        if !enabled {
            config.textProperties.color = .tertiaryLabel
            config.secondaryTextProperties.color = .tertiaryLabel
        }
        return config
    }

    /// The row's own view, kept while the cell shows the same row.
    private func custom<V: UIView>(id: String, make: () -> V) -> V {
        if customID == id, let view = customView as? V { return view }
        removeCustom()
        contentConfiguration = nil
        let view = make()
        customID = id
        customView = view
        view.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(view)
        if bare {
            contentView.addFilling(view)
        } else {
            // A list row's insets: the margins at the sides, a content configuration's above and below, and its height
            // at least a standard row's.
            let insets = UIListContentConfiguration.cell().directionalLayoutMargins
            let guide = contentView.layoutMarginsGuide
            let minimum = contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
            minimum.priority = .init(999)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
                guide.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                view.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: insets.top),
                contentView.bottomAnchor.constraint(greaterThanOrEqualTo: view.bottomAnchor, constant: insets.bottom),
                view.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
                minimum,
            ])
            let snug = view.topAnchor.constraint(equalTo: contentView.topAnchor, constant: insets.top)
            snug.priority = .init(998)
            snug.isActive = true
        }
        return view
    }

    private func removeCustom() {
        customView?.removeFromSuperview()
        customView = nil
        customID = nil
    }
}

final class FormTextFieldView: UIView, UITextFieldDelegate {
    let field = UITextField()
    private let title = UILabel(nil, font: .preferredFont(forTextStyle: .body))
    private var changed: (@MainActor (String) -> Void)?
    private var submitted: (@MainActor () -> Void)?

    init() {
        super.init(frame: .zero)
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.clearButtonMode = .whileEditing
        field.delegate = self
        field.on(.editingChanged) { [weak self] in
            guard let self else { return }
            self.changed?(self.field.text ?? "")
        }
        title.hugging(.horizontal)
        let stack = UIStackView(.horizontal, spacing: 12, alignment: .center, [title, field])
        addFilling(stack)
        heightAnchor.constraint(greaterThanOrEqualToConstant: 22).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ config: FormRow.TextField, enabled: Bool) {
        title.text = config.title
        title.isHidden = config.title == nil
        field.textAlignment = config.title == nil ? .natural : .right
        field.placeholder = config.placeholder
        if field.text != config.text, !field.isFirstResponder || field.markedTextRange == nil { field.text = config.text }
        field.isSecureTextEntry = config.secure
        field.keyboardType = config.keyboard
        field.textContentType = config.contentType
        field.autocapitalizationType = config.autocapitalization
        field.autocorrectionType = config.autocorrection ? .default : .no
        field.spellCheckingType = config.autocorrection ? .default : .no
        field.font = config.monospaced ? .monospaced(.body) : .preferredFont(forTextStyle: .body)
        field.returnKeyType = config.returnKey
        field.isEnabled = enabled
        field.accessibilityLabel = config.title ?? config.placeholder
        changed = config.changed
        submitted = config.submitted
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if let submitted { submitted() } else { textField.resignFirstResponder() }
        return true
    }
}

final class FormTextView: UIView, UITextViewDelegate {
    let textView = UITextView()
    private let placeholder = UILabel(nil, font: .preferredFont(forTextStyle: .body), color: .placeholderText, lines: 0)
    private var minHeight: NSLayoutConstraint!
    private var changed: (@MainActor (String) -> Void)?

    init() {
        super.init(frame: .zero)
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.adjustsFontForContentSizeCategory = true
        textView.delegate = self
        addFilling(textView)
        addSubview(placeholder)
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        minHeight = heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        NSLayoutConstraint.activate([
            placeholder.topAnchor.constraint(equalTo: topAnchor),
            placeholder.leadingAnchor.constraint(equalTo: leadingAnchor),
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            minHeight,
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ config: FormRow.TextView, enabled: Bool) {
        textView.font = config.font
        placeholder.font = config.font
        if textView.text != config.text, textView.markedTextRange == nil { textView.text = config.text }
        placeholder.text = config.placeholder
        placeholder.isHidden = !textView.text.isEmpty
        minHeight.constant = config.minHeight
        textView.autocapitalizationType = config.autocapitalization
        textView.autocorrectionType = config.autocorrection ? .default : .no
        textView.spellCheckingType = config.autocorrection ? .default : .no
        textView.isEditable = enabled
        textView.accessibilityLabel = config.placeholder
        changed = config.changed
    }

    func textViewDidChange(_ textView: UITextView) {
        placeholder.isHidden = !textView.text.isEmpty
        invalidateIntrinsicContentSize()
        changed?(textView.text)
    }
}

/// A grouped section's footer, whose Markdown links open like the chat's.
final class FormFooterView: UICollectionReusableView, UITextViewDelegate {
    private let textView = UITextView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        textView.isEditable = false
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.adjustsFontForContentSizeCategory = true
        textView.delegate = self
        let margins = UIListContentConfiguration.footer().directionalLayoutMargins
        addSubview(textView, insets: margins, priority: .init(999))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ text: FormText?) {
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.preferredFont(forTextStyle: .footnote), .foregroundColor: UIColor.secondaryLabel]
        switch text {
        case nil: textView.attributedText = nil
        case let .plain(string): textView.attributedText = NSAttributedString(string: string, attributes: attributes)
        case let .markdown(string): textView.attributedText = InlineMarkdown.attributed(string, attributes: attributes)
        case let .attributed(string): textView.attributedText = string
        }
        textView.isSelectable = textView.attributedText.containsAttribute(.link)
    }

    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case let .link(url) = textItem.content else { return defaultAction }
        return UIAction { _ in ChatRouter.openLink(url) }
    }
}

extension NSAttributedString {
    func containsAttribute(_ key: Key) -> Bool {
        var found = false
        enumerateAttribute(key, in: NSRange(location: 0, length: length)) { value, _, stop in
            if value != nil { found = true; stop.pointee = true }
        }
        return found
    }
}

/// Inline Markdown (bold, italic, code, links) as an attributed string, on `attributes`.
enum InlineMarkdown {
    static func attributed(_ source: String, attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let parsed = try? AttributedString(markdown: source, options: options) else {
            return NSAttributedString(string: source, attributes: attributes)
        }
        let base = attributes[.font] as? UIFont ?? .preferredFont(forTextStyle: .body)
        let result = NSMutableAttributedString(string: String(parsed.characters), attributes: attributes)
        var location = 0
        for run in parsed.runs {
            let length = NSAttributedString(AttributedString(parsed[run.range].characters)).length
            let range = NSRange(location: location, length: length)
            location += length
            if let link = run.link { result.addAttribute(.link, value: link, range: range) }
            if let intent = run.inlinePresentationIntent {
                var font = base
                if intent.contains(.stronglyEmphasized) { font = font.bold() }
                if intent.contains(.emphasized) { font = font.italic() }
                if intent.contains(.code) { font = .monospacedSystemFont(ofSize: base.pointSize * 0.95, weight: .regular) }
                if intent.contains(.strikethrough) { result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range) }
                result.addAttribute(.font, value: font, range: range)
            }
        }
        return result
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
