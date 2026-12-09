import UIKit
import WebKit

/// Pi's own browser, for links when Settings › Links › Open links in is Pi. It is a route on the chat's stack, so it slides
/// in from the right and the edge swipe goes back to the conversation; the page's own swipe navigation is off so that
/// edge stays the stack's.
final class BrowserViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    let store: ChatStore
    let url: URL
    private weak var router: ChatRouter?
    private let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
    private let progress = UIProgressView(progressViewStyle: .bar)
    private let progressBar = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private var observations: [NSKeyValueObservation] = []
    /// Why the last load failed; nil while loading or once it worked.
    private var failure: String? { didSet { updateState() } }
    private lazy var stopItem = UIBarButtonItem(title: "Stop", image: UIImage(systemName: "xmark"), primaryAction: UIAction { [weak self] _ in
        self?.webView.stopLoading()
    })
    private lazy var reloadItem = UIBarButtonItem(title: "Reload", image: UIImage(systemName: "arrow.clockwise"), primaryAction: UIAction { [weak self] _ in
        self?.reload()
    })
    private lazy var backItem = UIBarButtonItem(title: "Back", image: UIImage(systemName: "chevron.backward"), primaryAction: UIAction { [weak self] _ in
        self?.webView.goBack()
    })
    private lazy var forwardItem = UIBarButtonItem(title: "Forward", image: UIImage(systemName: "chevron.forward"), primaryAction: UIAction { [weak self] _ in
        self?.webView.goForward()
    })
    private lazy var shareItem: UIBarButtonItem = UIBarButtonItem(title: "Share", image: UIImage(systemName: "square.and.arrow.up"), primaryAction: UIAction { [weak self] _ in
        guard let self else { return }
        ShareSheet.present([self.current], from: self, source: self.shareItem)
    })
    private lazy var safariItem = UIBarButtonItem(title: "Open in Default Browser", image: UIImage(systemName: "safari"), primaryAction: UIAction { [weak self] _ in
        guard let self else { return }
        UIApplication.shared.open(self.current)
    })

    /// The links this browser takes: web pages, except Apple Maps', which open the Maps app.
    static func opens(_ url: URL) -> Bool { ChatRouter.opensInApp(url) }

    init(store: ChatStore, router: ChatRouter, url: URL) {
        self.store = store
        self.router = router
        self.url = url
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The page shown, or the link while there is none.
    private var current: URL { webView.url ?? url }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .never
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        view.addFilling(webView)

        // Pages draw under the bar in their own colors, and a light page in dark mode hides the white title: the bar's
        // material spreads up from here, with the loading bar along its bottom edge.
        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progress.translatesAutoresizingMaskIntoConstraints = false
        progressBar.contentView.addSubview(progress)
        view.addSubview(progressBar)
        NSLayoutConstraint.activate([
            progressBar.topAnchor.constraint(equalTo: view.topAnchor),
            progressBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            progressBar.bottomAnchor.constraint(equalTo: progress.bottomAnchor),
            progress.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            progress.leadingAnchor.constraint(equalTo: progressBar.leadingAnchor),
            progress.trailingAnchor.constraint(equalTo: progressBar.trailingAnchor),
        ])

        navigationItem.rightBarButtonItem = reloadItem
        toolbarItems = [backItem, forwardItem, .flexibleSpace(), shareItem, safariItem]

        observations = [watch(\.title), watch(\.url), watch(\.estimatedProgress), watch(\.isLoading), watch(\.canGoBack), watch(\.canGoForward)]
        load(url)
        updateState()
    }

    private func watch<Value>(_ keyPath: KeyPath<WKWebView, Value>) -> NSKeyValueObservation {
        webView.observe(keyPath) { [weak self] _, _ in MainActor.assumeIsolated { self?.updateState() } }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(false, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        navigationController?.setToolbarHidden(true, animated: animated)
    }

    private func updateState() {
        guard isViewLoaded else { return }
        let loading = webView.isLoading
        let title = webView.title ?? ""
        let host = current.host() ?? ""
        navigationItem.title = title.isEmpty ? host : title
        navigationItem.subtitle = title.isEmpty ? nil : host
        progress.setProgress(Float(webView.estimatedProgress), animated: loading && webView.estimatedProgress > 0.1)
        progress.alpha = loading ? 1 : 0
        navigationItem.rightBarButtonItem = loading ? stopItem : reloadItem
        backItem.isEnabled = webView.canGoBack
        forwardItem.isEnabled = webView.canGoForward
        if let failure, !loading {
            var config = UIContentUnavailableConfiguration.pi("Page didn't open", symbol: "wifi.exclamationmark", secondary: failure,
                                                              button: "Try again") { [weak self] in self?.reload() }
            config.background.backgroundColor = .systemBackground
            contentUnavailableConfiguration = config
        } else {
            contentUnavailableConfiguration = nil
        }
    }

    private func reload() {
        load(current)
    }

    /// Loads `target`, keeping why it failed. A load cut short by another (a tap on a link, Stop) is no failure.
    private func load(_ target: URL) {
        failure = nil
        webView.load(URLRequest(url: target))
    }

    private func failed(_ error: any Error) {
        let error = error as NSError
        let interrupted = error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled
            || error.domain == "WebKitErrorDomain" && error.code == 102
        guard !interrupted else { return }
        if error.domain == NSURLErrorDomain, [NSURLErrorBadURL, NSURLErrorUnsupportedURL].contains(error.code) {
            failure = "This link isn't a valid web address."
        } else {
            failure = error.localizedDescription
        }
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        failure = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        failed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        failed(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        failure = "The web page stopped unexpectedly. Try loading it again."
    }

    /// Links a web view can't follow itself: other schemes (mail, phone, apps) go to iOS, as do Apple Maps pages (not a
    /// map a page embeds), and a link that opens a new window (`target="_blank"`) opens in this page, which has no windows.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .allow }
        if !["http", "https", "about", "blob", "data"].contains(url.scheme?.lowercased() ?? "") {
            await UIApplication.shared.open(url)
            return .cancel
        }
        if navigationAction.targetFrame?.isMainFrame != false, url.host()?.lowercased() == "maps.apple.com" {
            await UIApplication.shared.open(url)
            return .cancel
        }
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
            return .cancel
        }
        return .allow
    }

    // MARK: WKUIDelegate

    /// `window.open` from script: in this page too.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }
}
