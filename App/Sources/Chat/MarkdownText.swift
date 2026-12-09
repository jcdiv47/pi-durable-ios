import PiUI
import UIKit

/// Assistant text as Markdown blocks: Foundation parses it (CommonMark with GitHub tables), UIKit lays out each block.
/// A single newline is a line break, as people and models write chat; inline styles and links stay attributed text,
/// selectable, and links open through `ChatRouter.openLink`. Fills the width it's given; as tall as its text.
final class MarkdownView: UIView {
    var source: String { didSet { if source != oldValue { render() } } }
    private let blocks = MarkdownBlocksView()

    init(source: String = "") {
        self.source = source
        super.init(frame: .zero)
        addFilling(blocks)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: MarkdownView, _) in
            // Fonts are set in the attributed text: build the blocks again at the new size.
            view.blocks.reset()
            view.render()
        }
        render()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func render() {
        blocks.set(MarkdownDocument.blocks(source), depth: 0, color: .label)
    }
}

indirect enum MarkdownBlock: Hashable {
    case paragraph(AttributedString)
    case heading(level: Int, AttributedString)
    case code(String, language: String?)
    case quote([MarkdownBlock])
    case list(ordered: Bool, start: Int, items: [[MarkdownBlock]])
    /// The first row is the header.
    case table(alignments: [ColumnAlignment], rows: [[AttributedString]])
    case rule

    enum ColumnAlignment: Hashable {
        case leading, center, trailing

        var textAlignment: NSTextAlignment { self == .leading ? .natural : self == .center ? .center : .right }
    }
}

enum MarkdownDocument {
    /// Parsed documents by text. A streaming answer sets its text on every token, and a long transcript would otherwise
    /// parse every answer again.
    @MainActor private static var cache: [String: [MarkdownBlock]] = [:]

    @MainActor
    static func blocks(_ source: String) -> [MarkdownBlock] {
        if let blocks = cache[source] { return blocks }
        let blocks = parse(source)
        if cache.count > 300 { cache.removeAll() }
        cache[source] = blocks
        return blocks
    }

