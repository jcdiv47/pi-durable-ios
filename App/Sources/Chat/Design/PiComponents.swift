import PiUI
import UIKit

// The chat's shared pieces, drawn with `PiDesign`'s tokens: a shimmering status label, a tool call's status, tool chips,
// context cards for what a run read, unified diffs, and tables. Settings › Widgets › Chat Components shows each one.

// MARK: - Shimmer

/// A label with a light sweeping across it while something is under way ("Thinking", "Working 8s"). Plain text when
/// inactive or with Reduce Motion on.
final class ShimmerLabel: UIView {
    var text: String { didSet { if text != oldValue { render() } } }
    var active: Bool { didSet { if active != oldValue { render() } } }
    var font: UIFont = PiDesign.UIType.label { didSet { render() } }
    /// The text's color; the sweep passes over it in the primary color.
    var textColor: UIColor = .secondaryLabel { didSet { render() } }
    var numberOfLines = 1 { didSet { render() } }

    private let base = UILabel()
    private let highlight = UILabel()
    private let sweep = CAGradientLayer()
    private var sweptWidth: CGFloat = 0
    private static let period: CFTimeInterval = 1.8

    init(text: String = "", active: Bool = true) {
        self.text = text
        self.active = active
        super.init(frame: .zero)
        for label in [base, highlight] {
            label.adjustsFontForContentSizeCategory = true
            addFilling(label)
        }
        highlight.textColor = .label
        highlight.isAccessibilityElement = false
        sweep.startPoint = CGPoint(x: 0, y: 0.5)
        sweep.endPoint = CGPoint(x: 1, y: 0.5)
        sweep.colors = [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.85).cgColor, UIColor.clear.cgColor]
        highlight.layer.mask = sweep
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        for name in [UIAccessibility.reduceMotionStatusDidChangeNotification, UIApplication.willEnterForegroundNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(restart), name: name, object: nil)
        }
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var sweeping: Bool { active && !UIAccessibility.isReduceMotionEnabled }

    private func render() {
        for label in [base, highlight] {
            label.text = text
            label.font = font
            label.numberOfLines = numberOfLines
        }
        base.textColor = textColor
        highlight.isHidden = !sweeping
        accessibilityLabel = text
        restart()
    }

    @objc private func restart() {
        sweep.removeAllAnimations()
        highlight.isHidden = !sweeping
        setNeedsLayout()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { restart() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = max(bounds.width, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sweep.bounds = CGRect(x: 0, y: 0, width: width * 0.5, height: bounds.height)
        sweep.position = CGPoint(x: -width * 0.25, y: bounds.height / 2)
        CATransaction.commit()
        guard sweeping, window != nil, sweep.animation(forKey: "sweep") == nil || sweptWidth != width else { return }
        sweptWidth = width
        // From just off the leading edge to just off the trailing one, every 1.8 seconds; every shimmer in step.
        let animation = CABasicAnimation(keyPath: "position.x")
        animation.fromValue = -width * 0.25
        animation.toValue = width * 1.25
        animation.duration = Self.period
        animation.repeatCount = .infinity
        animation.timeOffset = Date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.period)
        sweep.add(animation, forKey: "sweep")
    }
}

// MARK: - Tool status

/// Where a tool call is: the same words and colors on its chip, its card and its row.
enum ToolStatus: Hashable, CaseIterable {
    case pending, running, waiting, done, failed, declined

    init(result: DisplayItem?, waiting: Bool, live: LiveTool?) {
        if let result {
            self = result.isDeclined ? .declined : result.isError == true ? .failed : .done
        } else if waiting {
            self = .waiting
        } else if live?.status == "running" {
            self = .running
        } else {
            self = .pending
        }
    }

    var label: String {
        switch self {
        case .pending: "Pending"
        case .running: "Running"
        case .waiting: "Waiting for approval"
        case .done: "Done"
        case .failed: "Failed"
        case .declined: "Declined"
        }
    }

    var symbol: String {
        switch self {
        case .pending: "clock"
        case .running: "circle.dotted"
        case .waiting: "hand.raised.fill"
        case .done: "checkmark.circle.fill"
        case .failed: "xmark.octagon.fill"
        case .declined: "hand.raised.slash.fill"
        }
    }

    var tint: UIColor {
        switch self {
        case .pending, .declined: .secondaryLabel
        case .running: PiDesign.UIPalette.accent
        case .waiting: PiDesign.UIPalette.warning
        case .done: PiDesign.UIPalette.success
        case .failed: PiDesign.UIPalette.danger
        }
    }

    var finished: Bool { self == .done || self == .failed || self == .declined }
}

