import AuthenticationServices
import PiRuntime
import UIKit

/// Settings › MCP Servers: the user's servers and the way to add one.
final class MCPServersSettingsViewController: FormViewController {
    let store: ChatStore
    let router: ChatRouter

    init(store: ChatStore, router: ChatRouter) {
        self.store = store
        self.router = router
        super.init()
        title = "MCP Servers"
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func sections() -> [FormSection] {
        let servers: [FormRow] = store.mcpServers.map { server in
            let status = store.mcpStatuses[server.id]
            return .custom(id: "server.\(server.id)", action: { [weak self] in self?.open(server) }, make: { MCPServerRowView() }, update: { row in
                row.set(server: server, status: status)
            })
        }
        let add = FormRow.text("Add Server", symbol: "plus", tint: .tintColor, accessory: .disclosure, id: "add") { [weak self] in self?.open(nil) }
            .identifier("settings.mcp.add")
        return [FormSection(id: "servers", footer: """
            Tools from MCP servers that speak Streamable HTTP. Tokens stay in the Keychain and go only to their server's host; servers that ask you \
            to sign in use OAuth. Pi asks before tools that change things; a server's tool approvals are on its page.
            """, rows: servers + [add])]
    }

    private func open(_ server: MCPServer?) {
        navigationController?.pushViewController(MCPServerViewController(store: store, server: server), animated: true)
    }
}

/// A server in Settings' list: name, host and state.
final class MCPServerRowView: UIView {
    private let dot = UIImageView(symbol: "circle.fill", pointSize: 8)
    private let name = UILabel(nil)
    private let detail = UILabel(font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel)

    init() {
        super.init(frame: .zero)
        dot.isAccessibilityElement = false
        let text = UIStackView(.vertical, spacing: 2, alignment: .leading, [name, detail])
        addFilling(UIStackView(.horizontal, spacing: 8, alignment: .center, [dot, text]))
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(server: MCPServer, status: MCPStatus?) {
        name.text = server.name
        detail.text = Self.detail(server, status)
        dot.tintColor = Self.color(server, status)
        accessibilityLabel = "\(server.name), \(detail.text ?? "")"
    }

    private static func color(_ server: MCPServer, _ status: MCPStatus?) -> UIColor {
        guard server.enabled else { return .systemGray }
        switch status?.state {
        case "ok": return .systemGreen
        case "unreachable": return .systemOrange
        case .some: return .systemRed
        case nil: return .secondaryLabel
        }
    }

    private static func detail(_ server: MCPServer, _ status: MCPStatus?) -> String {
        guard server.enabled else { return "Off" }
        let tools = server.toolCount == 1 ? "1 tool" : "\(server.toolCount) tools"
        switch status?.state {
        case "unreachable": return "Unreachable · \(tools)"
        case "unauthorized": return server.usesOAuth ? "Sign-in needed" : "Token refused"
        case "error": return "Error · \(tools)"
        default: return "\(server.host ?? server.url) · \(tools)"
        }
    }
}

/// Adds a server (`server` nil) or edits one: address, auth (a token, or signing in with OAuth), VPN, and its tools'
/// approvals.
final class MCPServerViewController: FormViewController {
    enum Auth: String, CaseIterable {
        case none, oauth, bearer, header
        var title: String {
            switch self {
            case .none: "None"
            case .oauth: "OAuth sign-in"
            case .bearer: "Bearer token"
            case .header: "Custom header"
            }
        }
        var usesToken: Bool { self == .bearer || self == .header }
    }

    let store: ChatStore
    let server: MCPServer?

    private var name = "" { didSet { reload() } }
    private var url = "" {
        didSet {
            if url != oldValue, !vpnTouched, let host = parsed?.host() { needsVpn = MCPServer.isPrivate(host: host) }
            reload()
        }
    }
    private var auth = Auth.bearer { didSet { reload() } }
    private var header = "X-API-Key" { didSet { reload() } }
    private var token = "" { didSet { reload() } }
    private var needsVpn = true { didSet { reload() } }
    /// Whether the user set "Needs VPN" themselves; until then it follows the URL's host.
    private var vpnTouched = false
    private var enabled = true { didSet { reload() } }
    private var saving = false { didSet { reload() } }
    private var signingIn = false { didSet { reload() } }
    private var signInError: String? { didSet { reload() } }
    /// A new server whose sign-in failed: the screen stays as its edit screen, with the error.
    private var addedID: String? { didSet { reload() } }

