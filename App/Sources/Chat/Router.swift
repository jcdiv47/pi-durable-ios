import UIKit

enum Route: Hashable {
    case conversation(Int)
    case settings
    case archived
    case diagnostics
    case surfaces
    case surface(String)
    case schedules
    case gallery
    case component(String)
    case tuning
    /// The chat's own components (`ChatComponentsGalleryViewController`), drawn with `PiDesign`.
    case chatComponents
    /// Settings › Alarms & Timers, also where a timer's Live Activity opens.
    case alarms
    /// A link, when links open in Pi (`BrowserViewController`).
    case browser(URL)
    /// Talk to Pi (`VoiceViewController`), `pidurable://voice`: in a new conversation, or `continuing` one.
    case voice(continuing: Int?)

    /// `pidurable://conversation/<id>` (widget and Live Activity taps), `pidurable://widgets`, `pidurable://tasks`,
    /// `pidurable://settings`, `pidurable://alarms`, `pidurable://voice`.
    /// `pidurable://share/<id>` is no route: the share extension's item goes through `ChatStore.receiveShares`.
    init?(url: URL) {
        guard url.scheme == "pidurable" else { return nil }
        switch url.host() {
        case "conversation": guard let id = Int(url.lastPathComponent) else { return nil }; self = .conversation(id)
        case "widgets": self = .surfaces
        case "tasks": self = .schedules
        case "settings": self = .settings
        case "alarms": self = .alarms
        case "voice": self = .voice(continuing: nil)
        default: return nil
        }
    }
}

/// The chat's navigation: a stack of screens over the conversation list, one per `Route`. Screens push and pop through
/// it, and every link in the chat opens through `openLink`.
@MainActor
final class ChatRouter {
    /// The router of the app's one window, for views that open links and have no router of their own.
    private(set) static weak var current: ChatRouter?

    let store: ChatStore
    let navigationController: ChatNavigationController
    private let routeOf = NSMapTable<UIViewController, RouteBox>.weakToStrongObjects()

    init(store: ChatStore) {
        self.store = store
        navigationController = ChatNavigationController(store: store)
        navigationController.router = self
        navigationController.viewControllers = [ConversationListViewController(store: store, router: self)]
        Self.current = self
    }

    /// The routes on the stack, bottom first (the list is no route).
    var routes: [Route] { navigationController.viewControllers.compactMap { routeOf.object(forKey: $0)?.route } }

    func route(of controller: UIViewController) -> Route? { routeOf.object(forKey: controller)?.route }

    func push(_ route: Route, animated: Bool = true) {
        navigationController.pushViewController(make(route), animated: animated)
    }

    /// Only `route` over the list (a deep link, a notification): `path = [route]`.
    func show(_ route: Route, animated: Bool = true) {
        setRoutes([route], animated: animated)
    }

    /// Replaces the stack, keeping the screens that stay in place.
    func setRoutes(_ routes: [Route], animated: Bool = true) {
        let stack = navigationController.viewControllers
        var controllers: [UIViewController] = stack.first.map { [$0] } ?? []
        var reusing = true
        for (index, route) in routes.enumerated() {
            let existing = stack[safe: index + 1]
            if reusing, let existing, self.route(of: existing) == route {
                controllers.append(existing)
            } else {
                reusing = false
                controllers.append(make(route))
            }
        }
        navigationController.dismissPresentedIfNeeded()
        navigationController.setViewControllers(controllers, animated: animated)
    }

    /// Pops `route` if it's the top screen (a conversation that was archived or deleted leaves).
    func pop(_ route: Route, animated: Bool = true) {
        guard let top = navigationController.topViewController, self.route(of: top) == route else { return }
        navigationController.popViewController(animated: animated)
    }

    func pop(animated: Bool = true) {
        navigationController.popViewController(animated: animated)
    }

    /// A link from the chat (Markdown, cards, attachments): in Pi's browser when Settings says so, else the system's.
    func open(_ url: URL) {
        if store.openLinksInApp, Self.opensInApp(url) {
            push(.browser(url))
        } else {
            UIApplication.shared.open(url)
        }
    }

    /// `open` on the window's router; the system's handler before there is one.
    static func openLink(_ url: URL) {
        if let current { current.open(url) } else { UIApplication.shared.open(url) }
    }