/// A tool call status's symbol, or a small spinner while running. 18 points square.
final class ToolStatusIconView: UIView {
    var status: ToolStatus { didSet { if status != oldValue { render(animated: true) } } }
    private let imageView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)

    /// `style` is the symbol's text style; `scale` shrinks the drawing inside the 18 points (a chip's is 0.85).
    init(status: ToolStatus, style: UIFont.TextStyle = .body, scale: CGFloat = 1) {
        self.status = status
        super.init(frame: .zero)
        size(width: 18, height: 18)
        imageView.preferredSymbolConfiguration = .init(textStyle: style)
        imageView.contentMode = .center
        imageView.transform = CGAffineTransform(scaleX: scale, y: scale)
        // A mini `ProgressView`.
        spinner.transform = CGAffineTransform(scaleX: 0.6 * scale, y: 0.6 * scale)
        spinner.hidesWhenStopped = true
        for view in [imageView, spinner] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([view.centerXAnchor.constraint(equalTo: centerXAnchor), view.centerYAnchor.constraint(equalTo: centerYAnchor)])
        }
        isAccessibilityElement = true
        render(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func render(animated: Bool) {
        accessibilityLabel = status.label
        if status == .running {
            imageView.isHidden = true
            spinner.startAnimating()
            return
        }
        spinner.stopAnimating()
        imageView.isHidden = false
        imageView.tintColor = status.tint
        guard let image = UIImage(systemName: status.symbol) else { return }
        if animated, imageView.image != nil {
            imageView.setSymbolImage(image, contentTransition: .replace)
        } else {
            imageView.image = image
        }
    }
}

// MARK: - Tool chips

/// One tool call as a compact chip: what kind of tool, its name, and its status. A running stretch of work shows these
/// in a row, so the steps can be followed without opening it.
private final class ToolChipView: UIView {
    private(set) var status: ToolStatus
    private let name: String
    private let statusIcon: ToolStatusIconView

    init(name: String, status: ToolStatus) {
        self.name = name
        self.status = status
        statusIcon = ToolStatusIconView(status: status, style: .caption2, scale: 0.85)
        super.init(frame: .zero)
        let title = ToolTitles.title(for: name)
        let icon = UIImageView(symbol: title.symbol, style: .caption2, weight: .semibold, color: title.tint)
        let label = UILabel(name, font: PiDesign.UIType.codeSmall)
        let stack = UIStackView(.horizontal, spacing: 6, alignment: .center, [icon, label, statusIcon])
        addSubview(stack, insets: .init(top: 4, leading: 9, bottom: 4, trailing: 5))
        backgroundColor = PiDesign.UIPalette.sunken
        layer.cornerRadius = PiDesign.Radius.chip
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        isAccessibilityElement = true
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: ToolChipView, _) in view.applyBorder() }
        set(status)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ status: ToolStatus) {
        self.status = status
        statusIcon.status = status
        accessibilityLabel = "\(name), \(status.label)"
        PiDesign.UIMotion.state { self.applyBorder() }
    }

    private func applyBorder() {
        let color = status == .failed ? PiDesign.UIPalette.danger.withAlphaComponent(0.4) : PiDesign.UIPalette.hairline
        layer.borderColor = color.resolvedColor(with: traitCollection).cgColor
    }
}

/// A running stretch of work's tool calls as a row of chips that scrolls sideways. Identifier `work.chips`.
final class ToolChipsView: UIView {
    private let strip = HorizontalStripView(spacing: 6)
    private var chips: [String: ToolChipView] = [:]

    init() {
        super.init(frame: .zero)
        addFilling(strip)
        accessibilityIdentifier = "work.chips"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ chips: [(id: String, name: String, status: ToolStatus)]) {
        var views: [UIView] = []
        var added: [UIView] = []
        var kept: [String: ToolChipView] = [:]
        for chip in chips {
            if let view = self.chips[chip.id] {
                if view.status != chip.status { view.set(chip.status) }
                kept[chip.id] = view
                views.append(view)
            } else {
                let view = ToolChipView(name: chip.name, status: chip.status)
                kept[chip.id] = view
                views.append(view)
                added.append(view)
            }
        }
        self.chips = kept
        strip.stack.setArranged(views)
        guard !added.isEmpty, window != nil else { return }
        // New chips scale up and fade in.
        for view in added {
            view.alpha = 0
            view.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        }
        PiDesign.UIMotion.state {
            for view in added {
                view.alpha = 1
                view.transform = .identity
            }
        }
    }
}

// MARK: - Context cards

