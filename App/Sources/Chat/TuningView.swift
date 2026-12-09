import PiUI
import UIKit

/// The tuning loop of the generativity dial (spec): what the log of validations and publishes says per family,
/// which Custom layouts repeat (candidates for components or presets) and which errors recur, with each family's
/// level next to its numbers so a suggestion can be acted on here.
final class TuningViewController: FormViewController {
    let store: ChatStore
    let router: ChatRouter
    private var summary: TuningSummary?
    /// The dial `summary` was made with: a level changed here or elsewhere makes it again.
    private var summaryDial: GenerativityDial?
    /// The Custom layouts opened to show their example.
    private var expanded: Set<String> = [] { didSet { reload() } }
    private lazy var clearButton = UIBarButtonItem(title: "Clear", image: UIImage(systemName: "trash"), primaryAction: UIAction { [weak self] _ in
        self?.confirmClear()
    })

    init(store: ChatStore, router: ChatRouter) {
        self.store = store
        self.router = router
        super.init()
        title = "Design Tuning"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let export = UIBarButtonItem(title: "Export", image: UIImage(systemName: "square.and.arrow.up"), primaryAction: nil)
        export.primaryAction = UIAction(title: "Export", image: UIImage(systemName: "square.and.arrow.up")) { [weak self, weak export] _ in
            guard let self else { return }
            ShareSheet.present([TuningLog.shared.export()], from: self, source: export)
        }
        navigationItem.rightBarButtonItems = [clearButton, export]
        let refresh = UIRefreshControl()
        refresh.on(.valueChanged) { [weak self, weak refresh] in
            self?.refresh()
            refresh?.endRefreshing()
        }
        collectionView.refreshControl = refresh
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refresh()
    }

    private func refresh() {
        summary = TuningSummary(TuningLog.shared.read(), dial: store.dial)
        summaryDial = store.dial
        reload()
    }

    private func confirmClear() {
        confirmDestructive("Clear the tuning log?", button: "Clear") { [weak self] in
            TuningLog.shared.clear()
            self?.refresh()
        }
    }

    override func sections() -> [FormSection] {
        // Read here, so a level changed anywhere makes the summary again.
        let dial = store.dial
        if summary != nil, dial != summaryDial {
            summary = TuningSummary(TuningLog.shared.read(), dial: dial)
            summaryDial = dial
        }
        clearButton.isEnabled = (summary?.events ?? 0) != 0
        guard let summary else { return [FormSection(id: "loading", rows: [.settingsProgress(id: "loading", fraction: nil)])] }
        guard summary.events > 0 else {
            return [FormSection(id: "empty", rows: [
                .text("Nothing logged yet. Every design Pi checks (create_surface, patch_surface, validate_surface) and every publish is logged here.",
                      color: .secondaryLabel, font: .preferredFont(forTextStyle: .callout), id: "empty"),
            ])]
        }
        return overview(summary)
    }

    private func overview(_ summary: TuningSummary) -> [FormSection] {
        var suggestions: [FormRow] = []
        if summary.suggestions.isEmpty {
            suggestions.append(.text("No suggestions: no family fails often, and no Custom layout repeats yet.", color: .secondaryLabel, id: "none"))
        }
        suggestions += summary.suggestions.map { .text($0, symbol: "lightbulb", tint: .tintColor, font: .preferredFont(forTextStyle: .callout)) }
        var sections = [
            FormSection(header: "Suggestions", footer: summary.since.map { .plain("\(summary.events) events since \($0.formatted(date: .abbreviated, time: .shortened)).") },
                        rows: suggestions),
            FormSection(header: "Families", footer: "Numbers count designs made at each family's current level; changing a level starts its count again.",
                        rows: summary.families.map(familyRow)),
        ]

        if !summary.shapes.isEmpty {
            sections.append(FormSection(header: "Custom layouts", footer: "Grouped by shape: node types and nesting, not text or values. A shape that keeps coming back is a candidate for a component or a preset.",
                                        rows: summary.shapes.prefix(20).flatMap(shapeRows)))
        }

        if !summary.failures.isEmpty {
            sections.append(FormSection(header: "Recurring errors", rows: summary.failures.prefix(30).map { failure in
                .settingsLines(id: failure.id, [
                    SettingsLine(failure.pattern, font: .preferredFont(forTextStyle: .caption1), lines: 0),
                    SettingsLine("\(failure.count)×", font: .preferredFont(forTextStyle: .caption2).monospacedDigits(), color: .secondaryLabel),
                ])
            }))
        }
        return sections
    }

