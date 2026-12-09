import PiUI
import UIKit

/// Surfaces on the Home Screen and Lock Screen, and the generativity dial (a debug setting).
final class SurfacesViewController: FormViewController {
    let store: ChatStore
    private weak var router: ChatRouter?
    private let refresh = UIRefreshControl()

    init(store: ChatStore, router: ChatRouter) {
        self.store = store
        self.router = router
        super.init(appearance: .insetGrouped)
        title = "Widgets"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        refresh.on(.valueChanged) { [weak self] in
            guard let self else { return }
            Task {
                await self.store.refreshPublished()
                await self.store.refreshSurfaceData(force: true)
                self.refresh.endRefreshing()
            }
        }
        collectionView.refreshControl = refresh
        // The thumbnails follow the appearance.
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (controller: SurfacesViewController, _) in controller.reload() }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // The thumbnails draw native and $doc values too.
        Task {
            await store.refreshPublished()
            await store.refreshSurfaceData()
        }
    }

    override func sections() -> [FormSection] {
        [published, tools, dial]
    }

    private var published: FormSection {
        var rows: [FormRow] = []
        if store.published.isEmpty {
            rows.append(.custom(id: "empty", make: { [store] () -> UIStackView in
                let text = UILabel("Nothing published yet. Ask Pi to design a widget, then add the Pi widget to your Home Screen or Lock Screen and choose it in the widget's settings.",
                                   font: .preferredFont(forTextStyle: .callout), color: .secondaryLabel, lines: 0)
                let button = UIButton.glass("Design a Widget", symbol: "square.and.pencil", prominent: true) {
                    Task { await store.compose("Make a Home Screen widget that shows ") }
                }
                let stack = UIStackView(.vertical, spacing: 12, alignment: .leading, [text, button])
                stack.isLayoutMarginsRelativeArrangement = true
                stack.directionalLayoutMargins = .init(top: 4, leading: 0, bottom: 4, trailing: 0)
                return stack
            }))
        }
        let data = store.surfaceData
        let appearance: SurfaceAppearance = traitCollection.userInterfaceStyle == .dark ? .dark : .light
        for entry in store.published {
            let remove = UIContextualAction(style: .destructive, title: "Remove") { [store] _, _, done in
                Task { await store.unpublish(entry.publishedId) }
                done(true)
            }
            remove.image = UIImage(systemName: "rectangle.badge.minus")
            rows.append(FormRow.custom(id: "published.\(entry.publishedId)", action: { [weak self] in self?.router?.push(.surface(entry.publishedId)) },
                                       make: { PublishedRowView() }, update: { $0.set(entry, data: data, appearance: appearance) })
                .swipe([remove]))
        }
        return FormSection(header: "Published", rows: rows)
    }

    private var tools: FormSection {
        FormSection(id: "tools", footer: "Every component Pi can use, in each size, and what the log of Pi's designs says about the levels below. Chat Components shows the pieces the conversation itself is drawn with.", rows: [
            .navigation("Component Gallery", icon: FormIcon("square.grid.3x3.fill", .systemBlue)) { [weak self] in self?.router?.push(.gallery) },
            .navigation("Design Tuning", icon: FormIcon("slider.horizontal.3", .systemGray)) { [weak self] in self?.router?.push(.tuning) },
            .navigation("Chat Components", icon: FormIcon("bubble.left.and.text.bubble.right.fill", .systemIndigo)) { [weak self] in
                self?.router?.push(.chatComponents)
            },
        ])
    }

    private var dial: FormSection {
        let dial = store.dial
        var rows: [FormRow] = SurfaceFamily.allCases.map { family in
            let level = dial.level(family)
            let changed = level != GenerativityDial.defaults[family]
            return .custom(id: "dial.\(family.rawValue)", make: { DialRowView() }, update: { [weak self] view in
                view.set(family: family, level: level, changed: changed) { level in self?.store.dial.set(level, for: family) }
            })
        }
        rows.append(FormRow.button("Reset to defaults") { [weak self] in self?.store.dial = GenerativityDial() }.enabled(dial != GenerativityDial()))
        return FormSection(header: "Design level (debug)",
                           footer: "How freely Pi designs each surface: 0 picks a preset, 1 arranges components, 2 adds small custom layouts, 3 builds custom layouts. Applies from the next tool call; published widgets keep their design.",
                           rows: rows)
    }
}