/// Something a run read to answer: a skill's instructions or file, a web page. Shown under its work row, so what the
/// answer drew on is visible without opening the steps.
struct ContextSource: Hashable, Identifiable {
    let id: String
    let kind: String
    let title: String
    let subtitle: String?
    let symbol: String
    let tint: UIColor
    let url: URL?

    /// The source a finished call read, if it is one the chat names.
    init?(call: ToolCallItem, result: DisplayItem?) {
        guard let result, result.isError != true else { return nil }
        let args = (try? JSONSerialization.jsonObject(with: Data(call.arguments.utf8))) as? [String: Any] ?? [:]
        switch call.name {
        case "skill_read":
            guard let name = args["name"] as? String else { return nil }
            self.init(id: "skill:\(name)", kind: "Skill", title: name, subtitle: "Instructions", symbol: "book.closed.fill", tint: .systemIndigo, url: nil)
        case "skill_file":
            guard let name = args["name"] as? String, let path = args["path"] as? String else { return nil }
            self.init(id: "skill:\(name)/\(path)", kind: "Skill file", title: (path as NSString).lastPathComponent, subtitle: name, symbol: "doc.text.fill", tint: .systemIndigo, url: nil)
        case "web_fetch":
            guard let text = args["url"] as? String, let url = URL(string: text), let host = url.host() else { return nil }
            let path = url.path()
            self.init(
                id: "web:\(text)",
                kind: "Web page",
                title: host.hasPrefix("www.") ? String(host.dropFirst(4)) : host,
                subtitle: path.isEmpty || path == "/" ? nil : path,
                symbol: "globe",
                tint: .systemTeal,
                url: url
            )
        default:
            return nil
        }
    }

    init(id: String, kind: String, title: String, subtitle: String?, symbol: String, tint: UIColor, url: URL?) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.tint = tint
        self.url = url
    }

    /// The sources of a stretch of calls, in order, each once.
    static func sources(_ calls: [ToolCallItem], results: [String: DisplayItem]) -> [ContextSource] {
        var seen: Set<String> = []
        return calls.compactMap { ContextSource(call: $0, result: results[$0.id]) }.filter { seen.insert($0.id).inserted }
    }
}

/// What a run read to answer (skills, web pages), as small cards in a row that scrolls sideways; a web page's opens its
/// link. Identifier `work.context`.
final class ContextCardsView: UIView {
    private let strip = HorizontalStripView(spacing: 8)
    private var sources: [ContextSource]?

    init() {
        super.init(frame: .zero)
        addFilling(strip)
        accessibilityIdentifier = "work.context"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ sources: [ContextSource]) {
        guard sources != self.sources else { return }
        self.sources = sources
        strip.stack.setArranged(sources.map(Self.card))
    }

    private static func card(_ source: ContextSource) -> UIView {
        let icon = UIImageView(symbol: source.symbol, style: .footnote, weight: .semibold, color: source.tint)
        let iconBox = UIView()
        iconBox.backgroundColor = source.tint.withAlphaComponent(0.14)
        iconBox.layer.cornerRadius = PiDesign.Radius.chip
        iconBox.layer.cornerCurve = .continuous
        iconBox.size(width: 28, height: 28)
        icon.translatesAutoresizingMaskIntoConstraints = false
        iconBox.addSubview(icon)
        NSLayoutConstraint.activate([icon.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor), icon.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor)])
        let title = UILabel(source.title, font: .preferred(.footnote, weight: .semibold))
        let subtitle = UILabel(source.subtitle ?? source.kind, font: .preferredFont(forTextStyle: .caption2), color: .secondaryLabel)
        let text = UIStackView(.vertical, spacing: 1, alignment: .leading, [title, subtitle])
        let row = UIStackView(.horizontal, spacing: 10, alignment: .center, [iconBox, text])
        row.widthAnchor.constraint(lessThanOrEqualToConstant: 200).isActive = true
        let card = PiSurfaceView(elevation: .flat, radius: PiDesign.Radius.control)
        card.addSubview(row, insets: .init(top: 6, leading: 6, bottom: 6, trailing: 12))
        card.isUserInteractionEnabled = false
        let label = "\(source.kind): \(source.title)"
        guard let url = source.url else {
            card.isAccessibilityElement = true
            card.accessibilityLabel = label
            return card
        }
        let button = TapRowControl(content: card) { ChatRouter.openLink(url) }
        button.accessibilityLabel = label
        button.accessibilityTraits = [.button, .link]
        return button
    }
}

// MARK: - Diff