    /// The links Pi's browser takes: web pages, except Apple Maps', which open the Maps app.
    static func opensInApp(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased()) && url.host()?.lowercased() != "maps.apple.com"
    }

    private func make(_ route: Route) -> UIViewController {
        let controller: UIViewController = switch route {
        case let .conversation(id): ConversationViewController(store: store, router: self, conversationId: id)
        case .settings: SettingsViewController(store: store, router: self)
        case .archived: ArchivedConversationsViewController(store: store, router: self)
        case .diagnostics: DiagnosticsViewController(store: store, router: self)
        case .surfaces: SurfacesViewController(store: store, router: self)
        case let .surface(publishedId): SurfaceDetailViewController(store: store, router: self, publishedId: publishedId)
        case .schedules: SchedulesViewController(store: store, router: self)
        case .gallery: GalleryViewController(store: store, router: self)
        case let .component(name): ComponentDetailViewController(store: store, router: self, name: name)
        case .tuning: TuningViewController(store: store, router: self)
        case .chatComponents: ChatComponentsGalleryViewController(store: store, router: self)
        case .alarms: AlarmsViewController(store: store, router: self)
        case let .browser(url): BrowserViewController(store: store, router: self, url: url)
        case let .voice(continuing): VoiceViewController(store: store, router: self, continuing: continuing)
        }
        routeOf.setObject(RouteBox(route), forKey: controller)
        return controller
    }

    private final class RouteBox {
        let route: Route
        init(_ route: Route) { self.route = route }
    }
}

/// The window's navigation controller. Takes `ChatStore.pendingRoute` (from notifications and intents, which may arrive
/// before the window exists) and presents the oldest approval the user hasn't set aside, as a sheet that comes back for
/// the next one.
final class ChatNavigationController: UINavigationController, UIAdaptivePresentationControllerDelegate {
    let store: ChatStore
    weak var router: ChatRouter?
    /// Requests the user set aside with Later or by swiping the sheet away.
    private var approvalDismissed: Set<Int> = []
    private weak var approvalSheet: UIViewController?
    private var shownApproval: Int?
    /// The sheet is going away; the next one waits until it's gone.
    private var dismissingApproval = false
    private var syncScheduled = false

    init(store: ChatStore) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
        navigationBar.prefersLargeTitles = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateProperties() {
        super.updateProperties()
        // Read here so a change calls this again.
        let route = store.pendingRoute
        let approval = store.approvals.first { !approvalDismissed.contains($0.id) }?.id
        if route != nil || approval != shownApproval { scheduleSync() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        scheduleSync()
    }

    private func scheduleSync() {
        guard !syncScheduled else { return }
        syncScheduled = true
        Task { @MainActor in
            syncScheduled = false
            sync()
        }
    }

    private func sync() {
        guard view.window != nil, !dismissingApproval else { return }
        if let route = store.pendingRoute {
            store.pendingRoute = nil
            router?.show(route)
        }
        let next = store.approvals.first { !approvalDismissed.contains($0.id) }
        guard next?.id != shownApproval || (next != nil && approvalSheet == nil) else { return }
        let present = { [weak self] in
            guard let self else { return }
            self.shownApproval = next?.id
            guard let request = next, let router = self.router else { return }
            let sheet = ApprovalSheetController(store: self.store, router: router, request: request) { [weak self] in
                self?.setAside(request.id)
            }
            let navigation = UINavigationController(rootViewController: sheet)
            navigation.presentationController?.delegate = self
            navigation.sheetPresentationController?.detents = [.medium(), .large()]
            self.approvalSheet = navigation
            self.topPresented.present(navigation, animated: true)
        }
        if let approvalSheet, let presenting = approvalSheet.presentingViewController {
            // Once it's gone, the approvals as they are then decide what comes next.
            self.approvalSheet = nil
            shownApproval = nil
            dismissingApproval = true
            presenting.dismiss(animated: true) { [weak self] in
                self?.dismissingApproval = false
                self?.sync()
            }
        } else {
            approvalSheet = nil
            present()
        }
    }

    private func setAside(_ id: Int) {
        approvalDismissed.insert(id)
        setNeedsUpdateProperties()
    }

    /// The sheet was swiped away: set aside like Later.
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard presentationController.presentedViewController === approvalSheet, let shownApproval else { return }
        approvalSheet = nil
        self.shownApproval = nil
        setAside(shownApproval)
    }

    /// Before a deep link replaces the stack: what's presented over it goes, except the approval sheet.
    func dismissPresentedIfNeeded() {
        guard let presented = presentedViewController, presented !== approvalSheet, !presented.isBeingDismissed else { return }
        dismiss(animated: false)
    }
}