    init(store: ChatStore, server: MCPServer?) {
        self.store = store
        self.server = server
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var current: MCPServer? { (server?.id ?? addedID).flatMap { id in store.mcpServers.first { $0.id == id } } }
    private var status: MCPStatus? { current.flatMap { store.mcpStatuses[$0.id] } }
    private var hasToken: Bool { current.map { store.hasKey($0.keyName) } ?? false }
    private var parsed: URL? {
        guard let url = URL(string: url.trimmingCharacters(in: .whitespaces)), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host() != nil else { return nil }
        return url
    }
    private var canSave: Bool {
        guard !saving, parsed != nil, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        if auth == .header, header.trimmingCharacters(in: .whitespaces).isEmpty { return false }
        // A new server with a token needs it; an edited one keeps the saved one. OAuth signs in after saving.
        return !auth.usesToken || !token.isEmpty || hasToken
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        load()
    }

    override func updateProperties() {
        super.updateProperties()
        title = current?.name ?? "Add MCP server"
    }

    override func sections() -> [FormSection] {
        var sections = [
            FormSection(id: "address", footer: "The server's Streamable HTTP endpoint. Servers that only run over stdio need a bridge on another machine first.", rows: [
                IntegrationsUI.field(.textField(id: "name", placeholder: "Home Assistant", text: name) { [weak self] in self?.name = $0 }, label: "Name"),
                IntegrationsUI.field(.textField(id: "url", placeholder: "http://100.64.0.2:8123/api/mcp", text: url, keyboard: .URL, autocapitalization: .none,
                                                autocorrection: false) { [weak self] in self?.url = $0 }, label: "URL", identifier: "mcp.url"),
            ]),
            authSection,
            FormSection(id: "vpn", footer: """
                A server only reachable over Tailscale or sing-box. When it can't be reached and the VPN looks off, Pi warns you in the chat, or with a \
                notification when a scheduled task needed it.
                """, rows: [
                .toggle("Needs VPN", isOn: needsVpn) { [weak self] in
                    self?.needsVpn = $0
                    self?.vpnTouched = true
                },
            ] + (current != nil ? [.toggle("On", isOn: enabled) { [weak self] in self?.enabled = $0 }] : [])),
            FormSection(id: "save", rows: [
                .text(saveTitle, color: .tintColor, accessory: saving ? .spinner : .none, id: "save") { [weak self] in
                    Task { await self?.save() }
                }.enabled(canSave).identifier("mcp.save"),
            ]),
        ]
        guard let current else { return sections }
        sections.append(connectionSection(current))
        if current.usesOAuth { sections.append(signInSection(current)) }
        let prefix = "mcp__\(current.id)__"
        let tools = store.tools.filter { $0.server == current.id }
        if !tools.isEmpty {
            sections.append(FormSection(header: "Tools", footer: "Tools the server marks read-only run without asking; the others ask first.", rows: tools.map { tool in
                MCPToolPolicyRowView.row(store: store, tool: tool, title: String(tool.name.dropFirst(prefix.count)))
            }))
        }
        sections.append(FormSection(id: "remove", rows: [
            .button("Remove server", role: .destructive) { [weak self] in self?.confirmRemove() },
        ]))
        return sections
    }

    private var authSection: FormSection {
        var rows: [FormRow] = [
            .picker("Auth", options: Auth.allCases.map { FormOption(id: $0.rawValue, title: $0.title) }, selection: auth.rawValue) { [weak self] in
                self?.auth = Auth(rawValue: $0) ?? .none
            },
        ]
        if auth == .header {
            rows.append(.textField(id: "header", placeholder: "Header", text: header, autocapitalization: .none, autocorrection: false) { [weak self] in
                self?.header = $0
            })
        }
        if auth.usesToken {
            let placeholder = hasToken ? "Saved; type to replace" : "Token"
            rows.append(IntegrationsUI.field(.textField(id: "token", placeholder: placeholder, text: token, secure: true, autocapitalization: .none,
                                                        autocorrection: false) { [weak self] in self?.token = $0 }, identifier: "mcp.token"))
        }
        let footer: FormText? = switch auth {
        case .bearer: "Sent as “Authorization: Bearer <token>”, only to this URL's host. For Home Assistant, a long-lived access token from your profile."
        case .header: .plain("Sent as “\(header): <token>”, only to this URL's host.")
        case .oauth: """
            For servers that ask you to sign in, such as hosted ones. Pi registers itself with the server's sign-in service, you sign in on its page, \
            and Pi keeps the sign-in fresh. The server must use HTTPS.
            """
        case .none: nil
        }
        return FormSection(id: "auth", footer: footer, rows: rows)
    }

    private func connectionSection(_ current: MCPServer) -> FormSection {
        var rows: [FormRow] = [.value("State", stateText)]
        if let error = status?.error {
            rows.append(IntegrationsUI.selectable(id: "error", text: error, font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel))
        }
        if let date = status?.date {
            rows.append(.value("Checked", date.formatted(date: .omitted, time: .shortened)))
        }
        if let serverName = current.serverName {
            rows.append(.value("Server", serverName))
        }
        rows.append(.button("Check again") { [weak self] in
            guard let self else { return }
            Task { await self.store.refreshMCP([current.id]) }
        }.enabled(current.enabled))
        let footer: FormText? = !store.vpnUp && current.needsVpn ? "No VPN tunnel is up on this iPhone." : nil
        return FormSection(header: "Connection", footer: footer, rows: rows)
    }

    private func signInSection(_ current: MCPServer) -> FormSection {
        let signedIn = store.mcpSignedIn.contains(current.id)
        var rows: [FormRow] = [
            .value("Account", signedIn ? "Signed in" : "Not signed in"),
            .text(signedIn ? "Sign in again" : "Sign in", color: .tintColor, accessory: signingIn ? .spinner : .none, id: "signIn") { [weak self] in
                Task { await self?.signIn(current.id) }
            }.enabled(!signingIn && current.enabled).identifier("mcp.signIn"),
        ]
        if signedIn {
            rows.append(.button("Sign out", role: .destructive) { [weak self] in
                guard let self else { return }
                Task { await self.store.signOutMCP(current.id) }
            }.enabled(!signingIn))
        }
        if let signInError {
            rows.append(IntegrationsUI.selectable(id: "signInError", text: signInError, font: .preferredFont(forTextStyle: .caption1), color: .systemRed))
        }
        return FormSection(header: "Sign-in", footer: """
            Signing out forgets Pi's tokens and its registration with the server. To revoke Pi's access everywhere, remove it in your account on the \
            server's site too.
            """, rows: rows)
    }

    private var stateText: String {
        guard current?.enabled == true else { return "Off" }
        switch status?.state {
        case "ok": return "Connected"
        case "unreachable": return "Unreachable"
        case "unauthorized": return current?.usesOAuth == true ? (current.map { store.mcpSignedIn.contains($0.id) } == true ? "Sign-in refused" : "Not signed in") : "Token refused"
        case "error": return "Error"
        default: return "Not checked yet"
        }
    }

    private var saveTitle: String {
        if current == nil { return auth == .oauth ? "Add and sign in" : "Add and connect" }
        return "Save and connect"
    }

    private func confirmRemove() {
        IntegrationsUI.confirm(
            "Remove \(current?.name ?? "this server")?",
            message: "Its tools and saved token or sign-in are removed. Conversations keep what the tools returned.",
            button: "Remove", from: self
        ) { [weak self] in
            guard let self, let id = self.current?.id else { return }
            Task {
                await self.store.removeMCPServer(id)
                self.navigationController?.popViewController(animated: true)
            }
        }
    }

    private func load() {
        guard let server = current else { return }
        name = server.name
        url = server.url
        switch server.authHeader?.lowercased() {
        case nil: auth = server.usesOAuth ? .oauth : .none
        case "authorization": auth = .bearer
        default:
            auth = .header
            header = server.authHeader ?? header
        }
        needsVpn = server.needsVpn
        vpnTouched = true
        enabled = server.enabled
    }

    private func save() async {
        guard let parsed else { return }
        saving = true
        defer { saving = false }
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        let id = current?.id ?? MCPServer.id(for: trimmedName, taken: Set(store.mcpServers.map(\.id)))
        var updated = current ?? MCPServer(id: id, name: trimmedName, url: parsed.absoluteString, needsVpn: needsVpn)
        updated.name = trimmedName
        updated.url = parsed.absoluteString
        updated.authHeader = switch auth {
        case .none, .oauth: nil
        case .bearer: "Authorization"
        case .header: header.trimmingCharacters(in: .whitespaces)
        }
        updated.oauth = auth == .oauth ? true : nil
        updated.needsVpn = needsVpn
        updated.enabled = enabled
        let newToken = token
        token = ""
        await store.saveMCPServer(updated, token: newToken.isEmpty ? nil : newToken)
        // An OAuth server that isn't signed in signs in at once, or it has no tools to offer.
        if updated.usesOAuth, updated.enabled, !store.mcpSignedIn.contains(updated.id), !(await signIn(updated.id)) {
            // Stay, as the new server's edit screen, so the error shows and Sign in can be tried again.
            addedID = updated.id
            return
        }
        // A new server's screen becomes its edit screen: go back to the list, where it now shows.
        if server == nil { navigationController?.popViewController(animated: true) }
    }

    /// Whether the user is signed in afterwards; false also when they closed the page.
    @discardableResult
    private func signIn(_ id: String) async -> Bool {
        // The page shows over this screen's window (or the app's, if the screen has left it).
        guard let anchor = view.window ?? UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return false }
        signingIn = true
        signInError = nil
        defer { signingIn = false }
        do {
            try await store.signInMCP(id, anchor: anchor)
            return true
        } catch ASWebAuthenticationSessionError.canceledLogin {
            // The user closed the page.
        } catch {
            signInError = String(describing: error)
        }
        return false
    }
}

/// An MCP tool's approval policy: its name without the server prefix, the description's first line, and Allow, Ask or
/// Never in a menu (Ask in orange).
final class MCPToolPolicyRowView: UIView {
    private let name = UILabel(font: .monospaced(.body))
    private let detail = UILabel(font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel)
    private let policy: UIButton = {
        var config = UIButton.Configuration.plain()
        config.indicator = .popup
        config.contentInsets = .zero
        let button = UIButton(configuration: config)
        button.showsMenuAsPrimaryAction = true
        button.hugging(.horizontal)
        return button
    }()