/// A unified diff's lines, parsed: the model `DiffBlockView` draws.
enum UnifiedDiff {
    struct Line: Hashable {
        enum Kind { case header, hunk, added, removed, context }
        let kind: Kind
        let text: String
        let old: Int?
        let new: Int?
    }

    /// Whether a tool's output or a code block reads as a unified diff.
    static func looksLikeDiff(_ text: String) -> Bool {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(400)
        guard lines.contains(where: { $0.hasPrefix("@@ ") }) else { return false }
        return lines.contains { ($0.hasPrefix("+") && !$0.hasPrefix("+++")) || ($0.hasPrefix("-") && !$0.hasPrefix("---")) }
    }

    static func parse(_ text: String) -> [Line] {
        var old = 0
        var new = 0
        var inHunk = false
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { substring in
            let line = String(substring)
            if line.hasPrefix("@@") {
                // @@ -12,7 +12,9 @@
                let parts = line.split(separator: " ")
                if parts.count > 2 {
                    old = Int(parts[1].dropFirst().split(separator: ",").first ?? "") ?? 0
                    new = Int(parts[2].dropFirst().split(separator: ",").first ?? "") ?? 0
                }
                inHunk = true
                return Line(kind: .hunk, text: line, old: nil, new: nil)
            }
            if !inHunk || line.hasPrefix("diff ") || line.hasPrefix("index ") || line.hasPrefix("+++ ") || line.hasPrefix("--- ") {
                if line.hasPrefix("diff ") { inHunk = false }
                return Line(kind: .header, text: line, old: nil, new: nil)
            }
            if line.hasPrefix("+") {
                defer { new += 1 }
                return Line(kind: .added, text: line, old: nil, new: new)
            }
            if line.hasPrefix("-") {
                defer { old += 1 }
                return Line(kind: .removed, text: line, old: old, new: nil)
            }
            if line.hasPrefix("\\") { return Line(kind: .header, text: line, old: nil, new: nil) }
            defer {
                old += 1
                new += 1
            }
            return Line(kind: .context, text: line, old: old, new: new)
        }
    }
}

/// A unified diff, line by line: added and removed lines washed green and red, hunk headers in the accent, and the old
/// and new line numbers in a gutter. Scrolls sideways; its text is selectable. Identifier `diff`.
final class DiffBlockView: PiSurfaceView {
    private(set) var lines: [UnifiedDiff.Line] = []
    private let addedLabel = UILabel()
    private let removedLabel = UILabel()
    private let kindLabel = UILabel("diff", color: .secondaryLabel)
    private let body = SidewaysTextView(insets: UIEdgeInsets(top: 6, left: 70, bottom: 6, right: 12))
    private static let gutter: CGFloat = 30

    init(_ text: String) {
        super.init(elevation: .flat, radius: PiDesign.Radius.control)
        clipsToBounds = true
        addedLabel.textColor = PiDesign.UIPalette.success
        removedLabel.textColor = PiDesign.UIPalette.danger
        let header = UIStackView(.horizontal, spacing: 8, alignment: .firstBaseline, [kindLabel, SpacerView(), addedLabel, removedLabel])
        let bar = SunkenBarView(content: header)
        addFilling(UIStackView(.vertical, [bar, HairlineView(), body]))
        accessibilityIdentifier = "diff"
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: DiffBlockView, _) in view.render() }
        set(text)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ text: String) {
        lines = UnifiedDiff.parse(text)
        render()
    }

    private func render() {
        let font = PiDesign.UIType.codeSmall
        let headerFont = font.withWeight(.semibold)
        kindLabel.font = font
        addedLabel.font = headerFont
        removedLabel.font = headerFont
        addedLabel.text = "+\(lines.filter { $0.kind == .added }.count)"
        removedLabel.text = "−\(lines.filter { $0.kind == .removed }.count)"
        // Every line the same height, so the washes and the gutter line up with the text view's lines.
        let rowHeight = ceil(font.lineHeight) + 2
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = rowHeight
        paragraph.maximumLineHeight = rowHeight
        paragraph.lineBreakMode = .byClipping
        let text = NSMutableAttributedString()
        for (index, line) in lines.enumerated() {
            let color: UIColor = switch line.kind {
            case .header: .secondaryLabel
            case .hunk: PiDesign.UIPalette.accent
            case .added, .removed, .context: .label
            }
            let string = (line.text.isEmpty ? " " : line.text) + (index < lines.count - 1 ? "\n" : "")
            text.append(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]))
        }
        body.attributedText = text
        let lines = lines
        body.drawBehind = { rect in
            let numbers = NSMutableParagraphStyle()
            numbers.alignment = .right
            numbers.minimumLineHeight = rowHeight
            numbers.maximumLineHeight = rowHeight
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.tertiaryLabel, .paragraphStyle: numbers]
            for (index, line) in lines.enumerated() {
                let y = 6 + CGFloat(index) * rowHeight
                guard y < rect.maxY, y + rowHeight > rect.minY else { continue }
                if line.kind == .added || line.kind == .removed {
                    (line.kind == .added ? PiDesign.UIPalette.added : PiDesign.UIPalette.removed).setFill()
                    UIRectFill(CGRect(x: rect.minX, y: y, width: rect.width, height: rowHeight))
                }
                if let old = line.old {
                    NSAttributedString(string: String(old), attributes: attributes).draw(in: CGRect(x: 0, y: y, width: Self.gutter, height: rowHeight))
                }
                if let new = line.new {
                    NSAttributedString(string: String(new), attributes: attributes).draw(in: CGRect(x: Self.gutter, y: y, width: Self.gutter, height: rowHeight))
                }
            }
        }
    }
}