    static func parse(_ source: String) -> [MarkdownBlock] {
        guard let document = try? AttributedString(
            markdown: source,
            options: .init(allowsExtendedAttributes: false, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        ) else { return [.paragraph(AttributedString(source))] }
        // Runs carry their block path, innermost first; rebuild the tree outermost first. Runs come in document order,
        // so a run's block is either its parent's last child or a new one.
        let root = Node(kind: nil, identity: -1)
        for run in document.runs {
            var text = AttributedString(document[run.range])
            if let inline = run.inlinePresentationIntent, inline.contains(.softBreak) || inline.contains(.lineBreak) {
                text = AttributedString("\n")
            } else if run.inlinePresentationIntent?.contains(.code) == true {
                text.uiKit.backgroundColor = Self.codeBackground
            }
            var node = root
            for component in (run.presentationIntent?.components ?? []).reversed() {
                if let last = node.children.last, last.identity == component.identity {
                    node = last
                } else {
                    let child = Node(kind: component.kind, identity: component.identity)
                    node.children.append(child)
                    node = child
                }
            }
            node.text.append(text)
        }
        // Text outside any block (none in practice) reads as a paragraph.
        if !root.text.characters.isEmpty { root.children.insert(Node(kind: .paragraph, identity: -2, text: root.text), at: 0) }
        return root.children.compactMap(block)
    }

    /// Inline code's wash (SwiftUI's `Color.secondary.opacity(0.15)`).
    private static let codeBackground = UIColor.secondaryLabel.withAlphaComponent(0.15)

    private final class Node {
        let kind: PresentationIntent.Kind?
        let identity: Int
        var children: [Node] = []
        var text: AttributedString

        init(kind: PresentationIntent.Kind?, identity: Int, text: AttributedString = AttributedString()) {
            self.kind = kind
            self.identity = identity
            self.text = text
        }
    }

    private static func block(_ node: Node) -> MarkdownBlock? {
        switch node.kind {
        case let .header(level):
            return .heading(level: level, node.text)
        case let .codeBlock(language):
            var code = String(node.text.characters)
            if code.hasSuffix("\n") { code.removeLast() }
            return .code(code, language: language?.isEmpty == false ? language : nil)
        case .blockQuote:
            return .quote(node.children.compactMap(block))
        case .orderedList, .unorderedList:
            var start = 1
            if case let .listItem(ordinal) = node.children.first?.kind { start = ordinal }
            return .list(ordered: node.kind == .orderedList, start: start, items: node.children.map { $0.children.compactMap(block) })
        case let .table(columns):
            let alignments = columns.map { column -> MarkdownBlock.ColumnAlignment in
                switch column.alignment {
                case .center: .center
                case .right: .trailing
                default: .leading
                }
            }
            let rows = node.children.map { row in
                (0 ..< columns.count).map { column in
                    row.children.first { if case let .tableCell(index) = $0.kind { index == column } else { false } }?.text ?? AttributedString()
                }
            }
            return .table(alignments: alignments, rows: rows)
        case .thematicBreak:
            return .rule
        default:
            // Paragraphs, and anything this renderer has no layout for, as text.
            if !node.children.isEmpty, node.text.characters.isEmpty {
                let inner = node.children.compactMap(block)
                return inner.count == 1 ? inner[0] : .quote(inner)
            }
            return node.text.characters.isEmpty ? nil : .paragraph(node.text)
        }
    }

    /// Inline Markdown (bold, italic, code, strikethrough, links) as UIKit text, on `font` and `color`.
    static func attributed(_ text: AttributedString, font: UIFont, color: UIColor) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for run in text.runs {
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: color]
            var runFont = font
            if let intent = run.inlinePresentationIntent {
                if intent.contains(.stronglyEmphasized) { runFont = runFont.bold() }
                if intent.contains(.emphasized) { runFont = runFont.italic() }
                if intent.contains(.code) {
                    runFont = .monospacedSystemFont(ofSize: font.pointSize, weight: intent.contains(.stronglyEmphasized) ? .bold : .regular)
                }
                if intent.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            }
            if let background = run.uiKit.backgroundColor { attributes[.backgroundColor] = background }
            if let link = run.link { attributes[.link] = link }
            attributes[.font] = runFont
            result.append(NSAttributedString(string: String(text[run.range].characters), attributes: attributes))
        }
        return result
    }
}

// MARK: - Blocks

/// A block's view, updated in place when the next text changes it in a way it can show (a streaming paragraph).
@MainActor
private protocol MarkdownBlockContent: UIView {
    func update(_ block: MarkdownBlock, depth: Int, color: UIColor) -> Bool
}

/// Blocks in a column, 10 points apart. Setting new blocks keeps the views of those that didn't change.
private final class MarkdownBlocksView: UIStackView {
    private var shown: [MarkdownBlock] = []

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 10
        alignment = .fill
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func reset() {
        shown = []
        arrangedSubviews.forEach { $0.removeFromSuperview() }
    }

    func set(_ blocks: [MarkdownBlock], depth: Int, color: UIColor) {
        guard blocks != shown else { return }
        var views: [UIView] = []
        for (index, block) in blocks.enumerated() {
            let existing = arrangedSubviews[safe: index]
            if shown[safe: index] == block, let existing {
                views.append(existing)
            } else if let existing = existing as? MarkdownBlockContent, existing.update(block, depth: depth, color: color) {
                views.append(existing)
            } else {
                views.append(Self.view(for: block, depth: depth, color: color))
            }
        }
        shown = blocks
        setArranged(views)
    }

    private static func view(for block: MarkdownBlock, depth: Int, color: UIColor) -> UIView {
        let view: UIView & MarkdownBlockContent = switch block {
        case .paragraph, .heading: MarkdownTextBlockView()
        case .code: MarkdownCodeView()
        case .quote: MarkdownQuoteView()
        case .list: MarkdownListView()
        case .table: MarkdownTableView()
        case .rule: MarkdownRuleView()
        }
        _ = view.update(block, depth: depth, color: color)
        return view
    }
}

