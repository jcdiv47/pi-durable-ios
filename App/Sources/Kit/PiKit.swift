import PiUI
import UIKit

// The app's UIKit building blocks: `PiDesign`'s type and motion for UIKit (its colors are `PiDesign.UIPalette`), the
// surface and chip looks, stacks, labels and haptics. Screens observe `ChatStore` by reading it in `updateProperties()`
// (UIKit tracks what a view or view controller reads there and calls it again when that changes).

// MARK: - Type

extension PiDesign {
    /// `Typeface` as UIFonts, scaled with Dynamic Type.
    enum UIType {
        /// A card's kicker: "REMINDERS", "CALENDAR". Set `kern` to `Typeface.kickerTracking`.
        static var kicker: UIFont { .preferredFont(forTextStyle: .caption1).withWeight(.bold) }
        static var label: UIFont { .preferredFont(forTextStyle: .subheadline) }
        static var code: UIFont { .monospaced(.callout) }
        static var codeSmall: UIFont { .monospaced(.caption1) }
        /// A table's cells: tabular numbers keep columns of figures aligned.
        static var cell: UIFont { .preferredFont(forTextStyle: .subheadline).monospacedDigits() }
    }

    /// `Motion` for UIKit: springs with the same feel.
    @MainActor
    enum UIMotion {
        /// Opening and closing a row or card (`Motion.disclose`, a snappy spring).
        static func disclose(_ animations: @escaping @MainActor @Sendable () -> Void, completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
            animate(duration: 0.25, bounce: 0.15, animations, completion: completion)
        }

        /// A state change inside a row: a status, a check (`Motion.state`, a smooth spring).
        static func state(_ animations: @escaping @MainActor @Sendable () -> Void, completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
            animate(duration: 0.2, bounce: 0, animations, completion: completion)
        }

        /// SwiftUI's `.snappy`: lists and the composer rearranging.
        static func snappy(_ animations: @escaping @MainActor @Sendable () -> Void, completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
            animate(duration: 0.3, bounce: 0.15, animations, completion: completion)
        }

        static func animate(duration: TimeInterval, bounce: CGFloat, _ animations: @escaping @MainActor @Sendable () -> Void, completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
            if UIAccessibility.isReduceMotionEnabled {
                UIView.animate(withDuration: 0.15, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: animations, completion: completion)
            } else {
                UIView.animate(springDuration: duration, bounce: bounce, initialSpringVelocity: 0, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction], animations: animations, completion: completion)
            }
        }
    }
}

extension UIFont {
    /// A text style's font, at a weight.
    static func preferred(_ style: TextStyle, weight: Weight = .regular) -> UIFont {
        preferredFont(forTextStyle: style).withWeight(weight)
    }

    /// A monospaced system font at a text style's size, scaled with Dynamic Type.
    static func monospaced(_ style: TextStyle, weight: Weight = .regular) -> UIFont {
        let size = UIFontDescriptor.preferredFontDescriptor(withTextStyle: style, compatibleWith: .init(preferredContentSizeCategory: .large)).pointSize
        return UIFontMetrics(forTextStyle: style).scaledFont(for: .monospacedSystemFont(ofSize: size, weight: weight))
    }

    func withWeight(_ weight: Weight) -> UIFont {
        guard weight != .regular else { return self }
        let descriptor = fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: descriptor, size: 0)
    }

    func monospacedDigits() -> UIFont {
        let descriptor = fontDescriptor.addingAttributes([
            .featureSettings: [[UIFontDescriptor.FeatureKey.type: kNumberSpacingType, UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector]],
        ])
        return UIFont(descriptor: descriptor, size: 0)
    }

    func italic() -> UIFont {
        fontDescriptor.withSymbolicTraits(fontDescriptor.symbolicTraits.union(.traitItalic)).map { UIFont(descriptor: $0, size: 0) } ?? self
    }

    func bold() -> UIFont {
        fontDescriptor.withSymbolicTraits(fontDescriptor.symbolicTraits.union(.traitBold)).map { UIFont(descriptor: $0, size: 0) } ?? self
    }
}

// MARK: - Surfaces and chips