// MARK: - Tables

/// Rows and columns: a header on a sunken band, hairlines between rows, tabular numbers, scrolling sideways when wide.
/// Markdown tables and JSON records (`RecordsTableView`) both draw with it. A cell's link opens on a tap.
final class PiTableView: PiSurfaceView {
    private let scroll = UIScrollView()
    private let grid: TableGridView

    init(header: [AttributedString], rows: [[AttributedString]], alignments: [NSTextAlignment] = []) {
        grid = TableGridView(header: header, rows: rows, alignments: alignments)
        super.init(elevation: .flat, radius: PiDesign.Radius.control)
        clipsToBounds = true
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceVertical = false
        scroll.addSubview(grid)
        addFilling(scroll)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: PiTableView, _) in
            view.grid.restyle()
            view.invalidateIntrinsicContentSize()
            view.setNeedsLayout()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: grid.measured.height) }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A table that fits fills its card (the band and lines reach the edge); a wider one scrolls sideways.
        let size = CGSize(width: max(grid.measured.width, bounds.width), height: grid.measured.height)
        grid.frame = CGRect(origin: .zero, size: size)
        scroll.contentSize = size
    }
}

/// `PiTableView`'s grid, laid out by hand: columns as wide as their widest cell, 18 points apart.
private final class TableGridView: UIView {
    private let header: [UILabel]
    private let rows: [[UILabel]]
    private let headerText: [AttributedString]
    private let rowText: [[AttributedString]]
    private let alignments: [NSTextAlignment]
    private let band = UIView()
    private var lines: [UIView] = []
    private(set) var measured = CGSize.zero
    private var columnWidths: [CGFloat] = []
    private var rowHeights: [CGFloat] = []
    private static let padding: CGFloat = 12
    private static let spacing: CGFloat = 18