/// A paragraph or heading: selectable text whose links open like the chat's.
private final class MarkdownTextBlockView: UITextView, UITextViewDelegate, MarkdownBlockContent {
    init() {
        super.init(frame: .zero, textContainer: nil)
        isEditable = false
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        delegate = self
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ block: MarkdownBlock, depth: Int, color: UIColor) -> Bool {
        switch block {
        case let .paragraph(text):
            textContainerInset = .zero
            attributedText = MarkdownDocument.attributed(text, font: .preferredFont(forTextStyle: .body), color: color)
        case let .heading(level, text):
            let font: UIFont = level == 1 ? .preferred(.title2, weight: .bold) : level == 2 ? .preferred(.title3, weight: .bold) : .preferredFont(forTextStyle: .headline)
            textContainerInset = UIEdgeInsets(top: depth == 0 ? 4 : 0, left: 0, bottom: 0, right: 0)
            attributedText = MarkdownDocument.attributed(text, font: font, color: color)
        default:
            return false
        }
        return true
    }

    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case let .link(url) = textItem.content else { return defaultAction }
        return UIAction { _ in ChatRouter.openLink(url) }
    }
}

/// A quote: a capsule down its side, its blocks in the secondary color.
private final class MarkdownQuoteView: UIView, MarkdownBlockContent {
    private let blocks = MarkdownBlocksView()

    init() {
        super.init(frame: .zero)
        let bar = UIView()
        bar.backgroundColor = .tertiaryLabel
        bar.layer.cornerRadius = 1.5
        bar.size(width: 3)
        addFilling(UIStackView(.horizontal, spacing: 10, alignment: .fill, [bar, blocks]))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ block: MarkdownBlock, depth: Int, color: UIColor) -> Bool {
        guard case let .quote(inner) = block else { return false }
        blocks.set(inner, depth: depth + 1, color: .secondaryLabel)
        return true
    }
}

/// A list: each item's number or bullet (• then ◦ as lists nest) beside its blocks.
private final class MarkdownListView: UIStackView, MarkdownBlockContent {
    private var items: [(marker: UILabel, blocks: MarkdownBlocksView)] = []
    private var ordered: Bool?

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = 6
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ block: MarkdownBlock, depth: Int, color: UIColor) -> Bool {
        guard case let .list(ordered, start, content) = block else { return false }
        if self.ordered != ordered {
            self.ordered = ordered
            items = []
            arrangedSubviews.forEach { $0.removeFromSuperview() }
        }
        while items.count > content.count { items.removeLast().marker.superview?.removeFromSuperview() }
        while items.count < content.count {
            let marker = UILabel(font: UIFont.preferredFont(forTextStyle: .body).monospacedDigits(), color: .secondaryLabel, alignment: .right)
            marker.hugging(.horizontal)
            marker.widthAnchor.constraint(greaterThanOrEqualToConstant: ordered ? 20 : 12).isActive = true
            let blocks = MarkdownBlocksView()
            addArrangedSubview(UIStackView(.horizontal, spacing: 8, alignment: .top, [marker, blocks]))
            items.append((marker, blocks))
        }
        for (index, item) in content.enumerated() {
            items[index].marker.text = ordered ? "\(start + index)." : depth.isMultiple(of: 2) ? "•" : "◦"
            items[index].blocks.set(item, depth: depth + 1, color: color)
        }
        return true
    }
}

/// A table, as `PiTableView` draws it.
private final class MarkdownTableView: UIView, MarkdownBlockContent {
    private var shown: MarkdownBlock?

    func update(_ block: MarkdownBlock, depth: Int, color: UIColor) -> Bool {
        guard case let .table(alignments, rows) = block else { return false }
        guard block != shown else { return true }
        shown = block
        subviews.forEach { $0.removeFromSuperview() }
        addFilling(PiTableView(header: rows.first ?? [], rows: Array(rows.dropFirst()), alignments: alignments.map(\.textAlignment)))
        return true
    }
}