/// A content surface (`piSurface` in SwiftUI): fill, hairline, and for `.raised` a soft shadow (none in dark mode).
/// Put content in it with `contentView`'s constraints, or use it as a background.
class PiSurfaceView: UIView {
    var elevation: PiDesign.Elevation { didSet { applyLook() } }
    var radius: CGFloat { didSet { applyLook() } }
    /// Replaces the elevation's fill.
    var fill: UIColor? { didSet { applyLook() } }

    init(elevation: PiDesign.Elevation = .card, radius: CGFloat = PiDesign.Radius.card, fill: UIColor? = nil) {
        self.elevation = elevation
        self.radius = radius
        self.fill = fill
        super.init(frame: .zero)
        layer.borderWidth = 1
        layer.cornerCurve = .continuous
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PiSurfaceView, _) in view.applyLook() }
        applyLook()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func applyLook() {
        layer.cornerRadius = radius
        backgroundColor = fill ?? (elevation == .raised ? PiDesign.UIPalette.raised : PiDesign.UIPalette.surface)
        layer.borderColor = PiDesign.UIPalette.hairline.resolvedColor(with: traitCollection).cgColor
        let light = traitCollection.userInterfaceStyle != .dark
        switch elevation {
        case .flat: layer.shadowOpacity = 0
        case .card: layer.shadowOpacity = light ? 0.04 : 0; layer.shadowRadius = 3; layer.shadowOffset = CGSize(width: 0, height: 1)
        case .raised: layer.shadowOpacity = light ? 0.08 : 0; layer.shadowRadius = 10; layer.shadowOffset = CGSize(width: 0, height: 4)
        }
        layer.shadowColor = UIColor.black.cgColor
    }
}

/// A quiet capsule control (`piChip` in SwiftUI): the "Worked" and "Thought" rows, the run's status, tool chips. Holds
/// one content view with the chip's padding.
class PiChipView: UIView {
    var tint: UIColor? { didSet { applyLook() } }
    let content: UIView

    init(content: UIView, tint: UIColor? = nil, insets: NSDirectionalEdgeInsets = .init(top: 7, leading: 12, bottom: 7, trailing: 12)) {
        self.content = content
        self.tint = tint
        super.init(frame: .zero)
        layer.borderWidth = 1
        layer.cornerCurve = .continuous
        addSubview(content, insets: insets)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PiChipView, _) in view.applyLook() }
        applyLook()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }

    private func applyLook() {
        backgroundColor = tint?.withAlphaComponent(0.14) ?? PiDesign.UIPalette.sunken
        layer.borderColor = (tint?.withAlphaComponent(0.25) ?? PiDesign.UIPalette.hairline).resolvedColor(with: traitCollection).cgColor
    }
}

// MARK: - Layout helpers

extension UIView {
    /// Adds `view` pinned to the edges, inset.
    @discardableResult
    func addSubview(_ view: UIView, insets: NSDirectionalEdgeInsets, priority: UILayoutPriority = .required) -> [NSLayoutConstraint] {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        let constraints = [
            view.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.leading),
            trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: insets.trailing),
            bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: insets.bottom),
        ]
        constraints.forEach { $0.priority = priority }
        NSLayoutConstraint.activate(constraints)
        return constraints
    }

    /// Adds `view` filling this one.
    @discardableResult
    func addFilling(_ view: UIView) -> [NSLayoutConstraint] { addSubview(view, insets: .zero) }

    /// Adds `view` to a layout guide's edges.
    func addSubview(_ view: UIView, pinnedTo guide: UILayoutGuide, insets: NSDirectionalEdgeInsets = .zero) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: guide.topAnchor, constant: insets.top),
            view.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: insets.leading),
            guide.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: insets.trailing),
            guide.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: insets.bottom),
        ])
    }

    /// Fixed width and/or height.
    @discardableResult
    func size(width: CGFloat? = nil, height: CGFloat? = nil, priority: UILayoutPriority = .required) -> Self {
        translatesAutoresizingMaskIntoConstraints = false
        if let width { let c = widthAnchor.constraint(equalToConstant: width); c.priority = priority; c.isActive = true }
        if let height { let c = heightAnchor.constraint(equalToConstant: height); c.priority = priority; c.isActive = true }
        return self
    }

    /// Hugs its content and resists squeezing, on an axis.
    @discardableResult
    func hugging(_ axis: NSLayoutConstraint.Axis = .horizontal, _ priority: UILayoutPriority = .required) -> Self {
        setContentHuggingPriority(priority, for: axis)
        setContentCompressionResistancePriority(priority, for: axis)
        return self
    }

    /// The nearest view controller up the responder chain: where a view presents sheets and menus from.
    var owningViewController: UIViewController? {
        var responder: UIResponder? = next
        while let current = responder {
            if let controller = current as? UIViewController { return controller }
            responder = current.next
        }
        return nil
    }
}