/// A published widget: how it looks (its first Home Screen size, drawn small), its title, and where it can go.
private final class PublishedRowView: UIView {
    private static let height: CGFloat = 64
    private let thumbnail = UIView()
    private let title = UILabel(font: .preferredFont(forTextStyle: .headline), lines: 0)
    private let summary = UILabel(font: .preferredFont(forTextStyle: .footnote), color: .secondaryLabel, lines: 0)
    private let version = UILabel(font: .preferredFont(forTextStyle: .caption1), color: .tertiaryLabel, lines: 0)
    private var thumbnailWidth: NSLayoutConstraint!
    private var shown: (id: String, version: Int, family: SurfaceFamily?)?
    private var host: HostingView?

    init() {
        super.init(frame: .zero)
        thumbnail.translatesAutoresizingMaskIntoConstraints = false
        thumbnailWidth = thumbnail.widthAnchor.constraint(equalToConstant: 44)
        NSLayoutConstraint.activate([thumbnailWidth, thumbnail.heightAnchor.constraint(equalToConstant: Self.height)])
        let text = UIStackView(.vertical, spacing: 3, [title, summary, version])
        addSubview(UIStackView(.horizontal, spacing: 14, alignment: .center, [thumbnail, text]), insets: .init(top: 4, leading: 0, bottom: 4, trailing: 0))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ entry: PublishedEntry, data: SurfaceData, appearance: SurfaceAppearance) {
        let families = entry.families.compactMap(SurfaceFamily.init(rawValue:))
        title.text = entry.title
        summary.text = Self.summary(families)
        let published = Date(timeIntervalSince1970: entry.publishedAt / 1000)
        version.text = "Version \(entry.version) · \(published.formatted(.relative(presentation: .named)))"
        let family = families.first { !$0.isAccessory && $0 != .card }
        let surface = family == nil ? nil : SurfaceStore.shared?.surface(entry.publishedId)
        if let family, let surface {
            let size = family.size
            let scale = Self.height / size.height
            let view = FramedSurface(spec: surface.parsed, family: family, appearance: appearance, data: data)
            if let host, shown?.id == entry.publishedId, shown?.family == family {
                host.update(view)
            } else {
                thumbnail.subviews.forEach { $0.removeFromSuperview() }
                let host = HostingView(view, sizing: [])
                host.isUserInteractionEnabled = false
                host.accessibilityElementsHidden = true
                // Drawn at its real size, then scaled down from the top leading corner.
                host.layer.anchorPoint = .zero
                host.frame = CGRect(origin: .zero, size: size)
                host.transform = CGAffineTransform(scaleX: scale, y: scale)
                thumbnail.addSubview(host)
                let border = UIView(frame: CGRect(x: 0, y: 0, width: size.width * scale, height: Self.height))
                border.isUserInteractionEnabled = false
                border.layer.cornerRadius = 24 * scale
                border.layer.cornerCurve = .continuous
                border.layer.borderWidth = 0.5
                border.layer.borderColor = UIColor.separator.resolvedColor(with: traitCollection).cgColor
                thumbnail.addSubview(border)
                self.host = host
            }
            thumbnailWidth.constant = size.width * scale
        } else {
            thumbnail.subviews.forEach { $0.removeFromSuperview() }
            host = nil
            let icon = SettingsIconView(symbol: "lock.rectangle", tint: .systemIndigo, size: 44)
            icon.translatesAutoresizingMaskIntoConstraints = false
            thumbnail.addSubview(icon)
            NSLayoutConstraint.activate([icon.centerXAnchor.constraint(equalTo: thumbnail.centerXAnchor), icon.centerYAnchor.constraint(equalTo: thumbnail.centerYAnchor)])
            thumbnailWidth.constant = 44
        }
        shown = (entry.publishedId, entry.version, family)
    }

