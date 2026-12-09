import AuthenticationServices
import PiRuntime
import PiSSH
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MIGRATION LEGACY: the SwiftUI versions of Settings › MCP Servers, SSH Hosts, Instructions and Skills, and the
// composer's skill views, moved unchanged so SwiftUI screens not yet migrated keep compiling. The UIKit screens are
// `MCPServersSettingsViewController`, `SSHHostsSettingsViewController`, `InstructionsViewController`,
// `SkillsViewController` and `SkillDetailViewController`. Delete this file once nothing uses these.

// MARK: - MCP servers

/// Settings › MCP Servers: the user's servers and the way to add one.
struct MCPServersSettingsView: View {
    @Bindable var store: ChatStore

    var body: some View {
        Form {
            Section {
                ForEach(store.mcpServers) { server in
                    NavigationLink {
                        MCPServerView(store: store, server: server)
                    } label: {
                        MCPServerRow(server: server, status: store.mcpStatuses[server.id])
                    }
                }
                NavigationLink {
                    MCPServerView(store: store, server: nil)
                } label: {
                    Label("Add Server", systemImage: "plus")
                }
                .accessibilityIdentifier("settings.mcp.add")
            } footer: {
                Text("Tools from MCP servers that speak Streamable HTTP. Tokens stay in the Keychain and go only to their server's host; servers that ask you to sign in use OAuth. Pi asks before tools that change things; a server's tool approvals are on its page.")
            }
        }
        .navigationTitle("MCP Servers")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A server in Settings' list: name, host and state.
struct MCPServerRow: View {
    let server: MCPServer
    let status: MCPStatus?

    var body: some View {
        HStack {
            Image(systemName: "circle.fill")
                .font(.system(size: 8))
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private var color: Color {
        guard server.enabled else { return .gray }
        switch status?.state {
        case "ok": return .green
        case "unreachable": return .orange
        case .some: return .red
        case nil: return .secondary
        }
    }

    private var detail: String {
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
struct MCPServerView: View {
    @Bindable var store: ChatStore
    let server: MCPServer?

    enum Auth: String, CaseIterable, Identifiable {
        case none, oauth, bearer, header
        var id: String { rawValue }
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

    @State private var name = ""
    @State private var url = ""
    @State private var auth = Auth.bearer
    @State private var header = "X-API-Key"
    @State private var token = ""
    @State private var needsVpn = true
    /// Whether the user set "Needs VPN" themselves; until then it follows the URL's host.
    @State private var vpnTouched = false
    @State private var enabled = true
    @State private var saving = false
    @State private var confirmingRemove = false
    @State private var loaded = false
    @State private var signingIn = false
    @State private var signInError: String?
    /// A new server whose sign-in failed: the view stays as its edit view, with the error.
    @State private var addedID: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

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

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name, prompt: Text("Home Assistant"))
                TextField("URL", text: $url, prompt: Text("http://100.64.0.2:8123/api/mcp"))
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: url) {
                        if !vpnTouched, let host = parsed?.host() { needsVpn = MCPServer.isPrivate(host: host) }
                    }
                    .accessibilityIdentifier("mcp.url")
            } footer: {
                Text("The server's Streamable HTTP endpoint. Servers that only run over stdio need a bridge on another machine first.")
            }

            Section {
                Picker("Auth", selection: $auth) {
                    ForEach(Auth.allCases) { Text($0.title).tag($0) }
                }
                if auth == .header {
                    TextField("Header", text: $header)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if auth.usesToken {
                    SecureField(hasToken ? "Saved; type to replace" : "Token", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("mcp.token")
                }
            } footer: {
                if auth == .bearer {
                    Text("Sent as “Authorization: Bearer <token>”, only to this URL's host. For Home Assistant, a long-lived access token from your profile.")
                } else if auth == .header {
                    Text("Sent as “\(header): <token>”, only to this URL's host.")
                } else if auth == .oauth {
                    Text("For servers that ask you to sign in, such as hosted ones. Pi registers itself with the server's sign-in service, you sign in on its page, and Pi keeps the sign-in fresh. The server must use HTTPS.")
                }
            }

            Section {
                Toggle("Needs VPN", isOn: Binding(get: { needsVpn }, set: { needsVpn = $0; vpnTouched = true }))
                if current != nil { Toggle("On", isOn: $enabled) }
            } footer: {
                Text("A server only reachable over Tailscale or sing-box. When it can't be reached and the VPN looks off, Pi warns you in the chat, or with a notification when a scheduled task needed it.")
            }

            Section {
                Button {
                    Task { await save() }
                } label: {
                    if saving { ProgressView() } else { Text(saveTitle) }
                }
                .disabled(!canSave)
                .accessibilityIdentifier("mcp.save")
            }

            if let current {
                Section {
                    LabeledContent("State", value: stateText)
                    if let error = status?.error {
                        Text(error).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    if let date = status?.date {
                        LabeledContent("Checked", value: date.formatted(date: .omitted, time: .shortened))
                    }
                    if let serverName = current.serverName {
                        LabeledContent("Server", value: serverName)
                    }
                    Button("Check again") { Task { await store.refreshMCP([current.id]) } }
                        .disabled(!current.enabled)
                } header: {
                    Text("Connection")
                } footer: {
                    if !store.vpnUp && current.needsVpn { Text("No VPN tunnel is up on this iPhone.") }
                }

                if current.usesOAuth {
                    let signedIn = store.mcpSignedIn.contains(current.id)
                    Section {
                        LabeledContent("Account", value: signedIn ? "Signed in" : "Not signed in")
                        Button {
                            Task { await signIn(current.id) }
                        } label: {
                            if signingIn { ProgressView() } else { Text(signedIn ? "Sign in again" : "Sign in") }
                        }
                        .disabled(signingIn || !current.enabled)
                        .accessibilityIdentifier("mcp.signIn")
                        if signedIn {
                            Button("Sign out", role: .destructive) { Task { await store.signOutMCP(current.id) } }
                                .disabled(signingIn)
                        }
                        if let signInError {
                            Text(signInError).font(.caption).foregroundStyle(.red).textSelection(.enabled)
                        }
                    } header: {
                        Text("Sign-in")
                    } footer: {
                        Text("Signing out forgets Pi's tokens and its registration with the server. To revoke Pi's access everywhere, remove it in your account on the server's site too.")
                    }
                }

                let tools = store.tools.filter { $0.server == current.id }
                if !tools.isEmpty {
                    Section {
                        ForEach(tools) { tool in
                            ToolPolicyPicker(store: store, tool: tool, title: String(tool.name.dropFirst("mcp__\(current.id)__".count)))
                        }
                    } header: {
                        Text("Tools")
                    } footer: {
                        Text("Tools the server marks read-only run without asking; the others ask first.")
                    }
                }

                Section {
                    Button("Remove server", role: .destructive) { confirmingRemove = true }
                }
            }
        }
        .navigationTitle(current?.name ?? "Add MCP server")
        .confirmationDialog("Remove \(current?.name ?? "this server")?", isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                guard let id = current?.id else { return }
                Task {
                    await store.removeMCPServer(id)
                    dismiss()
                }
            }
        } message: {
            Text("Its tools and saved token or sign-in are removed. Conversations keep what the tools returned.")
        }
        .onAppear(perform: load)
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

    private func load() {
        guard !loaded else { return }
        loaded = true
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
            // Stay, as the new server's edit view, so the error shows and Sign in can be tried again.
            addedID = updated.id
            return
        }
        // A new server's view becomes its edit view: go back to the list, where it now shows.
        if server == nil { dismiss() }
    }

    private var saveTitle: String {
        if current == nil { return auth == .oauth ? "Add and sign in" : "Add and connect" }
        return "Save and connect"
    }

    /// Whether the user is signed in afterwards; false also when they closed the page.
    @discardableResult
    private func signIn(_ id: String) async -> Bool {
        signingIn = true
        signInError = nil
        defer { signingIn = false }
        do {
            let anchor = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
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

// MARK: - SSH hosts

/// Settings › SSH Hosts: the machines Pi may run commands on.
struct SSHHostsSettingsView: View {
    @Bindable var store: ChatStore

    var body: some View {
        Form {
            Section {
                ForEach(store.sshHosts) { host in
                    NavigationLink {
                        SSHHostView(store: store, host: host)
                    } label: {
                        SSHHostRow(host: host, hasSecret: store.sshSecretIDs.contains(host.id))
                    }
                }
                NavigationLink {
                    SSHHostView(store: store, host: nil)
                } label: {
                    Label("Add Host", systemImage: "plus")
                }
                .accessibilityIdentifier("settings.ssh.add")
            } footer: {
                Text("Pi runs shell commands on these machines with ssh_exec, and asks you before each one unless you let a host run without asking. Passwords and keys stay in the Keychain on this iPhone.")
            }
        }
        .navigationTitle("SSH Hosts")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct SSHHostRow: View {
    let host: SSHHost
    let hasSecret: Bool

    var body: some View {
        HStack {
            Image(systemName: "circle.fill")
                .font(.system(size: 8))
                .foregroundStyle(!host.enabled ? .gray : ready ? .green : .orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(host.name)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private var ready: Bool { host.hostKey != nil && hasSecret }

    private var detail: String {
        guard host.enabled else { return "Off" }
        if host.hostKey == nil { return "\(host.address) · host key not confirmed" }
        if !hasSecret { return "\(host.address) · no login saved" }
        return host.runWithoutAsking ? "\(host.address) · runs without asking" : host.address
    }
}

/// Adds a host (`host` nil) or edits one: address, login, shell, host key and approvals.
struct SSHHostView: View {
    @Bindable var store: ChatStore
    let host: SSHHost?

    @State private var name = ""
    @State private var address = ""
    @State private var port = "22"
    @State private var user = ""
    @State private var auth = SSHHost.Auth.key
    @State private var password = ""
    /// A key made or imported here, saved with the host.
    @State private var pendingKey: (privateKey: String, publicKey: String, encrypted: Bool)?
    @State private var passphrase = ""
    @State private var shell = SSHHost.Shell.login
    @State private var needsVpn = false
    @State private var vpnTouched = false
    @State private var enabled = true
    @State private var runWithoutAsking = false
    @State private var loaded = false
    /// The host's ID once it is saved: a new host's view becomes its edit view.
    @State private var savedID: String?
    @State private var saving = false
    @State private var error: String?
    @State private var importing = false
    @State private var confirmingReplaceKey = false

    // Host key and test
    @State private var checkingKey = false
    @State private var fetchedKey: String?
    @State private var confirmingKey = false
    @State private var testing = false
    /// The last test: what the machine said, or why it failed.
    @State private var about: SSHAbout?
    @State private var connectionError: String?
    /// What was just copied, for the confirmation in its row.
    @State private var copied: String?
    @State private var confirmingRemove = false
    @Environment(\.dismiss) private var dismiss

    private var current: SSHHost? {
        let id = savedID ?? host?.id
        return id.flatMap { id in store.sshHosts.first { $0.id == id } }
    }
    private var hasSecret: Bool { current.map { store.sshSecretIDs.contains($0.id) } ?? false }
    private var savedKeyLogin: Bool { hasSecret && current?.auth == .key }
    private var publicKey: String? { pendingKey?.publicKey ?? (auth == .key ? current?.publicKey : nil) }
    private var portNumber: Int? { Int(port.trimmingCharacters(in: .whitespaces)).flatMap { (1 ... 65535).contains($0) ? $0 : nil } }
    /// The host as typed, read leniently (a pasted `http://` URL, `user@host:port`).
    private var parsedAddress: (host: String, user: String?, port: Int?)? { SSHHost.parseAddress(address) }
    private var trimmedAddress: String { parsedAddress?.host ?? "" }

    private var canSave: Bool {
        guard !saving, portNumber != nil, !name.trimmingCharacters(in: .whitespaces).isEmpty, !trimmedAddress.isEmpty,
              !(parsedAddress?.user ?? user).trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        if pendingKey?.encrypted == true && passphrase.isEmpty { return false }
        switch auth {
        case .password: return !password.isEmpty || (hasSecret && current?.auth == .password)
        case .key: return pendingKey != nil || savedKeyLogin
        }
    }

    /// Whether Save has anything to save.
    private var hasChanges: Bool {
        guard let current else { return true }
        return name != current.name || trimmedAddress != current.host || portNumber != current.port || user != current.user
            || auth != current.auth || shell != current.shell || needsVpn != current.needsVpn || enabled != current.enabled
            || runWithoutAsking != current.runWithoutAsking || !password.isEmpty || pendingKey != nil
    }

    /// A label on the left, the value typed on the right: the Settings app's layout, two values a line apart.
    private func field(_ label: String, text: Binding<String>, prompt: String, keyboard: UIKeyboardType = .default) -> some View {
        LabeledContent(label) {
            TextField(label, text: text, prompt: Text(prompt))
                .multilineTextAlignment(.trailing)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }

    var body: some View {
        Form {
            if let current { statusSection(current) }

            Section {
                field("Name", text: $name, prompt: "Home server")
                field("Host", text: $address, prompt: "192.168.1.20", keyboard: .URL)
                    .onChange(of: address) {
                        if !vpnTouched { needsVpn = MCPServer.isPrivate(host: trimmedAddress) }
                    }
                    .accessibilityIdentifier("ssh.host")
                field("User", text: $user, prompt: "me")
                    .accessibilityIdentifier("ssh.user")
                field("Port", text: $port, prompt: "22", keyboard: .numberPad)
                if let key = current?.hostKey { hostKeyRow(key) }
            } header: {
                Text("Machine")
            } footer: {
                if current == nil { Text("A name or IP address. A pasted ssh:// or http:// address works too.") }
            }

            loginSection

            Section {
                Picker("Shell", selection: $shell) {
                    ForEach(SSHHost.Shell.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Ask Before Each Command", isOn: Binding(get: { !runWithoutAsking }, set: { runWithoutAsking = !$0 }))
                    .accessibilityIdentifier("ssh.askFirst")
                Toggle("Needs VPN", isOn: Binding(get: { needsVpn }, set: { needsVpn = $0; vpnTouched = true }))
                if current != nil { Toggle("Available to Pi", isOn: $enabled) }
            } header: {
                Text("Commands")
            } footer: {
                Text(runWithoutAsking
                    ? "Pi runs commands here without asking, except in conversations that read web pages or MCP results, which could tell it what to run."
                    : "Pi shows each command in full and waits for you to allow it.")
            }

            if current != nil {
                Section {
                    Button("Remove Host", role: .destructive) { confirmingRemove = true }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    Task { await save() }
                } label: {
                    if saving { ProgressView() } else { Text(current == nil ? "Add" : "Save") }
                }
                .disabled(!canSave || !hasChanges)
                .accessibilityIdentifier("ssh.save")
            }
        }
        .task {
            // The status card says whether the host works right now.
            guard let current, current.enabled, current.hostKey != nil, hasSecret, about == nil, connectionError == nil else { return }
            await test()
        }
        .sensoryFeedback(.success, trigger: copied) { _, new in new != nil }
        .navigationTitle(current?.name ?? "Add SSH Host")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            if case let .success(url) = result { importKey(from: url) }
        }
        .confirmationDialog("Replace the saved key?", isPresented: $confirmingReplaceKey, titleVisibility: .visible) {
            Button("Make a New Key", role: .destructive) { generateKey() }
        } message: {
            Text("The machine still lists the old key in authorized_keys until you remove it there. Add the new one before saving.")
        }
        .alert(keyAlertTitle, isPresented: $confirmingKey, presenting: fetchedKey) { key in
            Button("Trust") {
                guard let id = current?.id else { return }
                Task {
                    await store.trustSSHHostKey(id, key: key)
                    fetchedKey = nil
                    await test()
                }
            }
            Button("Cancel", role: .cancel) { fetchedKey = nil }
        } message: { key in
            Text(keyAlertMessage(key))
        }
        .confirmationDialog("Remove \(current?.name ?? "this host")?", isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                guard let id = current?.id else { return }
                Task {
                    await store.removeSSHHost(id)
                    dismiss()
                }
            }
        } message: {
            Text("Its saved password or key is deleted from this iPhone. A key stays in the machine's authorized_keys until you remove it there.")
        }
        .onAppear(perform: load)
    }

    // MARK: Key

    /// Login: how Pi signs in, and for a key, how to put it on the machine.
    private var loginSection: some View {
        Section {
            Picker("Login", selection: $auth) {
                Text("Key").tag(SSHHost.Auth.key)
                Text("Password").tag(SSHHost.Auth.password)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("ssh.auth")

            if auth == .password {
                LabeledContent("Password") {
                    SecureField("Password", text: $password, prompt: Text(hasSecret && current?.auth == .password ? "Saved" : "Required"))
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .accessibilityIdentifier("ssh.password")
            } else {
                LabeledContent("Key") {
                    Menu {
                        Button("Make a New Key", systemImage: "key") {
                            if savedKeyLogin { confirmingReplaceKey = true } else { generateKey() }
                        }
                        Button("Import from Files", systemImage: "folder") { importing = true }
                        Button("Paste a Private Key", systemImage: "doc.on.clipboard") { pasteKey() }
                    } label: {
                        Text(keyStatus)
                    }
                    .accessibilityIdentifier("ssh.key")
                }
                if pendingKey?.encrypted == true {
                    LabeledContent("Passphrase") {
                        SecureField("Passphrase", text: $passphrase, prompt: Text("Required"))
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                if let publicKey {
                    Menu {
                        Button("Copy Public Key", systemImage: "doc.on.doc") { copy(publicKey, as: "public") }
                        ShareLink(item: publicKey) { Label("Share Public Key", systemImage: "square.and.arrow.up") }
                    } label: {
                        LabeledContent("Public Key") {
                            Text(copied == "public" ? "Copied" : SSHKeys.fingerprint(ofPublicKey: publicKey) ?? "")
                                .font(.caption.monospaced())
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .foregroundStyle(.primary)
                    Button {
                        copy(Self.setupCommand(publicKey), as: "setup")
                    } label: {
                        Label(copied == "setup" ? "Copied. Paste It on the Machine" : "Copy Setup Command",
                              systemImage: copied == "setup" ? "checkmark" : "terminal")
                    }
                    .accessibilityIdentifier("ssh.setupCommand")
                }
            }
        } header: {
            Text("Login")
        } footer: {
            if let error {
                Text(error).foregroundStyle(.red)
            } else if auth == .key, publicKey != nil {
                Text("The setup command adds this key to ~/.ssh/authorized_keys. Paste it into a terminal on the machine.")
            } else if auth == .key {
                Text("Pi can make an Ed25519 key that stays on this iPhone, or use one of yours.")
            }
        }
    }

    private var keyStatus: String {
        if let pendingKey { return pendingKey.encrypted ? "Imported (not saved)" : "New (not saved)" }
        return savedKeyLogin ? "Ed25519" : "Choose…"
    }

    private func copy(_ text: String, as tag: String) {
        UIPasteboard.general.string = text
        copied = tag
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copied == tag { copied = nil }
        }
    }

    static func setupCommand(_ line: String) -> String {
        "mkdir -p ~/.ssh && chmod 700 ~/.ssh && echo '\(line.replacingOccurrences(of: "'", with: ""))' >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
    }

    private func generateKey() {
        let key = SSHKeys.generate(comment: "pi-durable@\(UIDevice.current.name.lowercased().replacingOccurrences(of: " ", with: "-"))")
        pendingKey = (key.privateKey, key.publicKey, false)
        passphrase = ""
        error = nil
    }

    private func pasteKey() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            error = "The clipboard holds no text."
            return
        }
        useKey(text)
    }

    private func importKey(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count < 64_000, let text = String(data: data, encoding: .utf8) else {
            error = "That file isn't a private key."
            return
        }
        useKey(text)
    }

    private func useKey(_ text: String) {
        do {
            let info = try SSHKeys.info(ofPrivateKey: text)
            // An encrypted Ed25519 key is checked on save, with its passphrase; anything else now.
            if info.type != "ssh-ed25519" || !info.encrypted { try SSHKeys.check(privateKey: text, passphrase: nil) }
            pendingKey = (text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n", info.publicKey, info.encrypted)
            passphrase = ""
            error = nil
        } catch {
            self.error = String(describing: error)
        }
    }

    // MARK: Host key

    // MARK: Status

    /// The top of the page: the host, whether it works, and the one thing to do next.
    private func statusSection(_ host: SSHHost) -> some View {
        let status = status(of: host)
        return Section {
            HStack(spacing: 12) {
                Image(systemName: "terminal.fill")
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(status.color.gradient, in: .rect(cornerRadius: 10))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(host.name).font(.headline)
                    Text(host.address)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Label(status.title, systemImage: status.icon)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(status.color)
                        .padding(.top, 2)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)

            if let detail = status.detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if let action = status.action {
                Button {
                    Task { if action == .getKey { await checkHostKey() } else { await test() } }
                } label: {
                    HStack {
                        Text(action == .getKey ? "Get Host Key" : about == nil && connectionError == nil ? "Test Connection" : "Test Again")
                        Spacer()
                        if checkingKey || testing { ProgressView() }
                    }
                }
                .disabled(checkingKey || testing)
                .accessibilityIdentifier(action == .getKey ? "ssh.hostKey" : "ssh.test")
            }
        }
    }

    private enum NextStep { case getKey, test }

    private struct Status {
        var title: String
        var icon: String
        var color: Color
        var detail: String?
        var action: NextStep?
    }

    /// Where the host stands, in the order setting it up goes: on, host key, login, connection.
    private func status(of host: SSHHost) -> Status {
        let vpnHint = host.needsVpn && !store.vpnUp ? " No VPN tunnel is up on this iPhone." : ""
        if !host.enabled {
            return Status(title: "Off", icon: "pause.circle.fill", color: .gray, detail: "Pi can't use this host until you make it available again.")
        }
        if host.hostKey == nil {
            return Status(
                title: "Confirm the host key", icon: "key.horizontal.fill", color: .orange,
                detail: connectionError.map { $0 + vpnHint } ?? "Pi shows the machine's fingerprint before it sends any password or key.",
                action: .getKey
            )
        }
        if !hasSecret {
            return Status(title: "No login saved", icon: "exclamationmark.circle.fill", color: .orange, detail: "Add a key or a password below.")
        }
        if testing && about == nil && connectionError == nil {
            return Status(title: "Connecting…", icon: "ellipsis.circle.fill", color: .secondary, action: .test)
        }
        if let connectionError {
            return Status(title: "Can't connect", icon: "xmark.circle.fill", color: .red, detail: connectionError + vpnHint, action: .test)
        }
        if let about {
            let shell = about.shell.map { "login shell \(($0 as NSString).lastPathComponent)" }
            let detail = [about.hostname, about.system, shell].compactMap { $0 }.joined(separator: " · ")
            return Status(title: "Connected", icon: "checkmark.circle.fill", color: .green, detail: detail.isEmpty ? nil : detail, action: .test)
        }
        return Status(title: "Ready", icon: "checkmark.circle", color: .green, action: .test)
    }

    /// The pinned host key, in the Machine section; its menu checks it again.
    private func hostKeyRow(_ key: String) -> some View {
        Menu {
            Button("Check Host Key Again", systemImage: "arrow.clockwise") { Task { await checkHostKey() } }
            Button("Copy Fingerprint", systemImage: "doc.on.doc") { copy(SSHKeys.fingerprint(ofPublicKey: key) ?? "", as: "fingerprint") }
        } label: {
            LabeledContent("Host Key") {
                Text(copied == "fingerprint" ? "Copied" : "\(SSHKeys.typeName(ofPublicKey: key)) \(SSHKeys.fingerprint(ofPublicKey: key) ?? "?")")
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .foregroundStyle(.primary)
    }

    private var keyAlertTitle: String {
        guard let pinned = current?.hostKey, let fetchedKey else { return "Trust this host key?" }
        return SSHKeys.normalized(pinned) == SSHKeys.normalized(fetchedKey) ? "Host key unchanged" : "The host key changed"
    }

    private func keyAlertMessage(_ key: String) -> String {
        let fingerprint = "\(SSHKeys.typeName(ofPublicKey: key)) \(SSHKeys.fingerprint(ofPublicKey: key) ?? "?")"
        let check = "To check it, run “ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub” on the machine."
        if let pinned = current?.hostKey {
            if SSHKeys.normalized(pinned) == SSHKeys.normalized(key) { return "\(fingerprint)\n\nIt's the key you trusted." }
            return "Now: \(fingerprint)\nTrusted: \(SSHKeys.fingerprint(ofPublicKey: pinned) ?? "?")\n\nTrust the new key only if you reinstalled the machine or changed its keys. Otherwise someone may be in the way. \(check)"
        }
        return "\(fingerprint)\n\n\(check)"
    }

    private func checkHostKey() async {
        guard let host = current else { return }
        checkingKey = true
        defer { checkingKey = false }
        do {
            fetchedKey = try await SSHConnections.shared.hostKey(host: host.host, port: host.port)
            confirmingKey = true
            connectionError = nil
        } catch {
            connectionError = String(describing: error)
        }
    }

    private func test() async {
        guard let id = current?.id else { return }
        testing = true
        defer { testing = false }
        do {
            about = try await store.testSSHHost(id)
            connectionError = nil
        } catch {
            about = nil
            connectionError = String(describing: error)
        }
    }

    // MARK: Load and save

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let host = current else { return }
        name = host.name
        address = host.host
        port = String(host.port)
        user = host.user
        auth = host.auth
        shell = host.shell
        needsVpn = host.needsVpn
        vpnTouched = true
        enabled = host.enabled
        runWithoutAsking = host.runWithoutAsking
    }

    private func save() async {
        // A user or port inside the host field fills those fields, and the field keeps just the host.
        if let parsed = parsedAddress {
            if let parsedUser = parsed.user { user = parsedUser }
            if let parsedPort = parsed.port { port = String(parsedPort) }
            address = parsed.host
        }
        guard let portNumber else { return }
        error = nil
        var secret: SSHSecret?
        var publicKeyLine = current?.publicKey
        switch auth {
        case .password:
            if !password.isEmpty { secret = .password(password) }
            publicKeyLine = nil
        case .key:
            if let pendingKey {
                do {
                    try SSHKeys.check(privateKey: pendingKey.privateKey, passphrase: pendingKey.encrypted ? passphrase : nil)
                    publicKeyLine = pendingKey.publicKey
                } catch {
                    self.error = String(describing: error)
                    return
                }
                secret = .key(privateKey: pendingKey.privateKey, passphrase: pendingKey.encrypted ? passphrase : nil)
            }
        }
        // Switching between password and key needs the new login.
        if let current, current.auth != auth, secret == nil { error = "Enter the new login first."; return }
        saving = true
        defer { saving = false }
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        let id = current?.id ?? SSHHost.id(for: trimmedName, taken: Set(store.sshHosts.map(\.id)))
        var updated = current ?? SSHHost(id: id, name: trimmedName, host: trimmedAddress, user: user)
        updated.name = trimmedName
        updated.host = trimmedAddress
        updated.port = portNumber
        updated.user = user.trimmingCharacters(in: .whitespaces)
        updated.auth = auth
        updated.shell = shell
        updated.publicKey = publicKeyLine
        updated.needsVpn = needsVpn
        updated.enabled = enabled
        updated.runWithoutAsking = runWithoutAsking
        await store.saveSSHHost(updated, secret: secret)
        savedID = id
        // The host may have changed: the last test no longer says anything.
        about = nil
        connectionError = nil
        password = ""
        pendingKey = nil
        passphrase = ""
        // A new or moved host: read its key now, for the user to confirm.
        if store.sshHosts.first(where: { $0.id == id })?.hostKey == nil { await checkHostKey() }
    }
}

// MARK: - Instructions and skills

/// Settings › Instructions: the user's AGENTS.md. Saved as it is typed (after a pause) and when the screen closes;
/// each conversation's next request has it.
struct InstructionsView: View {
    @Bindable var store: ChatStore
    @State private var text = ""
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                TextEditor(text: $text)
                    .font(.body.monospaced())
                    .frame(minHeight: 320)
                    .accessibilityIdentifier("instructions.editor")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Markdown, as in an AGENTS.md. Pi reads it at the start of every conversation and follows it; what you ask in a conversation comes first. Only you can change it.")
                    if text.count > InstructionsFile.promptLimit {
                        Text("Pi gets the first \(InstructionsFile.promptLimit.formatted()) characters of \(text.count.formatted()).")
                            .foregroundStyle(.orange)
                    } else {
                        Text("\(text.count.formatted()) of \(InstructionsFile.promptLimit.formatted()) characters").monospacedDigit()
                    }
                }
            }
        }
        .navigationTitle("Instructions")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            text = store.instructions
            loaded = true
        }
        .task(id: text) {
            guard loaded else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await store.setInstructions(text)
        }
        .onDisappear {
            let text = text
            Task { await store.setInstructions(text) }
        }
    }
}

/// Settings › Skills: the installed skills, buttons to write or import one, and each skill's page.
struct SkillsView: View {
    @Bindable var store: ChatStore
    @State private var importing = false
    @State private var creating = false
    /// A picked skill whose name is already installed, waiting for Replace.
    @State private var replacing: (url: URL, name: String)?
    @State private var failure: String?
    @State private var imported: SkillLibrary.Skill?

    var body: some View {
        List {
            Section {
                ForEach(store.skills) { skill in
                    NavigationLink {
                        SkillDetailView(store: store, skill: skill)
                    } label: {
                        SkillRow(skill: skill)
                    }
                }
                .onDelete { offsets in
                    let names = offsets.map { store.skills[$0].name }
                    Task { for name in names { await store.removeSkill(name) } }
                }
                Button("New Skill", systemImage: "square.and.pencil") { creating = true }
                    .accessibilityIdentifier("skills.new")
                Button("Import Skill…", systemImage: "square.and.arrow.down") { importing = true }
                    .accessibilityIdentifier("skills.import")
            } footer: {
                Text("A skill is a folder with a SKILL.md: instructions, and files they refer to. Pi reads one when a task matches its description, or you run it by typing / in a message. Write one here, or import one from Files. Scripts in a skill don't run on iPhone. Unzip a .zip or .skill file in Files first. Only you can add or change skills.")
            }
        }
        .navigationTitle("Skills")
        .overlay {
            if store.skills.isEmpty {
                ContentUnavailableView("No Skills", systemImage: "book.closed", description: Text("Write a skill, or import a skill folder or a SKILL.md from Files."))
                    .allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $creating) {
            NavigationStack { SkillEditorView(store: store, original: nil) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.types) { result in
            guard case let .success(url) = result else { return }
            pick(url)
        }
        .confirmationDialog(
            "Replace “\(replacing?.name ?? "")”?",
            isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } }),
            titleVisibility: .visible
        ) {
            Button("Replace", role: .destructive) {
                if let replacing { run(replacing.url, replace: true) }
                replacing = nil
            }
        } message: {
            Text("A skill with this name is installed. Messages that already ran it keep what they sent.")
        }
        .alert("Can't import the skill", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: {
            Text(failure ?? "")
        }
        .alert(
            "Imported “\(imported?.name ?? "")”",
            isPresented: Binding(get: { imported.map { !$0.warnings.isEmpty } ?? false }, set: { if !$0 { imported = nil } })
        ) {
            Button("OK") { imported = nil }
        } message: {
            Text(imported?.warnings.joined(separator: "\n\n") ?? "")
        }
    }

    /// Folders, and Markdown files (a lone SKILL.md).
    static let types: [UTType] = [.folder, UTType(filenameExtension: "md") ?? .plainText, .plainText]

    private func pick(_ url: URL) {
        do {
            let skill = try SkillLibrary.preview(url)
            if store.skills.contains(where: { $0.name == skill.name }) {
                replacing = (url, skill.name)
            } else {
                run(url, replace: false)
            }
        } catch {
            failure = String(describing: error)
        }
    }

    private func run(_ url: URL, replace: Bool) {
        Task {
            do { imported = try await store.importSkill(from: url, replace: replace) } catch { failure = String(describing: error) }
        }
    }
}

private struct SkillRow: View {
    let skill: SkillLibrary.Skill

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(skill.name).font(.body.monospaced())
                if !skill.modelInvocable {
                    Text("/ only").font(.caption2).padding(.horizontal, 5).padding(.vertical, 1).background(.quaternary, in: .capsule)
                }
                if !skill.warnings.isEmpty {
                    Image(systemName: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
            }
            Text(skill.description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
    }
}

/// One skill: what the model sees, how it runs, its files, and its SKILL.md as written. Edit opens the editor; a
/// rename there keeps this page on the skill.
struct SkillDetailView: View {
    @Bindable var store: ChatStore
    @State private var name: String
    @Environment(\.dismiss) private var dismiss
    @State private var source = ""
    @State private var removing = false
    /// The skill as it was when Edit was tapped, so a rename doesn't empty the sheet before it closes.
    @State private var editing: SkillLibrary.Skill?

    init(store: ChatStore, skill: SkillLibrary.Skill) {
        self.store = store
        _name = State(initialValue: skill.name)
    }

    private var skill: SkillLibrary.Skill? { store.skills.first { $0.name == name } }

    var body: some View {
        Group {
            if let skill { form(skill) } else { ContentUnavailableView("Skill Removed", systemImage: "book.closed") }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let skill {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit") { editing = skill }
                        .accessibilityIdentifier("skill.edit")
                }
            }
        }
        .sheet(item: $editing) { skill in
            NavigationStack {
                SkillEditorView(store: store, original: skill) { saved in
                    // `Skill` holds no body, so an instructions-only edit leaves it equal: reload here.
                    name = saved.name
                    source = (try? store.skillLibrary.source(saved.name)) ?? ""
                }
            }
        }
        .task(id: skill) { source = (try? store.skillLibrary.source(name)) ?? "" }
    }

    private func form(_ skill: SkillLibrary.Skill) -> some View {
        Form {
            Section("Description") {
                Text(skill.description)
            }
            Section {
                LabeledContent("Pi reads it when it fits", value: skill.modelInvocable ? "Yes" : "No")
                LabeledContent("In the / menu", value: skill.userInvocable ? "Yes" : "No")
                if let license = skill.license { LabeledContent("License", value: license) }
                if let compatibility = skill.compatibility { LabeledContent("Compatibility", value: compatibility) }
            } footer: {
                Text("Set with disable-model-invocation and user-invocable in its frontmatter.")
            }
            if !skill.warnings.isEmpty {
                Section("Notes") {
                    ForEach(skill.warnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                }
            }
            if !skill.files.isEmpty {
                Section("Files") {
                    ForEach(skill.files, id: \.self) { file in
                        Text(file).font(.footnote.monospaced())
                    }
                }
            }
            Section("SKILL.md") {
                Text(source)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
            }
            Section {
                Button("Remove Skill", role: .destructive) { removing = true }
            }
        }
        .confirmationDialog("Remove “\(skill.name)”?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                Task {
                    await store.removeSkill(skill.name)
                    dismiss()
                }
            }
        } message: {
            Text("Messages that already ran it keep what they sent.")
        }
    }
}

/// Writes a new skill or edits one: its name, description, how it runs, and its instructions (the SKILL.md body).
/// Saving composes the SKILL.md (`SkillLibrary.compose`, keeping other frontmatter fields of an edited skill) and checks
/// it like an import; an edited skill keeps its other files.
struct SkillEditorView: View {
    @Bindable var store: ChatStore
    /// The skill being edited; nil for a new one.
    let original: SkillLibrary.Skill?
    var saved: (SkillLibrary.Skill) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var summary = ""
    @State private var modelInvocable = true
    @State private var userInvocable = true
    @State private var instructions = ""
    /// The SKILL.md being edited, as read when the editor opened.
    @State private var source: String?
    @State private var initial: [String] = []
    @State private var loaded = false
    @State private var saving = false
    @State private var failure: String?

    private var fields: [String] { [name, summary, String(modelInvocable), String(userInvocable), instructions] }
    private var changed: Bool { loaded && fields != initial }
    private var trimmedSummary: String { summary.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var nameProblem: String? {
        if name.isEmpty { return nil }
        if !SkillLibrary.validName(name) {
            return "Lowercase letters, digits and single hyphens, not at the start or end, at most \(SkillLibrary.maxNameLength) characters."
        }
        if name != original?.name, store.skills.contains(where: { $0.name == name }) { return "A skill named “\(name)” is installed." }
        return nil
    }

    private var canSave: Bool {
        !saving && changed && !name.isEmpty && nameProblem == nil && !trimmedSummary.isEmpty
            && trimmedSummary.count <= SkillLibrary.maxDescriptionLength
    }

    var body: some View {
        Form {
            Section {
                TextField("name", text: $name)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("skill.editor.name")
            } header: {
                Text("Name")
            } footer: {
                if let nameProblem {
                    Text(nameProblem).foregroundStyle(.orange)
                } else if let original, name != original.name, !name.isEmpty {
                    Text("Renames “\(original.name)”. Type /\(name) to run it.")
                } else {
                    Text("You run it by typing /\(name.isEmpty ? "name" : name).")
                }
            }
            Section {
                TextField("What it does, and when Pi should use it", text: $summary, axis: .vertical)
                    .lineLimit(2...6)
                    .accessibilityIdentifier("skill.editor.description")
            } header: {
                Text("Description")
            } footer: {
                if trimmedSummary.count > SkillLibrary.maxDescriptionLength {
                    Text("\(trimmedSummary.count.formatted()) of \(SkillLibrary.maxDescriptionLength.formatted()) characters").foregroundStyle(.orange)
                } else {
                    Text("Every conversation's prompt lists it, so Pi knows when the skill fits.")
                }
            }
            Section {
                Toggle("Pi reads it when it fits", isOn: $modelInvocable)
                Toggle("In the / menu", isOn: $userInvocable)
            } footer: {
                Text(modelInvocable ? "Pi may read the skill on its own when a task matches the description." : "Only you run it, with /; the prompt doesn't list it.")
            }
            Section {
                TextEditor(text: $instructions)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.never)
                    .frame(minHeight: 280)
                    .overlay(alignment: .topLeading) {
                        if instructions.isEmpty {
                            Text("Markdown: the steps to follow. $ARGUMENTS is replaced with what you type after /\(name.isEmpty ? "name" : name).")
                                .font(.body.monospaced())
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }
                    .accessibilityIdentifier("skill.editor.instructions")
            } header: {
                Text("Instructions")
            } footer: {
                let lines = instructions.isEmpty ? 0 : instructions.components(separatedBy: "\n").count
                if lines > SkillLibrary.suggestedBodyLines {
                    Text("\(lines.formatted()) lines; skills over \(SkillLibrary.suggestedBodyLines) lines are cut when read.").foregroundStyle(.orange)
                } else if let original, !original.files.isEmpty {
                    Text("Its other files (\(original.files.count.formatted())) are kept. Messages that already ran the skill keep what they sent.")
                } else if original != nil {
                    Text("Messages that already ran the skill keep what they sent.")
                }
            }
        }
        .navigationTitle(original == nil ? "New Skill" : "Edit Skill")
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(changed)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", role: .cancel) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save)
                    .disabled(!canSave)
                    .accessibilityIdentifier("skill.editor.save")
            }
        }
        .onChange(of: name) {
            // Names are folder names and "/" commands: lowercase, hyphens for spaces.
            let normalized = name.lowercased().replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "_", with: "-")
            if normalized != name { name = normalized }
        }
        .onAppear(perform: load)
        .alert("Can't save the skill", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }

    private func load() {
        guard !loaded else { return }
        if let original {
            let text = (try? store.skillLibrary.source(original.name)) ?? ""
            source = text
            name = original.name
            summary = original.description
            modelInvocable = original.modelInvocable
            userInvocable = original.userInvocable
            instructions = SkillLibrary.parse(text)?.body ?? ""
        }
        initial = fields
        loaded = true
    }

    private func save() {
        let text = SkillLibrary.compose(
            name: name, description: trimmedSummary, modelInvocable: modelInvocable, userInvocable: userInvocable,
            body: instructions, keeping: source
        )
        saving = true
        Task {
            defer { saving = false }
            do {
                let skill = try await store.saveSkill(text, replacing: original?.name)
                saved(skill)
                dismiss()
            } catch {
                failure = String(describing: error)
            }
        }
    }
}

/// The composer's "/" menu: skills whose name starts with (or contains) what follows the slash.
struct SkillSuggestions: View {
    let skills: [SkillLibrary.Skill]
    let pick: (SkillLibrary.Skill) -> Void

    /// The query when the draft is a "/" command being typed: "/" and name characters, nothing else yet.
    static func query(_ draft: String) -> String? {
        guard draft.hasPrefix("/") else { return nil }
        let rest = draft.dropFirst()
        guard rest.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { return nil }
        return rest.lowercased()
    }

    static func matches(_ skills: [SkillLibrary.Skill], _ query: String) -> [SkillLibrary.Skill] {
        let starts = skills.filter { $0.name.hasPrefix(query) }
        let contains = skills.filter { !$0.name.hasPrefix(query) && $0.name.contains(query) }
        return Array((starts + contains).prefix(6))
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(skills.enumerated()), id: \.element.id) { index, skill in
                if index > 0 { Divider().padding(.leading, 16) }
                Button { pick(skill) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("/\(skill.name)").font(.body.monospaced())
                        Text(skill.description).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("skill.suggestion.\(skill.name)")
            }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// The skill a message will run, in the composer over the text; × takes it off.
struct SkillChip: View {
    let name: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "book.closed.fill").font(.caption)
            Text("/\(name)").font(.subheadline.monospaced())
            Button("Remove skill", systemImage: "xmark.circle.fill", action: remove)
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .accessibilityIdentifier("skill.chip.remove")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.tint.opacity(0.15), in: .capsule)
        .foregroundStyle(.tint)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("skill.chip")
    }
}

/// The skill a sent message ran, above its bubble; a tap shows the skill if it is still installed.
struct SentSkillChip: View {
    let store: ChatStore
    let name: String
    @State private var showing = false

    private var skill: SkillLibrary.Skill? { store.skills.first { $0.name == name } }

    var body: some View {
        Button { showing = true } label: {
            Label("/\(name)", systemImage: "book.closed.fill")
                .font(.caption.monospaced())
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.tint.opacity(0.15), in: .capsule)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .disabled(skill == nil)
        .sheet(isPresented: $showing) {
            if let skill {
                NavigationStack {
                    SkillDetailView(store: store, skill: skill)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showing = false } } }
                }
            }
        }
        .accessibilityIdentifier("sent.skill")
    }
}
