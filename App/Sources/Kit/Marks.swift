import UIKit

/// A white symbol on a colored rounded square, as iOS Settings draws its rows' icons. Scales with Dynamic Type.
enum SettingsIconRenderer {
    /// The icon as an image, `size` points at the default text size.
    static func image(symbol: String, tint: UIColor, size: CGFloat = 30, traits: UITraitCollection = .current) -> UIImage {
        let side = UIFontMetrics(forTextStyle: .body).scaledValue(for: size, compatibleWith: traits)
        let format = UIGraphicsImageRendererFormat(for: traits)
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            let rect = CGRect(x: 0, y: 0, width: side, height: side)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: side * 0.26)
            path.addClip()
            // The gradient SwiftUI's `Color.gradient` draws: the color, a little lighter at the top.
            let color = tint.resolvedColor(with: traits)
            let top = color.lighter(by: 0.12).cgColor
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top, color.cgColor] as CFArray, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: side), options: [])
            }
            let config = UIImage.SymbolConfiguration(pointSize: side * 0.53, weight: .semibold)
            if let symbol = UIImage(systemName: symbol, withConfiguration: config)?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                let fit = symbol.size
                symbol.draw(in: CGRect(x: (side - fit.width) / 2, y: (side - fit.height) / 2, width: fit.width, height: fit.height))
            }
        }
        return image.withRenderingMode(.alwaysOriginal)
    }
}

/// `SettingsIconRenderer`'s icon as a view, redrawn when the text size or appearance changes.
final class SettingsIconView: UIImageView {
    var symbol: String { didSet { render() } }
    var tint: UIColor { didSet { render() } }
    private let side: CGFloat

    init(symbol: String, tint: UIColor, size: CGFloat = 30) {
        self.symbol = symbol
        self.tint = tint
        side = size
        super.init(frame: .zero)
        contentMode = .center
        isAccessibilityElement = false
        hugging(.horizontal).hugging(.vertical)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) { (view: SettingsIconView, _) in view.render() }
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func render() {
        image = SettingsIconRenderer.image(symbol: symbol, tint: tint, size: side, traits: traitCollection)
    }
}

extension UIColor {
    func lighter(by amount: CGFloat) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return self }
        return UIColor(hue: h, saturation: max(0, s - amount * 0.5), brightness: min(1, b + amount), alpha: a)
    }
}

/// The Pi mark (`App/Icon/pi-logo-color.svg`), drawn as shapes so it stays sharp at any size: a 4×4 grid of cells, the
/// coral bar and hook, the blue stem, the yellow leg. The widget's SwiftUI `PiLogo` draws the same pieces.
final class PiLogoView: UIView {
    private static let pieces: [(cells: [(CGFloat, CGFloat)], color: UIColor)] = [
        ([(0, 0), (3, 0), (3, 2), (2, 2), (2, 1), (0, 1)], UIColor(red: 0xF0 / 255, green: 0x90 / 255, blue: 0x82 / 255, alpha: 1)),
        ([(0, 1), (1, 1), (1, 2), (2, 2), (2, 3), (1, 3), (1, 4), (0, 4)], UIColor(red: 0x4D / 255, green: 0x9A / 255, blue: 0xBF / 255, alpha: 1)),
        ([(3, 2), (4, 2), (4, 4), (3, 4)], UIColor(red: 0xF1 / 255, green: 0xBE / 255, blue: 0x58 / 255, alpha: 1)),
    ]
    private let side: CGFloat

    /// A square mark, `size` points on a side.
    init(size: CGFloat) {
        side = size
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityLabel = "Pi"
        self.size(width: size, height: size)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize { CGSize(width: side, height: side) }

    override func draw(_ rect: CGRect) {
        let length = min(bounds.width, bounds.height)
        let cell = length / 4
        let origin = CGPoint(x: (bounds.width - length) / 2, y: (bounds.height - length) / 2)
        for piece in Self.pieces {
            let path = UIBezierPath()
            for (index, point) in piece.cells.enumerated() {
                let p = CGPoint(x: origin.x + point.0 * cell, y: origin.y + point.1 * cell)
                if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.close()
            piece.color.setFill()
            path.fill()
        }
    }
}