/// A thematic break: a divider with 4 points above and below.
private final class MarkdownRuleView: UIView, MarkdownBlockContent {
    init() {
        super.init(frame: .zero)
        addSubview(HairlineView(color: .separator, thickness: 1 / max(UITraitCollection.current.displayScale, 1)), insets: .init(top: 4, leading: 0, bottom: 4, trailing: 0))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ block: MarkdownBlock, depth: Int, color: UIColor) -> Bool { block == .rule }
}

// MARK: - Code

/// A fenced code block: a diff as a diff, anything else as monospaced text under its language and a Copy button.
private final class MarkdownCodeView: UIView, MarkdownBlockContent {
    private var shown: (code: String, language: String?)?
    private var codeBlock: CodeBlockBoxView?
    private var diff: DiffBlockView?

    func update(_ block: MarkdownBlock, depth: Int, color: UIColor) -> Bool {
        guard case let .code(code, language) = block else { return false }
        guard shown?.code != code || shown?.language != language else { return true }
        shown = (code, language)
        if language == "diff" || language == "patch" || (language == nil && UnifiedDiff.looksLikeDiff(code)) {
            codeBlock?.removeFromSuperview()
            codeBlock = nil
            if let diff { diff.set(code) } else {
                let diff = DiffBlockView(code)
                self.diff = diff
                addFilling(diff)
            }
        } else {
            diff?.removeFromSuperview()
            diff = nil
            if let codeBlock { codeBlock.set(code, language: language) } else {
                let codeBlock = CodeBlockBoxView(code: code, language: language)
                self.codeBlock = codeBlock
                addFilling(codeBlock)
            }
        }
        return true
    }
}

/// Code on a flat surface: the language and a Copy button on a sunken bar, then the code, scrolling sideways.
private final class CodeBlockBoxView: PiSurfaceView {
    private var code: String
    private let languageLabel = UILabel(font: PiDesign.UIType.codeSmall, color: .secondaryLabel)
    private let copyButton = UIButton(configuration: .plain())
    private let body = SidewaysTextView(insets: UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12))
    private var revert: Task<Void, Never>?

    init(code: String, language: String?) {
        self.code = code
        super.init(elevation: .flat, radius: PiDesign.Radius.control)
        clipsToBounds = true
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: "doc.on.doc")
        config.preferredSymbolConfigurationForImage = .init(textStyle: .caption1)
        config.baseForegroundColor = .secondaryLabel
        config.contentInsets = .zero
        config.symbolContentTransition = UISymbolContentTransition(.replace)
        copyButton.configuration = config
        copyButton.accessibilityLabel = "Copy code"
        copyButton.addAction(UIAction { [weak self] _ in self?.copy() }, for: .primaryActionTriggered)
        copyButton.hugging(.horizontal)
        let header = UIStackView(.horizontal, spacing: 8, alignment: .center, [languageLabel, SpacerView(), copyButton])
        addFilling(UIStackView(.vertical, [SunkenBarView(content: header), HairlineView(), body]))
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: CodeBlockBoxView, _) in view.render() }
        set(code, language: language)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { revert?.cancel() }

    func set(_ code: String, language: String?) {
        self.code = code
        languageLabel.text = language ?? "code"
        render()
    }

    private func render() {
        languageLabel.font = PiDesign.UIType.codeSmall
        body.attributedText = NSAttributedString(string: code, attributes: [.font: PiDesign.UIType.code, .foregroundColor: UIColor.label])
    }

    private func copy() {
        UIPasteboard.general.string = code
        setCopied(true)
        revert?.cancel()
        revert = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.setCopied(false)
        }
    }

    private func setCopied(_ copied: Bool) {
        copyButton.configuration?.image = UIImage(systemName: copied ? "checkmark" : "doc.on.doc")
    }
}