    init() {
        super.init(frame: .zero)
        name.lineBreakMode = .byTruncatingMiddle
        let text = UIStackView(.vertical, spacing: 2, alignment: .fill, [name, detail])
        addFilling(UIStackView(.horizontal, spacing: 12, alignment: .center, [text, policy]))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The row for `tool` in a form.
    @MainActor
    static func row(store: ChatStore, tool: ToolInfo, title: String) -> FormRow {
        .custom(id: "tool.\(tool.name)", make: { MCPToolPolicyRowView() }, update: { view in view.set(store: store, tool: tool, title: title) })
            .identifier("tool.\(tool.name)")
    }

    func set(store: ChatStore, tool: ToolInfo, title: String) {
        name.text = title
        detail.text = tool.description
        policy.configuration?.title = ToolPolicy.name(tool.policy)
        policy.configuration?.baseForegroundColor = tool.policy == "ask" ? .systemOrange : .secondaryLabel
        policy.accessibilityLabel = title
        policy.accessibilityValue = ToolPolicy.name(tool.policy)
        let name = tool.name
        policy.menu = UIMenu(options: .singleSelection, children: ToolPolicy.all.map { option in
            UIAction(title: ToolPolicy.name(option), subtitle: ToolPolicy.explanation(option), state: option == tool.policy ? .on : .off) { _ in
                Task { await store.setPolicy(option, for: name) }
            }
        })
    }
}