extension UIStackView {
    convenience init(_ axis: NSLayoutConstraint.Axis, spacing: CGFloat = 0, alignment: Alignment = .fill, distribution: Distribution = .fill,
                     _ views: [UIView] = []) {
        self.init(arrangedSubviews: views)
        self.axis = axis
        self.spacing = spacing
        self.alignment = alignment
        self.distribution = distribution
    }

    /// Replaces the arranged subviews.
    func setArranged(_ views: [UIView]) {
        for view in arrangedSubviews where !views.contains(view) { view.removeFromSuperview() }
        for (index, view) in views.enumerated() {
            if index < arrangedSubviews.count, arrangedSubviews[index] === view { continue }
            insertArrangedSubview(view, at: index)
        }
    }
}

/// A flexible gap in a stack (`Spacer` in SwiftUI).
final class SpacerView: UIView {
    init(minLength: CGFloat = 0, axis: NSLayoutConstraint.Axis = .horizontal) {
        super.init(frame: .zero)
        setContentHuggingPriority(.init(1), for: .horizontal)
        setContentHuggingPriority(.init(1), for: .vertical)
        setContentCompressionResistancePriority(.init(1), for: .horizontal)
        setContentCompressionResistancePriority(.init(1), for: .vertical)
        if minLength > 0 {
            translatesAutoresizingMaskIntoConstraints = false
            (axis == .horizontal ? widthAnchor : heightAnchor).constraint(greaterThanOrEqualToConstant: minLength).isActive = true
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

// MARK: - Labels and images

extension UILabel {
    convenience init(_ text: String? = nil, font: UIFont = .preferredFont(forTextStyle: .body), color: UIColor = .label, lines: Int = 1,
                     alignment: NSTextAlignment = .natural) {
        self.init(frame: .zero)
        self.text = text
        self.font = font
        textColor = color
        numberOfLines = lines
        textAlignment = alignment
        adjustsFontForContentSizeCategory = true
    }
}

extension UIImageView {
    /// An SF Symbol at a text style's size (`Image(systemName:)` with a `.font`).
    convenience init(symbol: String, style: UIFont.TextStyle = .body, weight: UIImage.SymbolWeight = .regular, scale: UIImage.SymbolScale = .default,
                     color: UIColor? = nil) {
        self.init(image: UIImage(systemName: symbol))
        preferredSymbolConfiguration = .init(textStyle: style, scale: scale).applying(UIImage.SymbolConfiguration(weight: weight))
        if let color { tintColor = color }
        contentMode = .center
        adjustsImageSizeForAccessibilityContentSizeCategory = true
        hugging(.horizontal).hugging(.vertical)
    }

    /// An SF Symbol at a point size.
    convenience init(symbol: String, pointSize: CGFloat, weight: UIImage.SymbolWeight = .regular, color: UIColor? = nil) {
        self.init(image: UIImage(systemName: symbol))
        preferredSymbolConfiguration = .init(pointSize: pointSize, weight: weight)
        if let color { tintColor = color }
        contentMode = .center
        hugging(.horizontal).hugging(.vertical)
    }
}

/// A symbol and a title side by side (SwiftUI's `Label`).
final class IconLabel: UIView {
    let imageView: UIImageView
    let label: UILabel

    init(_ title: String, symbol: String, font: UIFont = .preferredFont(forTextStyle: .body), color: UIColor = .label, iconColor: UIColor? = nil,
         spacing: CGFloat = 6, lines: Int = 1) {
        imageView = UIImageView(image: UIImage(systemName: symbol))
        imageView.preferredSymbolConfiguration = .init(font: font)
        imageView.tintColor = iconColor ?? color
        imageView.contentMode = .center
        imageView.hugging(.horizontal)
        label = UILabel(title, font: font, color: color, lines: lines)
        super.init(frame: .zero)
        let stack = UIStackView(.horizontal, spacing: spacing, alignment: .firstBaseline, [imageView, label])
        addFilling(stack)
        isAccessibilityElement = true
        accessibilityLabel = title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ title: String, symbol: String? = nil) {
        label.text = title
        accessibilityLabel = title
        if let symbol { imageView.image = UIImage(systemName: symbol) }
    }
}

/// Read-only text that can be selected and copied (`.textSelection(.enabled)`).
final class SelectableLabel: UITextView {
    init(font: UIFont = .preferredFont(forTextStyle: .body), color: UIColor = .label) {
        super.init(frame: .zero, textContainer: nil)
        self.font = font
        textColor = color
        isEditable = false
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        adjustsFontForContentSizeCategory = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

// MARK: - Buttons

extension UIButton {
    /// A borderless button: a symbol, a title or both, in `color`.
    static func plain(_ title: String? = nil, symbol: String? = nil, font: UIFont? = nil, color: UIColor? = nil,
                      action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.title = title
        if let symbol { config.image = UIImage(systemName: symbol) }
        config.imagePadding = 6
        config.contentInsets = .zero
        if let font {
            config.titleTextAttributesTransformer = .init { var a = $0; a.font = font; return a }
            config.preferredSymbolConfigurationForImage = .init(font: font)
        }
        if let color { config.baseForegroundColor = color }
        return UIButton(configuration: config, primaryAction: UIAction { _ in action() })
    }

    /// A Liquid Glass button (`.buttonStyle(.glass)` / `.glassProminent`).
    static func glass(_ title: String? = nil, symbol: String? = nil, prominent: Bool = false, tint: UIColor? = nil,
                      size: UIButton.Configuration.Size = .medium, action: @escaping () -> Void) -> UIButton {
        var config: UIButton.Configuration = prominent ? .prominentGlass() : .glass()
        config.title = title
        if let symbol { config.image = UIImage(systemName: symbol) }
        config.imagePadding = 6
        config.buttonSize = size
        if let tint { config.baseBackgroundColor = tint }
        let button = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        if let tint, prominent { button.tintColor = tint }
        return button
    }
}

extension UIControl {
    /// Runs `action` on `event`.
    func on(_ event: UIControl.Event, _ action: @escaping () -> Void) {
        addAction(UIAction { _ in action() }, for: event)
    }
}

// MARK: - Haptics

@MainActor
enum Haptics {
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    static func selection() { UISelectionFeedbackGenerator().selectionChanged() }
}

// MARK: - Ticking

/// Calls `tick` every `interval` while alive and on screen (SwiftUI's `TimelineView(.periodic)`). Keep a strong
/// reference; it stops when released.
@MainActor
final class Ticker {
    nonisolated(unsafe) private var timer: Timer?

    init(every interval: TimeInterval = 1, _ tick: @escaping @MainActor () -> Void) {
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { tick() }
        }
        timer?.tolerance = interval * 0.1
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    deinit { timer?.invalidate() }
}

// MARK: - Alerts

extension UIViewController {
    /// A one-button alert.
    func showAlert(_ title: String, message: String? = nil, button: String = "OK", dismissed: (() -> Void)? = nil) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: button, style: .default) { _ in dismissed?() })
        present(alert, animated: true)
    }

    /// An alert with a text field (rename, add a value); `save` gets the text.
    func promptForText(_ title: String, message: String? = nil, text: String = "", placeholder: String? = nil, save: String = "Save",
                       saved: @escaping (String) -> Void) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = text
            field.placeholder = placeholder
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: save, style: .default) { [weak alert] _ in saved(alert?.textFields?.first?.text ?? "") })
        present(alert, animated: true)
    }

    /// The controller that presents over this one: the top of what this presents.
    var topPresented: UIViewController {
        var top: UIViewController = self
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}