    init(header: [AttributedString], rows: [[AttributedString]], alignments: [NSTextAlignment]) {
        headerText = header
        rowText = rows
        self.alignments = alignments
        self.header = header.map { _ in UILabel() }
        self.rows = rows.map { $0.map { _ in UILabel() } }
        super.init(frame: .zero)
        band.backgroundColor = PiDesign.UIPalette.sunken
        addSubview(band)
        for _ in rows {
            let line = UIView()
            line.backgroundColor = PiDesign.UIPalette.hairline
            lines.append(line)
            addSubview(line)
        }
        for label in self.header + self.rows.flatMap(\.self) {
            addSubview(label)
            label.numberOfLines = 1
        }
        // A cell's link opens on a tap (text in a table isn't selectable).
        for (label, text) in zip(self.header + self.rows.flatMap(\.self), header + rows.flatMap(\.self)) {
            guard let url = text.runs.lazy.compactMap(\.link).first else { continue }
            label.isUserInteractionEnabled = true
            label.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(openLink(_:))))
            label.accessibilityTraits = .link
            label.accessibilityValue = url.absoluteString
        }
        restyle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func openLink(_ gesture: UITapGestureRecognizer) {
        guard let label = gesture.view as? UILabel, let url = label.attributedText?.firstLink else { return }
        ChatRouter.openLink(url)
    }

    /// Fonts for the current text size, and the grid measured again.
    func restyle() {
        let cell = PiDesign.UIType.cell
        for (label, text) in zip(header, headerText) {
            label.attributedText = MarkdownDocument.attributed(text, font: cell.withWeight(.semibold), color: .secondaryLabel)
        }
        for (labels, texts) in zip(rows, rowText) {
            for (label, text) in zip(labels, texts) { label.attributedText = MarkdownDocument.attributed(text, font: cell, color: .label) }
        }
        let count = max(header.count, rows.map(\.count).max() ?? 0)
        columnWidths = (0 ..< count).map { column in
            ([header[safe: column]] + rows.map { $0[safe: column] }).compactMap { $0 }.map { ceil($0.intrinsicContentSize.width) }.max() ?? 0
        }
        rowHeights = ([header] + rows).map { labels in (labels.map { ceil($0.intrinsicContentSize.height) }.max() ?? ceil(cell.lineHeight)) + 16 }
        if header.isEmpty { rowHeights[0] = 0 }
        let width = Self.padding * 2 + columnWidths.reduce(0, +) + Self.spacing * CGFloat(max(count - 1, 0))
        let height = rowHeights.reduce(0, +) + CGFloat(rows.count)
        measured = CGSize(width: ceil(width), height: ceil(height))
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        band.frame = CGRect(x: 0, y: 0, width: bounds.width, height: rowHeights.first ?? 0)
        var y: CGFloat = 0
        for (index, labels) in ([header] + rows).enumerated() {
            if index > 0 {
                lines[index - 1].frame = CGRect(x: Self.padding, y: y, width: bounds.width - Self.padding * 2, height: 1)
                y += 1
            }
            var x = Self.padding
            for (column, label) in labels.enumerated() {
                let width = columnWidths[safe: column] ?? 0
                let natural = label.intrinsicContentSize
                let alignment = alignments[safe: column] ?? .natural
                let offset = alignment == .center ? (width - natural.width) / 2 : alignment == .right ? width - natural.width : 0
                label.frame = CGRect(x: x + max(offset, 0), y: y + 8, width: min(natural.width, width), height: rowHeights[index] - 16)
                x += width + Self.spacing
            }
            y += rowHeights[index]
        }
    }
}

/// A tool's JSON output as records, when it is a list of flat records (or an object holding one such list): up to eight
/// columns, in the order keys first appear.
struct JSONRecords: Hashable {
    let columns: [String]
    let rows: [[String]]
    /// The records past `maxRows`, not drawn.
    let more: Int

    static let maxRows = 50

    init?(json text: String) {
        guard text.first == "[" || text.first == "{", let value = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { return nil }
        var list = value as? [Any]
        if list == nil, let object = value as? [String: Any] {
            let lists = object.values.compactMap { $0 as? [Any] }.filter { ($0.first as? [String: Any]) != nil }
            if lists.count == 1 { list = lists[0] }
        }
        guard let records = list?.compactMap({ $0 as? [String: Any] }), records.count >= 2, records.count == list?.count else { return nil }
        // JSONSerialization drops key order; the order keys first appear in the text is the tool's.
        func position(_ key: String) -> Int {
            text.range(of: "\"\(key)\"")?.lowerBound.utf16Offset(in: text) ?? .max
        }
        var columns: [String] = []
        for record in records {
            for key in record.keys.sorted(by: { position($0) < position($1) }) where !columns.contains(key) {
                // Only scalar values make a table; a nested value keeps the raw output.
                if let value = record[key], value is [Any] || value is [String: Any] { return nil }
                columns.append(key)
            }
        }
        guard !columns.isEmpty, columns.count <= 8 else { return nil }
        self.columns = columns
        rows = records.prefix(Self.maxRows).map { record in columns.map { Self.cell(record[$0]) } }
        more = max(0, records.count - Self.maxRows)
    }

    init(columns: [String], rows: [[String]]) {
        self.columns = columns
        self.rows = rows
        more = 0
    }

    private static func cell(_ value: Any?) -> String {
        switch value {
        case nil, is NSNull: return "—"
        case let number as NSNumber:
            // JSONSerialization's booleans are NSNumbers too; only CFBoolean ones read as Yes and No.
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "Yes" : "No" }
            return number.stringValue
        case let string as String: return string.count > 80 ? String(string.prefix(79)) + "…" : string
        default: return "\(value!)"
        }
    }
}

