import PiRuntime
import UIKit

/// The skill a message will run, in the composer over the text; ✕ takes it off.
final class SkillChipView: UIView {
    private let label = UILabel(nil, font: .monospaced(.subheadline), color: .tintColor)

    var name: String {
        didSet { label.text = "/\(name)" }
    }

    init(name: String, remove: @escaping () -> Void) {
        self.name = name
        super.init(frame: .zero)
        label.text = "/\(name)"
        let icon = UIImageView(symbol: "book.closed.fill", style: .caption1, color: .tintColor)
        icon.isAccessibilityElement = false
        let close = UIButton.plain(symbol: "xmark.circle.fill", font: .preferredFont(forTextStyle: .body), color: .secondaryLabel, action: remove)
        close.accessibilityLabel = "Remove skill"
        close.accessibilityIdentifier = "skill.chip.remove"
        close.hugging(.horizontal)
        let row = UIStackView(.horizontal, spacing: 4, alignment: .center, [icon, label, close])
        addSubview(row, insets: .init(top: 5, leading: 10, bottom: 5, trailing: 10))
        backgroundColor = UIColor.tintColor.withAlphaComponent(0.15)
        layer.cornerCurve = .continuous
        accessibilityIdentifier = "skill.chip"
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: SkillChipView, _) in view.tintColorDidChange() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        backgroundColor = tintColor.withAlphaComponent(0.15)
        label.textColor = tintColor
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        tintColorDidChange()
    }
}

/// The skill a sent message ran, above its bubble; a tap shows the skill if it is still installed.
final class SentSkillChipView: UIView {
    let store: ChatStore
    let name: String
    private let button: UIButton

    init(store: ChatStore, name: String) {
        self.store = store
        self.name = name
        var config = UIButton.Configuration.plain()
        config.title = "/\(name)"
        config.image = UIImage(systemName: "book.closed.fill")
        config.imagePadding = 6
        config.preferredSymbolConfigurationForImage = .init(font: .monospaced(.caption1))
        config.titleTextAttributesTransformer = .init { var a = $0; a.font = .monospaced(.caption1); return a }
        config.contentInsets = .init(top: 3, leading: 8, bottom: 3, trailing: 8)
        config.cornerStyle = .capsule
        config.baseForegroundColor = .tintColor
        button = UIButton(configuration: config)
        super.init(frame: .zero)
        button.accessibilityIdentifier = "sent.skill"
        button.addAction(UIAction { [weak self] _ in self?.show() }, for: .primaryActionTriggered)
        addFilling(button)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var skill: SkillLibrary.Skill? { store.skills.first { $0.name == name } }

    override func updateProperties() {
        super.updateProperties()
        button.isEnabled = skill != nil
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        button.configuration?.background.backgroundColor = tintColor.withAlphaComponent(0.15)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        tintColorDidChange()
    }

    private func show() {
        guard let skill, let controller = owningViewController else { return }
        controller.topPresented.present(UINavigationController(rootViewController: SkillDetailViewController(store: store, skill: skill)), animated: true)
    }
}

/// The composer's "/" menu: skills whose name starts with (or contains) what follows the slash.
final class SkillSuggestionsView: UIView {
    private let stack = UIStackView(.vertical)
    private var shown: [SkillLibrary.Skill] = []
    private let pick: (SkillLibrary.Skill) -> Void

    /// The query when the draft is a "/" command being typed: "/" and name characters, nothing else yet.
    static func query(_ draft: String) -> String? {
        guard draft.hasPrefix("/") else { return nil }
        let rest = draft.dropFirst()
        guard rest.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { return nil }
        return rest.lowercased()
    }

    static func matches(_ skills: [SkillLibrary.Skill], _ query: String) -> [SkillLibrary.Skill] {
        let starts = skills.filter { $0.name.hasPrefix(query) }
        let contains = skills.filter { !$0.name.hasPrefix(query) && $0.name.contains(query) }
        return Array((starts + contains).prefix(6))
    }

    init(pick: @escaping (SkillLibrary.Skill) -> Void) {
        self.pick = pick
        super.init(frame: .zero)
        let glass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
        glass.cornerConfiguration = .corners(radius: .fixed(Self.radius))
        addFilling(glass)
        glass.contentView.addFilling(stack)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    static let radius: CGFloat = 20

    func set(_ skills: [SkillLibrary.Skill]) {
        guard skills != shown else { return }
        shown = skills
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, skill) in skills.enumerated() {
            if index > 0 { stack.addArrangedSubview(ComposerDividerView(leading: 16)) }
            stack.addArrangedSubview(row(skill))
        }
    }

    private func row(_ skill: SkillLibrary.Skill) -> UIView {
        let control = UIControl()
        let name = UILabel("/\(skill.name)", font: .monospaced(.body))
        let detail = UILabel(skill.description, font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel)
        let text = UIStackView(.vertical, spacing: 2, alignment: .leading, [name, detail])
        text.isUserInteractionEnabled = false
        control.addSubview(text, insets: .init(top: 8, leading: 16, bottom: 8, trailing: 16))
        control.on(.touchUpInside) { [weak self] in self?.pick(skill) }
        control.isAccessibilityElement = true
        control.accessibilityLabel = "/\(skill.name), \(skill.description)"
        control.accessibilityTraits = .button
        control.accessibilityIdentifier = "skill.suggestion.\(skill.name)"
        return control
    }
}

/// A hairline between rows (SwiftUI's `Divider`), inset from the leading edge.
final class ComposerDividerView: UIView {
    init(leading: CGFloat = 0) {
        super.init(frame: .zero)
        let line = UIView()
        line.backgroundColor = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: topAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor),
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leading),
            line.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: 1 / max(1, UITraitCollection.current.displayScale)),
        ])
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
