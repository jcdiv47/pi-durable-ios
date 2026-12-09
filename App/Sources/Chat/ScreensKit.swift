import PiUI
import UIKit

// What the conversation list and the screens off it share: empty states, a scrolling column of content, a disclosure
// row, the appearance picker the surface screens use, and the Pi mark as an image.

extension UIContentUnavailableConfiguration {
    /// `ContentUnavailableView`: an image, a title, a description and an optional prominent glass button.
    @MainActor
    static func pi(_ text: String, symbol: String? = nil, image: UIImage? = nil, secondary: String? = nil, button: String? = nil,
                   buttonSymbol: String? = nil, action: (@MainActor () -> Void)? = nil) -> UIContentUnavailableConfiguration {
        var config = UIContentUnavailableConfiguration.empty()
        config.image = image ?? symbol.flatMap { UIImage(systemName: $0) }
        config.text = text
        config.secondaryText = secondary
        if let button, let action {
            var glass = UIButton.Configuration.prominentGlass()
            glass.title = button
            glass.image = buttonSymbol.flatMap { UIImage(systemName: $0) }
            glass.imagePadding = 6
            config.button = glass
            config.buttonProperties.primaryAction = UIAction { _ in action() }
        }
        return config
    }
}

extension PiLogoView {
    /// The mark as an image, for places that take one (an empty state).
    static func image(size: CGFloat) -> UIImage {
        let view = PiLogoView(size: size)
        view.frame = CGRect(x: 0, y: 0, width: size, height: size)
        return UIGraphicsImageRenderer(size: view.bounds.size).image { _ in view.draw(view.bounds) }.withRenderingMode(.alwaysOriginal)
    }
}

/// A screen of content in a padded column that scrolls (SwiftUI's `ScrollView { VStack { … }.padding() }`).
class ScrollStackViewController: UIViewController {
    let scrollView = UIScrollView()
    let stack = UIStackView(.vertical, spacing: 16)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        scrollView.alwaysBounceVertical = true
        view.addFilling(scrollView)
        let insets = NSDirectionalEdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
        scrollView.addSubview(stack, pinnedTo: scrollView.contentLayoutGuide, insets: insets)
        stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -32).isActive = true
    }
}

/// A title that shows and hides what's under it (`DisclosureGroup`).
final class DisclosureView: UIView {
    private let chevron = UIImageView(symbol: "chevron.right", style: .footnote, weight: .semibold, color: .tintColor)
    private let content: UIView
    private let button = UIButton()
    private var expanded = false

    init(title: String, content: UIView) {
        self.content = content
        super.init(frame: .zero)
        let label = UILabel(title, color: .label, lines: 0)
        let header = UIStackView(.horizontal, spacing: 8, alignment: .center, [label, SpacerView(), chevron])
        button.addAction(UIAction { [weak self] _ in self?.toggle() }, for: .primaryActionTriggered)
        button.accessibilityLabel = title
        header.addSubview(button, insets: .zero)
        content.isHidden = true
        content.alpha = 0
        let stack = UIStackView(.vertical, spacing: 8, [header, content])
        addFilling(stack)
        button.accessibilityValue = "Collapsed"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func toggle() {
        expanded.toggle()
        Haptics.selection()
        let expanded = expanded
        PiDesign.UIMotion.disclose { [self] in
            content.isHidden = !expanded
            content.alpha = expanded ? 1 : 0
            chevron.transform = expanded ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
            superview?.layoutIfNeeded()
        }
        button.accessibilityValue = expanded ? "Expanded" : "Collapsed"
    }
}

/// Light, dark or tinted: how the surface screens draw a spec (`Picker` with `.segmented`).
final class AppearancePicker: UISegmentedControl {
    init(selected: SurfaceAppearance, changed: @escaping @MainActor (SurfaceAppearance) -> Void) {
        super.init(frame: .zero)
        for (index, appearance) in SurfaceAppearance.allCases.enumerated() {
            insertSegment(withTitle: appearance.rawValue.capitalized, at: index, animated: false)
        }
        selectedSegmentIndex = SurfaceAppearance.allCases.firstIndex(of: selected) ?? 0
        accessibilityLabel = "Appearance"
        on(.valueChanged) { [weak self] in
            guard let self, let appearance = SurfaceAppearance.allCases[safe: self.selectedSegmentIndex] else { return }
            changed(appearance)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// Monospaced text that can be selected: a spec's or a sample's JSON.
@MainActor
func codeText(_ text: String) -> SelectableLabel {
    let label = SelectableLabel(font: .monospaced(.caption1))
    label.text = text
    return label
}