    /// "Home Screen: small, medium · Lock Screen" rather than every family's full name.
    private static func summary(_ families: [SurfaceFamily]) -> String {
        let home = families.filter { !$0.isAccessory && $0 != .card }.map { $0.displayName.replacingOccurrences(of: "Home Screen ", with: "") }
        var parts: [String] = []
        if !home.isEmpty { parts.append("Home Screen: \(home.joined(separator: ", "))") }
        if families.contains(where: \.isAccessory) { parts.append("Lock Screen") }
        return parts.joined(separator: " · ")
    }
}

/// A family's design level: its name, "Default …" in orange when changed, and a pop-up menu of the levels.
private final class DialRowView: UIView {
    private let name = UILabel(lines: 0)
    private let defaultLabel = UILabel(font: .preferredFont(forTextStyle: .caption2), color: .systemOrange)
    private let button: UIButton = {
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
        let label = UIStackView(.vertical, spacing: 2, [name, defaultLabel])
        addFilling(UIStackView(.horizontal, spacing: 12, alignment: .center, [label, SpacerView(), button]))
        heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(family: SurfaceFamily, level: DialLevel, changed: Bool, select: @escaping @MainActor (DialLevel) -> Void) {
        name.text = family.displayName
        defaultLabel.text = "Default \(GenerativityDial.defaults[family]?.name ?? "")"
        defaultLabel.isHidden = !changed
        let title = "\(level.rawValue) · \(level.name)"
        button.configuration?.title = title
        button.accessibilityLabel = family.displayName
        button.accessibilityValue = title
        button.menu = UIMenu(options: .singleSelection, children: DialLevel.allCases.map { option in
            UIAction(title: "\(option.rawValue) · \(option.name)", state: option == level ? .on : .off) { _ in select(option) }
        })
    }
}

/// One published surface as each of its families shows it, in light, dark and tinted.
final class SurfaceDetailViewController: ScrollStackViewController {
    let store: ChatStore
    let publishedId: String
    private weak var router: ChatRouter?
    private var appearance = SurfaceAppearance.light { didSet { setNeedsUpdateProperties() } }
    private var surface: PublishedSurface?
    private var hosts: [SurfaceFamily: HostingView] = [:]

    init(store: ChatStore, router: ChatRouter, publishedId: String) {
        self.store = store
        self.router = router
        self.publishedId = publishedId
        super.init(nibName: nil, bundle: nil)
        title = "Widget"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        surface = SurfaceStore.shared?.surface(publishedId)
        guard let surface else {
            contentUnavailableConfiguration = UIContentUnavailableConfiguration.pi("Not published", symbol: "rectangle.dashed")
            return
        }
        let spec = surface.parsed
        title = spec.title
        stack.addArrangedSubview(AppearancePicker(selected: appearance) { [weak self] in self?.appearance = $0 })
        for family in spec.families {
            let host = HostingView(FramedSurface(spec: spec, family: family, appearance: appearance, data: store.surfaceData))
            hosts[family] = host
            let name = UILabel(family.displayName, font: .preferred(.subheadline, weight: .semibold), lines: 0)
            stack.addArrangedSubview(UIStackView(.vertical, spacing: 6, [name, host]))
        }
        let open = UIButton.plain("Open the conversation", symbol: "bubble.left") { [weak self] in
            self?.router?.push(.conversation(surface.conversationId))
        }
        let remove = UIButton.plain("Remove from widgets", symbol: "rectangle.badge.minus", color: .systemRed) { [weak self] in
            guard let self else { return }
            Task {
                await self.store.unpublish(self.publishedId)
                self.router?.pop()
            }
        }
        for button in [open, remove] { button.contentHorizontalAlignment = .leading }
        stack.addArrangedSubview(open)
        stack.addArrangedSubview(remove)
        stack.addArrangedSubview(DisclosureView(title: "Spec (version \(surface.version))",
                                                content: codeText(String(decoding: surface.spec.data(pretty: true), as: UTF8.self))))
        Task { await store.refreshSurfaceData(force: true) }
    }

    override func updateProperties() {
        super.updateProperties()
        guard let spec = surface?.parsed else { return }
        let data = store.surfaceData
        for (family, host) in hosts {
            host.update(FramedSurface(spec: spec, family: family, appearance: appearance, data: data))
        }
    }
}
