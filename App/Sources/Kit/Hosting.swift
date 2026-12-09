import PiUI
import SwiftUI
import UIKit

// SwiftUI inside the UIKit app, for what has to stay SwiftUI: PiUI's surface renderer (the widgets and App Intents
// snippets draw the same surfaces, and WidgetKit only takes SwiftUI) and Swift Charts. Everything else is UIKit.

/// A SwiftUI view in a UIKit layout, sized to its content. Its links open like the chat's.
final class HostingView: UIView {
    private let controller: UIHostingController<AnyView>

    init(_ content: some View, sizing: UIHostingControllerSizingOptions = [.intrinsicContentSize]) {
        controller = UIHostingController(rootView: Self.wrap(content))
        controller.sizingOptions = sizing
        controller.view.backgroundColor = .clear
        controller.safeAreaRegions = []
        super.init(frame: .zero)
        addFilling(controller.view)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(_ content: some View) {
        controller.rootView = Self.wrap(content)
    }

    private static func wrap(_ content: some View) -> AnyView {
        AnyView(content.environment(\.openURL, OpenURLAction { url in
            ChatRouter.openLink(url)
            return .handled
        }))
    }

    /// The hosting controller joins the screen's controller while on screen, as UIKit expects of child controllers.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, controller.parent == nil, let parent = owningViewController {
            parent.addChild(controller)
            controller.didMove(toParent: parent)
        } else if window == nil, controller.parent != nil {
            controller.willMove(toParent: nil)
            controller.removeFromParent()
        }
    }
}

/// A surface drawn in the chat (PiUI's `FramedSurface`): a card as is, filling the column; a widget in each of its
/// families, side by side in a row that scrolls sideways, each named under it.
final class SurfaceStripView: UIView {
    let store: ChatStore
    private(set) var surface: SurfaceRef
    private var hosts: [SurfaceFamily: HostingView] = [:]
    private let scroll = UIScrollView()
    private let row = UIStackView(.horizontal, spacing: 10, alignment: .top)
    private var shownFamilies: [SurfaceFamily] = []

    init(surface: SurfaceRef, store: ChatStore) {
        self.surface = surface
        self.store = store
        super.init(frame: .zero)
        scroll.showsHorizontalScrollIndicator = false
        scroll.clipsToBounds = false
        scroll.addSubview(row, pinnedTo: scroll.contentLayoutGuide)
        row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor).isActive = true
        accessibilityIdentifier = "surface.\(surface.id)"
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: SurfaceStripView, _) in view.setNeedsUpdateProperties() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ surface: SurfaceRef) {
        guard surface != self.surface else { return }
        self.surface = surface
        accessibilityIdentifier = "surface.\(surface.id)"
        setNeedsUpdateProperties()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { Task { await store.refreshSurfaceData() } }
    }

    override func updateProperties() {
        super.updateProperties()
        let spec = surface.parsed
        let data = store.surfaceData
        let appearance: SurfaceAppearance = traitCollection.userInterfaceStyle == .dark ? .dark : .light
        let families = spec.families
        if families != shownFamilies {
            shownFamilies = families
            subviews.forEach { $0.removeFromSuperview() }
            row.arrangedSubviews.forEach { $0.removeFromSuperview() }
            hosts = [:]
            if families == [.card] {
                let host = HostingView(FramedSurface(spec: spec, family: .card, appearance: appearance, data: data, fill: true))
                host.setContentHuggingPriority(.defaultLow, for: .horizontal)
                hosts[.card] = host
                addFilling(host)
            } else {
                for family in families {
                    let host = HostingView(FramedSurface(spec: spec, family: family, appearance: appearance, data: data))
                    hosts[family] = host
                    var views: [UIView] = [host]
                    if family != .card {
                        views.append(UILabel(family.displayName, font: .preferredFont(forTextStyle: .caption2), color: .secondaryLabel))
                    }
                    row.addArrangedSubview(UIStackView(.vertical, spacing: 4, alignment: .leading, views))
                }
                addFilling(scroll)
                let height = scroll.heightAnchor.constraint(equalTo: row.heightAnchor)
                height.isActive = true
            }
        } else {
            for family in families {
                hosts[family]?.update(FramedSurface(spec: spec, family: family, appearance: appearance, data: data, fill: families == [.card]))
            }
        }
    }
}

// MARK: - Migration bridge (temporary)

/// MIGRATION BRIDGE: a SwiftUI screen that isn't UIKit yet, under the class name its UIKit version takes. Delete once
/// no screen uses it.
class SwiftUIScreen: UIHostingController<AnyView> {
    init(router: ChatRouter, _ content: some View) {
        super.init(rootView: AnyView(content.environment(\.openURL, OpenURLAction { url in
            ChatRouter.openLink(url)
            return .handled
        })))
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

extension ChatRouter {
    /// MIGRATION BRIDGE: the stack as SwiftUI's `NavigationStack` path, for screens that aren't UIKit yet.
    var path: Binding<[Route]> {
        Binding(get: { self.routes }, set: { self.setRoutes($0) })
    }
}
