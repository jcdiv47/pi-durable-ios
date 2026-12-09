import PiAppleTools
import UIKit

/// The app: UIKit's delegate for process-wide events; `SceneDelegate` sets up its one window.
@main
final class PiAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Before launch finishes: background launch handlers, and the notification delegate that receives actions
        // which launched the app.
        BackgroundWork.register()
        if LaunchMode.current == .chat { ChatStore.shared.notifications.configure() }
        adoptRestoredScenes()
        return true
    }

    /// A window restored from before Pi was a UIKit app keeps the scene configuration it was saved with, whose delegate
    /// is SwiftUI's; UIKit doesn't ask `configurationForConnecting` for it again, and it would come up blank. Such a scene
    /// gets a `SceneDelegate` as it connects.
    private func adoptRestoredScenes() {
        NotificationCenter.default.addObserver(self, selector: #selector(sceneWillConnect), name: UIScene.willConnectNotification, object: nil)
    }

    @objc private func sceneWillConnect(_ note: Notification) {
        guard let scene = note.object as? UIWindowScene, !(scene.delegate is SceneDelegate) else { return }
        let delegate = SceneDelegate()
        scene.delegate = delegate
        delegate.connect(scene, urls: [])
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    /// Portrait only. Info.plist lists every orientation (iOS warns otherwise); this is what the app allows.
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        .portrait
    }

    /// Photo search's model download finished (or needs attention) while Pi was suspended or not running.
    /// The files land in staging now; they're compiled when Pi is next open.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == ClipModelDownload.sessionIdentifier else { return completionHandler() }
        nonisolated(unsafe) let completion = completionHandler
        ClipModelDownload.handleEvents { completion() }
    }
}

/// The window: the chat (`ChatRouter`), or in an M0 mode its bare screen. Forwards the scene's phases and the URLs it
/// opens (widget, Live Activity and share extension links) to `ChatStore`.
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var router: ChatRouter?
    private var model: AppModel?
    private var phase = AppScenePhase.background

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        connect(scene, urls: connectionOptions.urlContexts)
    }

    func connect(_ scene: UIWindowScene, urls: Set<UIOpenURLContext>) {
        guard window == nil else { return }
        let window = UIWindow(windowScene: scene)
        if LaunchMode.current == .chat {
            let router = ChatRouter(store: ChatStore.shared)
            self.router = router
            window.rootViewController = router.navigationController
            Task { await ChatStore.shared.ensureStarted() }
        } else {
            let model = AppModel()
            self.model = model
            window.rootViewController = UINavigationController(rootViewController: M0ViewController(model: model))
            Task { await model.start() }
        }
        self.window = window
        window.makeKeyAndVisible()
        open(urls)
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        open(URLContexts)
    }

    private func open(_ contexts: Set<UIOpenURLContext>) {
        guard LaunchMode.current == .chat else { return }
        for url in contexts.map(\.url) {
            if url.host() == "share" { Task { await ChatStore.shared.receiveShares() } }
            if let route = Route(url: url) { router?.show(route) }
        }
    }

    func sceneWillEnterForeground(_ scene: UIScene) { move(to: .inactive) }
    func sceneDidBecomeActive(_ scene: UIScene) { move(to: .active) }
    func sceneWillResignActive(_ scene: UIScene) { move(to: .inactive) }
    func sceneDidEnterBackground(_ scene: UIScene) { move(to: .background) }

    private func move(to new: AppScenePhase) {
        let old = phase
        phase = new
        guard old != new, LaunchMode.current == .chat else { return }
        ChatStore.shared.scenePhaseChanged(from: old, to: new)
    }
}

/// The window's state, as SwiftUI's `ScenePhase` named it.
enum AppScenePhase {
    case active, inactive, background
}

/// What this launch does, from `-PiMode <mode>` (launch arguments land in `UserDefaults`).
enum LaunchMode: String {
    /// The app: conversations, settings, diagnostics (`ChatStore`).
    case chat
    /// M0's bare streaming view; `scripts/m0-check.sh stream` sends one prompt from `PI_PROMPT`.
    case stream
    case capabilities
    case conformance
    case killTestStart = "killtest-start"
    case killTestResume = "killtest-resume"
    case streamKillStart = "streamkill-start"
    case streamKillResume = "streamkill-resume"
    case measure
    case intelligenceProbe = "intelligence-probe"

    static let current = UserDefaults.standard.string(forKey: "PiMode").flatMap(LaunchMode.init(rawValue:)) ?? .chat

    /// Reports this mode writes to `Documents/m0/`, cleared at launch so scripts never read a stale one.
    var reports: [String] {
        switch self {
        case .chat: []
        case .stream: ["stream.json"]
        case .capabilities: ["capabilities.json"]
        case .conformance: ["conformance.json"]
        case .killTestStart: ["killtest-start.jsonl", "killtest-result.json"]
        case .killTestResume: ["killtest-resume.jsonl", "killtest-result.json"]
        case .streamKillStart: ["streamkill-start.jsonl", "streamkill-result.json"]
        case .streamKillResume: ["streamkill-resume.jsonl", "streamkill-result.json"]
        case .measure: ["metrics.json"]
        case .intelligenceProbe: ["intelligence-probe.json"]
        }
    }
}
