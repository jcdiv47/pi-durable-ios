import PiUI
import UIKit

/// Every component in the catalog, drawn from its sample slot (the same samples the snapshot tests check).
final class GalleryViewController: FormViewController {
    let store: ChatStore
    private weak var router: ChatRouter?

    init(store: ChatStore, router: ChatRouter) {
        self.store = store
        self.router = router
        super.init(appearance: .insetGrouped)
        title = "Components"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
    }

    override func sections() -> [FormSection] {
        [FormSection(id: "components", rows: Catalog.components.map { component in
            .custom(id: component.name, action: { [weak self] in self?.router?.push(.component(component.name)) }, make: { () -> UIStackView in
                let name = UILabel(component.name, font: .preferredFont(forTextStyle: .headline))
                let purpose = UILabel(component.purpose, font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel, lines: 2)
                return UIStackView(.vertical, spacing: 2, [name, purpose])
            })
        })]
    }
}

/// One component in each family it supports, its props, and its sample slot.
final class ComponentDetailViewController: ScrollStackViewController {
    let store: ChatStore
    let name: String
    private weak var router: ChatRouter?
    private var appearance = SurfaceAppearance.light { didSet { setNeedsUpdateProperties() } }
    private var liveData = false {
        didSet {
            setNeedsUpdateProperties()
            if liveData { Task { await store.refreshSurfaceData(force: true) } }
        }
    }
    private var spec: SurfaceSpec?
    private var families: [(family: SurfaceFamily, host: HostingView, note: UILabel)] = []

    init(store: ChatStore, router: ChatRouter, name: String) {
        self.store = store
        self.router = router
        self.name = name
        super.init(nibName: nil, bundle: nil)
        title = name
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        guard let component = Catalog.component(name) else {
            title = nil
            contentUnavailableConfiguration = UIContentUnavailableConfiguration.pi("No component \(name)", symbol: "square.dashed")
            return
        }
        let supported = SurfaceFamily.allCases.filter(component.families.contains)
        spec = ComponentSamples.single(name, families: supported.filter { $0 != .card }).map(SurfaceSpec.init)

        stack.addArrangedSubview(UILabel(component.purpose, font: .preferredFont(forTextStyle: .callout), lines: 0))
        stack.addArrangedSubview(AppearancePicker(selected: appearance) { [weak self] in self?.appearance = $0 })
        let toggle = UISwitch()
        toggle.accessibilityLabel = "Your data"
        toggle.on(.valueChanged) { [weak self, weak toggle] in self?.liveData = toggle?.isOn ?? false }
        stack.addArrangedSubview(UIStackView(.horizontal, spacing: 8, alignment: .center, [
            UILabel("Your data", font: .preferredFont(forTextStyle: .subheadline)), SpacerView(), toggle,
        ]))
        if let spec {
            for family in supported {
                let host = HostingView(FramedSurface(spec: spec, family: family, appearance: appearance, data: ComponentSamples.data))
                let note = UILabel(font: .preferredFont(forTextStyle: .caption2), color: .secondaryLabel)
                note.hugging(.horizontal)
                let header = UIStackView(.horizontal, spacing: 8, alignment: .firstBaseline, [
                    UILabel(family.displayName, font: .preferred(.subheadline, weight: .semibold), lines: 0), SpacerView(), note,
                ])
                stack.addArrangedSubview(UIStackView(.vertical, spacing: 6, [header, host]))
                families.append((family, host, note))
            }
        }
        stack.addArrangedSubview(props(component))
        if let slot = ComponentSamples.slot(name) {
            stack.addArrangedSubview(DisclosureView(title: "Sample slot", content: codeText(String(decoding: slot.data(pretty: true), as: UTF8.self))))
        }
    }

    override func updateProperties() {
        super.updateProperties()
        guard let spec else { return }
        let data = self.data
        for (family, host, note) in families {
            host.update(FramedSurface(spec: spec, family: family, appearance: appearance, data: data))
            note.text = levelNote(family)
        }
    }

    /// The sample's `$doc` values stay, since your Pi may have none of the same names.
    private var data: SurfaceData {
        let sample = ComponentSamples.data
        guard liveData else { return sample }
        return SurfaceData(native: store.surfaceData.native, doc: sample.doc.merging(store.surfaceData.doc) { $1 })
    }

    /// Whether the agent may use the component there at the current design level.
    private func levelNote(_ family: SurfaceFamily) -> String {
        let level = store.dial.level(family)
        if name == "Custom", level.customNodeBudget == 0 { return "Not at level \(level.rawValue)" }
        if level == .template, !(GenerativityDial.presets[family] ?? []).contains(where: { $0.contains(name) }) { return "In no level 0 preset" }
        return "Level \(level.rawValue) · \(level.name)"
    }

    private func props(_ component: ComponentDef) -> UIView {
        var views: [UIView] = [UILabel("Props", font: .preferredFont(forTextStyle: .headline))]
        for prop in component.props {
            var badges: [UIView] = [UILabel(prop.name, font: .monospaced(.subheadline, weight: prop.required ? .semibold : .regular))]
            if prop.required { badges.append(UILabel("required", font: .preferredFont(forTextStyle: .caption2), color: .systemOrange)) }
            if prop.bindable { badges.append(UILabel("$ bindable", font: .preferredFont(forTextStyle: .caption2), color: .systemBlue)) }
            badges.append(SpacerView())
            var lines: [UIView] = [
                UIStackView(.horizontal, spacing: 6, alignment: .firstBaseline, badges),
                UILabel(prop.type.summary, font: .monospaced(.caption1), color: .secondaryLabel, lines: 0),
            ]
            if !prop.help.isEmpty { lines.append(UILabel(prop.help, font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel, lines: 0)) }
            views.append(UIStackView(.vertical, spacing: 2, lines))
        }
        return UIStackView(.vertical, spacing: 8, views)
    }
}
