import PiUI
import SwiftUI
import UIKit

// MIGRATION STUBS: the UIKit chat components' interfaces, hosting their SwiftUI versions until those are rewritten in
// UIKit (Design/PiComponents.swift, MarkdownText.swift, ResultCards.swift and the cards). Whoever rewrites a component
// deletes its stub here, keeping the same class name, initializer and methods.

/// Markdown as the chat draws an answer: paragraphs, headings, lists, quotes, code blocks, tables. Links open through
/// `ChatRouter.openLink`.
final class MarkdownView: UIView {
    var source: String { didSet { if source != oldValue { host.update(MarkdownText(source: source)) } } }
    private let host: HostingView

    init(source: String = "") {
        self.source = source
        host = HostingView(MarkdownText(source: source))
        super.init(frame: .zero)
        host.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addFilling(host)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// A label with a light sweeping across it while something is under way ("Thinking", "Working 8s"); plain text when
/// inactive or with Reduce Motion on.
final class ShimmerLabel: UIView {
    var text: String { didSet { render() } }
    var active: Bool { didSet { render() } }
    private let host: HostingView

    init(text: String = "", active: Bool = true) {
        self.text = text
        self.active = active
        host = HostingView(ShimmerText(text: text, active: active).font(.subheadline))
        super.init(frame: .zero)
        addFilling(host)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func render() { host.update(ShimmerText(text: text, active: active).font(.subheadline)) }
}

/// A tool call status's symbol, or a small spinner while running. 18 points square.
final class ToolStatusIconView: UIView {
    var status: ToolStatus { didSet { if status != oldValue { host.update(ToolStatusIcon(status: status)) } } }
    private let host: HostingView

    init(status: ToolStatus) {
        self.status = status
        host = HostingView(ToolStatusIcon(status: status))
        super.init(frame: .zero)
        addFilling(host)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// A running stretch of work's tool calls as a row of chips that scrolls sideways. Identifier `work.chips`.
final class ToolChipsView: UIView {
    private let host = HostingView(EmptyView())

    init() {
        super.init(frame: .zero)
        addFilling(host)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ chips: [(id: String, name: String, status: ToolStatus)]) {
        host.update(ToolChips(chips: chips))
    }
}

/// What a run read to answer (skills, web pages), as small cards; a web page's opens its link.
final class ContextCardsView: UIView {
    private let host = HostingView(EmptyView())

    init() {
        super.init(frame: .zero)
        addFilling(host)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ sources: [ContextSource]) {
        host.update(ContextCards(sources: sources))
    }
}

/// A tool's text output in its card: a diff as a diff, records as a table (with the JSON a tap away), anything else as
/// monospaced text.
final class ToolOutputBlockView: UIView {
    private let host = HostingView(EmptyView())

    init() {
        super.init(frame: .zero)
        host.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addFilling(host)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(output: String, isError: Bool) {
        host.update(ToolOutputView(output: output, isError: isError))
    }
}

/// A thin capsule filled to `value` (0…1), orange past 80% and red past 95%: how full a context is. 4 points tall.
final class PiMeterView: UIView {
    var value: Double { didSet { host.update(PiMeter(value: value)) } }
    private let host: HostingView

    init(value: Double = 0) {
        self.value = value
        host = HostingView(PiMeter(value: value))
        super.init(frame: .zero)
        host.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addFilling(host)
        heightAnchor.constraint(equalToConstant: 4).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// A tool result's native card (reminders, events, a place, health, web results, photos, weather, music), filling the
/// column.
final class ResultCardView: UIView {
    let store: ChatStore
    private(set) var content: ResultCardContent
    private let host: HostingView

    init(content: ResultCardContent, store: ChatStore) {
        self.content = content
        self.store = store
        host = HostingView(ResultCard(content: content, store: store))
        super.init(frame: .zero)
        host.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addFilling(host)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ content: ResultCardContent) {
        self.content = content
        host.update(ResultCard(content: content, store: store))
    }
}