/// `JSONRecords` as a table, with how many more there were under it. Identifier `records.table`.
final class RecordsTableView: UIView {
    init(_ records: JSONRecords) {
        super.init(frame: .zero)
        let table = PiTableView(
            header: records.columns.map { AttributedString(ApprovalDetails.label($0)) },
            rows: records.rows.map { $0.map { AttributedString($0) } }
        )
        var views: [UIView] = [table]
        if records.more > 0 {
            views.append(UILabel("\(records.more) more", font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel))
        }
        addFilling(UIStackView(.vertical, spacing: 6, views))
        accessibilityIdentifier = "records.table"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

// MARK: - Tool output

/// A tool's text output in its card: a diff as a diff, records as a table (with the JSON a tap away), anything else as
/// monospaced text.
final class ToolOutputBlockView: UIView {
    private var output = ""
    private var isError = false
    private var raw = false
    private var shown: (kind: Kind, view: UIView)?

    private enum Kind: Equatable { case diff, table(JSONRecords), text }

    init() {
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(output: String, isError: Bool) {
        guard output != self.output || isError != self.isError || shown == nil else { return }
        self.output = output
        self.isError = isError
        render()
    }

    private func render() {
        let kind: Kind = if !isError, UnifiedDiff.looksLikeDiff(output) {
            .diff
        } else if !isError, !raw, let records = JSONRecords(json: output.trimmingCharacters(in: .whitespacesAndNewlines)) {
            .table(records)
        } else {
            .text
        }
        // Output that streams in updates the view it already has.
        if let shown, shown.kind == kind {
            if let diff = shown.view as? DiffBlockView { diff.set(output) }
            if let text = shown.view as? OutputTextView { text.set(output, isError: isError) }
            return
        }
        shown?.view.removeFromSuperview()
        let view: UIView
        switch kind {
        case .diff:
            view = DiffBlockView(output)
        case let .table(records):
            let button = UIButton.plain("Show JSON", symbol: "curlybraces", font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel) { [weak self] in
                guard let self else { return }
                PiDesign.UIMotion.disclose {
                    self.raw = true
                    self.render()
                    self.superview?.layoutIfNeeded()
                }
            }
            button.contentHorizontalAlignment = .leading
            view = UIStackView(.vertical, spacing: 6, alignment: .leading, [RecordsTableView(records), button])
            (view as? UIStackView)?.arrangedSubviews.first?.widthAnchor.constraint(equalTo: view.widthAnchor).isActive = true
        case .text:
            let text = OutputTextView()
            text.set(output, isError: isError)
            view = text
        }
        shown = (kind, view)
        addFilling(view)
    }
}

/// A tool's plain output: monospaced, selectable, at most 40 lines.
private final class OutputTextView: UITextView {
    init() {
        super.init(frame: .zero, textContainer: nil)
        isEditable = false
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        textContainer.maximumNumberOfLines = 40
        textContainer.lineBreakMode = .byTruncatingTail
        adjustsFontForContentSizeCategory = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ output: String, isError: Bool) {
        font = PiDesign.UIType.codeSmall
        textColor = isError ? PiDesign.UIPalette.danger : .label
        if text != output { text = output }
    }
}

// MARK: - Gauge

/// A thin capsule filled to `value` (0…1), orange past 80% and red past 95%: how full a context is. 4 points tall.
final class PiMeterView: UIView {
    var value: Double { didSet { if value != oldValue { render() } } }
    private let fill = UIView()

    init(value: Double = 0) {
        self.value = value
        super.init(frame: .zero)
        backgroundColor = PiDesign.UIPalette.sunken
        layer.borderWidth = 0.5
        clipsToBounds = true
        addSubview(fill)
        heightAnchor.constraint(equalToConstant: 4).isActive = true
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PiMeterView, _) in view.render() }
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func render() {
        layer.borderColor = PiDesign.UIPalette.hairline.resolvedColor(with: traitCollection).cgColor
        fill.backgroundColor = value > 0.95 ? PiDesign.UIPalette.danger
            : value > 0.8 ? PiDesign.UIPalette.warning
            : PiDesign.UIPalette.accent.withAlphaComponent(0.7)
        setNeedsLayout()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        render()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let clamped = min(max(value, 0), 1)
        layer.cornerRadius = bounds.height / 2
        fill.layer.cornerRadius = bounds.height / 2
        fill.frame = CGRect(x: 0, y: 0, width: max(bounds.width * clamped, clamped > 0 ? 3 : 0), height: bounds.height)
    }
}

// MARK: - Building blocks

/// A row of views that scrolls sideways, as tall as its tallest view and drawn past its edges (`scrollClipDisabled`).
final class HorizontalStripView: UIView {
    let stack: UIStackView
    private let scroll = UIScrollView()

    init(spacing: CGFloat, alignment: UIStackView.Alignment = .center, clips: Bool = false) {
        stack = UIStackView(.horizontal, spacing: spacing, alignment: alignment)
        super.init(frame: .zero)
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceVertical = false
        scroll.clipsToBounds = clips
        scroll.addSubview(stack, pinnedTo: scroll.contentLayoutGuide)
        stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor).isActive = true
        addFilling(scroll)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// Text that never wraps, in a view that scrolls sideways when the text is wider; selectable, its links open like the
/// chat's. As tall as the text and `insets`. Code blocks and diffs draw with it.
final class SidewaysTextView: UIView, UITextViewDelegate {
    var attributedText = NSAttributedString() { didSet { textView.attributedText = attributedText; measure() } }
    /// Draws behind the text, in the content's coordinates (a diff's line washes and gutter).
    var drawBehind: ((CGRect) -> Void)? {
        didSet { canvas.draw = drawBehind; canvas.setNeedsDisplay() }
    }

    private let insets: UIEdgeInsets
    private let scroll = UIScrollView()
    private let canvas = CanvasView()
    private let textView = UITextView()
    private var textSize = CGSize.zero
    private lazy var height = scroll.heightAnchor.constraint(equalToConstant: 0)

    init(insets: UIEdgeInsets) {
        self.insets = insets
        super.init(frame: .zero)
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceVertical = false
        addFilling(scroll)
        height.isActive = true
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.contentMode = .redraw
        scroll.addSubview(canvas)
        canvas.addSubview(textView)
        textView.isEditable = false
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.textContainer.lineBreakMode = .byClipping
        textView.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func measure() {
        let bounds = attributedText.boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        let width = ceil(bounds.width) + 2
        let fitted = textView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        textSize = CGSize(width: width, height: ceil(max(fitted.height, bounds.height)))
        height.constant = textSize.height + insets.top + insets.bottom
        canvas.setNeedsDisplay()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let content = CGSize(width: max(textSize.width + insets.left + insets.right, scroll.bounds.width), height: height.constant)
        if canvas.frame.size != content { canvas.frame = CGRect(origin: .zero, size: content) }
        textView.frame = CGRect(x: insets.left, y: insets.top, width: textSize.width, height: textSize.height)
        scroll.contentSize = content
    }

    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case let .link(url) = textItem.content else { return defaultAction }
        return UIAction { _ in ChatRouter.openLink(url) }
    }

    private final class CanvasView: UIView {
        var draw: ((CGRect) -> Void)?

        override func draw(_ rect: CGRect) {
            draw?(rect)
        }
    }
}

/// A code block's or diff's top bar: its content on the sunken band, 12 by 7 points in.
final class SunkenBarView: UIView {
    init(content: UIView) {
        super.init(frame: .zero)
        backgroundColor = PiDesign.UIPalette.sunken
        addSubview(content, insets: .init(top: 7, leading: 12, bottom: 7, trailing: 12))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// A one-point line in the hairline color, across (or, `vertical`, down) its container.
final class HairlineView: UIView {
    init(color: UIColor = PiDesign.UIPalette.hairline, thickness: CGFloat = 1, vertical: Bool = false) {
        super.init(frame: .zero)
        backgroundColor = color
        if vertical { size(width: thickness) } else { size(height: thickness) }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// A tappable row or card (a plain-style `Button`): dims while pressed, runs `action` on a tap.
class TapRowControl: UIControl {
    private let action: () -> Void

    init(content: UIView, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        content.isUserInteractionEnabled = false
        addFilling(content)
        isAccessibilityElement = true
        accessibilityTraits = .button
        addAction(UIAction { [weak self] _ in self?.action() }, for: .primaryActionTriggered)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            UIView.animate(withDuration: isHighlighted ? 0.05 : 0.2) { self.alpha = self.isHighlighted ? 0.6 : 1 }
        }
    }

    override var isEnabled: Bool {
        didSet { accessibilityTraits = isEnabled ? accessibilityTraits.subtracting(.notEnabled) : accessibilityTraits.union(.notEnabled) }
    }
}

extension UILabel {
    /// A kicker: "REMINDERS", "SONGS", in `PiDesign.UIType.kicker` with its tracking (`piKicker`).
    static func kicker(_ text: String, color: UIColor = .secondaryLabel) -> UILabel {
        let label = UILabel(font: PiDesign.UIType.kicker, color: color)
        label.attributedText = NSAttributedString(string: text, attributes: [
            .kern: PiDesign.Typeface.kickerTracking, .font: PiDesign.UIType.kicker, .foregroundColor: color,
        ])
        return label
    }
}

extension NSAttributedString {
    /// The first link in the text.
    var firstLink: URL? {
        var found: URL?
        enumerateAttribute(.link, in: NSRange(location: 0, length: length)) { value, _, stop in
            found = value as? URL ?? (value as? String).flatMap(URL.init(string:))
            if found != nil { stop.pointee = true }
        }
        return found
    }
}