    private func familyRow(_ stats: TuningSummary.FamilyStats) -> FormRow {
        let level = store.dial.level(stats.family)
        let numbers = numbers(stats)
        return .custom(id: stats.id, make: { DialLevelRowView() }, update: { [weak self] (row: DialLevelRowView) in
            row.set(family: stats.family.displayName, level: level, numbers: numbers, failingOften: stats.failingOften) { level in
                self?.store.dial.set(level, for: stats.family)
            }
        })
    }

    /// A Custom layout's shape, which opens to its example drawn as a chat card and as text (a `DisclosureGroup`).
    private func shapeRows(_ shape: TuningSummary.Shape) -> [FormRow] {
        let open = expanded.contains(shape.id)
        let header = FormRow(id: shape.id, kind: .content(.init(title: shape.signature, subtitle: "\(shape.count)× · \(shape.families.sorted().joined(separator: ", "))",
                                                                titleFont: .monospaced(.caption1),
                                                                accessory: .symbol(open ? "chevron.down" : "chevron.right", .tertiaryLabel))),
                             action: { [weak self] in
            guard let self else { return }
            if open { expanded.remove(shape.id) } else { expanded.insert(shape.id) }
        })
        guard open else { return [header] }
        var rows = [header]
        if let surface = Self.preview(shape.example) {
            rows.append(.custom(id: "\(shape.id).preview", make: {
                let host = HostingView(surface)
                host.setContentHuggingPriority(.defaultLow, for: .horizontal)
                return host
            }, update: { (host: HostingView) in host.update(surface) }))
        }
        rows.append(.custom(id: "\(shape.id).example", make: { SelectableLabel(font: .monospaced(.caption2), color: .secondaryLabel) },
                            update: { $0.text = shape.example }))
        return rows
    }

    /// A logged Custom tree, drawn as a chat card.
    private static func preview(_ tree: String) -> FramedSurface? {
        guard let data = tree.data(using: .utf8), let node = try? JSONValue(json: data) else { return nil }
        let spec = SurfaceSpec(["surface": "card", "families": ["card"], "slots": [["c": "Custom", "tree": node]]])
        return FramedSurface(spec: spec, family: .card, appearance: .light, data: ComponentSamples.data, fill: true)
    }

    private func numbers(_ stats: TuningSummary.FamilyStats) -> String {
        var parts = ["\(stats.validations) checked", "\(stats.failures) failed (\(Int((stats.failureRate * 100).rounded()))%)"]
        if stats.custom > 0 { parts.append("\(stats.custom) with Custom") }
        if stats.customRejected > 0 { parts.append("\(stats.customRejected) Custom refused") }
        parts.append("\(stats.publishes) published")
        return parts.joined(separator: " · ")
    }
}

/// A family's dial level, as a pop-up menu, over its numbers.
private final class DialLevelRowView: UIView {
    private let title = UILabel()
    private let numbers = UILabel(font: .preferredFont(forTextStyle: .caption1).monospacedDigits(), lines: 0)
    private let picker: UIButton = {
        var config = UIButton.Configuration.plain()
        config.indicator = .popup
        config.contentInsets = .zero
        config.baseForegroundColor = .secondaryLabel
        let button = UIButton(configuration: config)
        button.showsMenuAsPrimaryAction = true
        button.hugging(.horizontal)
        return button
    }()

    init() {
        super.init(frame: .zero)
        let row = UIStackView(.horizontal, spacing: 8, alignment: .center, [title, SpacerView(), picker])
        addFilling(UIStackView(.vertical, spacing: 6, [row, numbers]))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(family: String, level: DialLevel, numbers text: String, failingOften: Bool, changed: @escaping @MainActor (DialLevel) -> Void) {
        title.text = family
        numbers.text = text
        numbers.textColor = failingOften ? .systemOrange : .secondaryLabel
        picker.configuration?.title = "\(level.rawValue) · \(level.name)"
        picker.accessibilityLabel = family
        picker.menu = UIMenu(options: .singleSelection, children: DialLevel.allCases.map { option in
            UIAction(title: "\(option.rawValue) · \(option.name)", state: option == level ? .on : .off) { _ in changed(option) }
        })
    }
}
