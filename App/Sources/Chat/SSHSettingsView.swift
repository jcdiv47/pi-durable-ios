import PiSSH
import UIKit
import UniformTypeIdentifiers

/// Settings › SSH Hosts: the machines Pi may run commands on.
final class SSHHostsSettingsViewController: FormViewController {
    let store: ChatStore
    let router: ChatRouter

    init(store: ChatStore, router: ChatRouter) {
        self.store = store
        self.router = router
        super.init()
        title = "SSH Hosts"
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func sections() -> [FormSection] {
        let hosts: [FormRow] = store.sshHosts.map { host in
            let hasSecret = store.sshSecretIDs.contains(host.id)
            return .custom(id: "host.\(host.id)", action: { [weak self] in self?.open(host) }, make: { SSHHostRowView() }, update: { row in
                row.set(host: host, hasSecret: hasSecret)
            })
        }
        let add = FormRow.text("Add Host", symbol: "plus", tint: .tintColor, accessory: .disclosure, id: "add") { [weak self] in self?.open(nil) }
            .identifier("settings.ssh.add")
        return [FormSection(id: "hosts", footer: """
            Pi runs shell commands on these machines with ssh_exec, and asks you before each one unless you let a host run without asking. \
            Passwords and keys stay in the Keychain on this iPhone.
            """, rows: hosts + [add])]
    }

    private func open(_ host: SSHHost?) {
        navigationController?.pushViewController(SSHHostViewController(store: store, host: host), animated: true)
    }
}

/// A host in Settings' list: name, address and whether it's ready.
final class SSHHostRowView: UIView {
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

    func set(host: SSHHost, hasSecret: Bool) {
        let ready = host.hostKey != nil && hasSecret
        name.text = host.name
        detail.text = Self.detail(host, hasSecret: hasSecret)
        dot.tintColor = !host.enabled ? .systemGray : ready ? .systemGreen : .systemOrange
        accessibilityLabel = "\(host.name), \(detail.text ?? "")"
    }

    private static func detail(_ host: SSHHost, hasSecret: Bool) -> String {
        guard host.enabled else { return "Off" }
        if host.hostKey == nil { return "\(host.address) · host key not confirmed" }
        if !hasSecret { return "\(host.address) · no login saved" }
        return host.runWithoutAsking ? "\(host.address) · runs without asking" : host.address
    }
}

/// Adds a host (`host` nil) or edits one: address, login, shell, host key and approvals.
final class SSHHostViewController: FormViewController, UIDocumentPickerDelegate {
    let store: ChatStore
    let host: SSHHost?

    private var name = "" { didSet { reload() } }
    private var address = "" {
        didSet {
            if address != oldValue, !vpnTouched { needsVpn = MCPServer.isPrivate(host: trimmedAddress) }
            reload()
        }
    }
    private var port = "22" { didSet { reload() } }
    private var user = "" { didSet { reload() } }
    private var auth = SSHHost.Auth.key { didSet { reload() } }
    private var password = "" { didSet { reload() } }
    /// A key made or imported here, saved with the host.
    private var pendingKey: (privateKey: String, publicKey: String, encrypted: Bool)? { didSet { reload() } }
    private var passphrase = "" { didSet { reload() } }
    private var shell = SSHHost.Shell.login { didSet { reload() } }
    private var needsVpn = false { didSet { reload() } }
    private var vpnTouched = false
    private var enabled = true { didSet { reload() } }
    private var runWithoutAsking = false { didSet { reload() } }
    /// The host's ID once it is saved: a new host's screen becomes its edit screen.
    private var savedID: String? { didSet { reload() } }
    private var saving = false { didSet { reload() } }
    private var error: String? { didSet { reload() } }

    // Host key and test
    private var checkingKey = false { didSet { reload() } }
    private var fetchedKey: String?
    private var testing = false { didSet { reload() } }
    /// The last test: what the machine said, or why it failed.
    private var about: SSHAbout? { didSet { reload() } }
    private var connectionError: String? { didSet { reload() } }
    /// What was just copied, for the confirmation in its row.
    private var copied: String? { didSet { reload() } }

    private lazy var saveItem: UIBarButtonItem = {
        let item = UIBarButtonItem(title: "Save", primaryAction: UIAction { [weak self] _ in Task { await self?.save() } })
        item.style = .prominent
        item.accessibilityIdentifier = "ssh.save"
        return item
    }()
    private lazy var savingItem: UIBarButtonItem = {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        return UIBarButtonItem(customView: spinner)
    }()

    init(store: ChatStore, host: SSHHost?) {
        self.store = store
        self.host = host
        super.init()
        navigationItem.largeTitleDisplayMode = .never
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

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

    override func viewDidLoad() {
        super.viewDidLoad()
        load()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // The status card says whether the host works right now.
        guard let current, current.enabled, current.hostKey != nil, hasSecret, about == nil, connectionError == nil, !testing else { return }
        Task { await test() }
    }

    override func updateProperties() {
        super.updateProperties()
        title = current?.name ?? "Add SSH Host"
        saveItem.title = current == nil ? "Add" : "Save"
        saveItem.isEnabled = canSave && hasChanges
        navigationItem.rightBarButtonItem = saving ? savingItem : saveItem
    }

    /// A label on the left, the value typed on the right: the Settings app's layout, two values a line apart.
    private func field(_ label: String, id: String, text: String, prompt: String, keyboard: UIKeyboardType = .default, identifier: String? = nil,
                       changed: @escaping @MainActor (String) -> Void) -> FormRow {
        IntegrationsUI.field(.textField(id: id, title: label, placeholder: prompt, text: text, keyboard: keyboard, autocapitalization: .none,
                                        autocorrection: false, changed: changed), identifier: identifier)
    }

    override func sections() -> [FormSection] {
        var sections: [FormSection] = []
        if let current { sections.append(statusSection(current)) }

        var machine = [
            field("Name", id: "name", text: name, prompt: "Home server") { [weak self] in self?.name = $0 },
            field("Host", id: "host", text: address, prompt: "192.168.1.20", keyboard: .URL, identifier: "ssh.host") { [weak self] in self?.address = $0 },
            field("User", id: "user", text: user, prompt: "me", identifier: "ssh.user") { [weak self] in self?.user = $0 },
            field("Port", id: "port", text: port, prompt: "22", keyboard: .numberPad) { [weak self] in self?.port = $0 },
        ]
        if let key = current?.hostKey { machine.append(hostKeyRow(key)) }
        sections.append(FormSection(header: "Machine", footer: current == nil ? "A name or IP address. A pasted ssh:// or http:// address works too." : nil,
                                    rows: machine))

        sections.append(loginSection)

        var commands: [FormRow] = [
            .picker("Shell", options: SSHHost.Shell.allCases.map { FormOption(id: $0.rawValue, title: $0.title) }, selection: shell.rawValue) { [weak self] in
                self?.shell = SSHHost.Shell(rawValue: $0) ?? .login
            },
            .toggle("Ask Before Each Command", isOn: !runWithoutAsking) { [weak self] in self?.runWithoutAsking = !$0 }.identifier("ssh.askFirst"),
            .toggle("Needs VPN", isOn: needsVpn) { [weak self] in
                self?.needsVpn = $0
                self?.vpnTouched = true
            },
        ]
        if current != nil { commands.append(.toggle("Available to Pi", isOn: enabled) { [weak self] in self?.enabled = $0 }) }
        sections.append(FormSection(header: "Commands", footer: runWithoutAsking
            ? "Pi runs commands here without asking, except in conversations that read web pages or MCP results, which could tell it what to run."
            : "Pi shows each command in full and waits for you to allow it.", rows: commands))

        if current != nil {
            sections.append(FormSection(id: "remove", rows: [
                .button("Remove Host", role: .destructive) { [weak self] in self?.confirmRemove() },
            ]))
        }
        return sections
    }

    // MARK: Key

    /// Login: how Pi signs in, and for a key, how to put it on the machine.
    private var loginSection: FormSection {
        var rows: [FormRow] = [
            .custom(id: "auth", make: { [weak self] () -> UISegmentedControl in
                let control = UISegmentedControl(items: ["Key", "Password"])
                control.accessibilityIdentifier = "ssh.auth"
                control.on(.valueChanged) { [weak self, weak control] in
                    guard let control else { return }
                    self?.auth = control.selectedSegmentIndex == 0 ? .key : .password
                }
                return control
            }, update: { [auth] control in control.selectedSegmentIndex = auth == .key ? 0 : 1 }),
        ]

        if auth == .password {
            let prompt = hasSecret && current?.auth == .password ? "Saved" : "Required"
            rows.append(IntegrationsUI.field(.textField(id: "password", title: "Password", placeholder: prompt, text: password, secure: true,
                                                        autocapitalization: .none, autocorrection: false) { [weak self] in self?.password = $0 },
                                             identifier: "ssh.password"))
        } else {
            rows.append(SSHMenuValueRow.row(id: "key", title: "Key", value: keyStatus, color: .tintColor, identifier: "ssh.key") { [weak self] in
                UIMenu(children: [
                    UIAction(title: "Make a New Key", image: UIImage(systemName: "key")) { _ in
                        guard let self else { return }
                        if self.savedKeyLogin { self.confirmReplaceKey() } else { self.generateKey() }
                    },
                    UIAction(title: "Import from Files", image: UIImage(systemName: "folder")) { _ in self?.importKey() },
                    UIAction(title: "Paste a Private Key", image: UIImage(systemName: "doc.on.clipboard")) { _ in self?.pasteKey() },
                ])
            })
            if pendingKey?.encrypted == true {
                rows.append(.textField(id: "passphrase", title: "Passphrase", placeholder: "Required", text: passphrase, secure: true,
                                       autocapitalization: .none, autocorrection: false) { [weak self] in self?.passphrase = $0 })
            }
            if let publicKey {
                rows.append(SSHMenuValueRow.row(id: "publicKey", title: "Public Key",
                                                value: copied == "public" ? "Copied" : SSHKeys.fingerprint(ofPublicKey: publicKey) ?? "",
                                                font: .monospaced(.caption1)) { [weak self] in
                    UIMenu(children: [
                        UIAction(title: "Copy Public Key", image: UIImage(systemName: "doc.on.doc")) { _ in self?.copy(publicKey, as: "public") },
                        UIAction(title: "Share Public Key", image: UIImage(systemName: "square.and.arrow.up")) { _ in
                            guard let self else { return }
                            ShareSheet.present([publicKey], from: self)
                        },
                    ])
                })
                rows.append(.button(copied == "setup" ? "Copied. Paste It on the Machine" : "Copy Setup Command",
                                    symbol: copied == "setup" ? "checkmark" : "terminal", id: "setup") { [weak self] in
                    self?.copy(Self.setupCommand(publicKey), as: "setup")
                }.identifier("ssh.setupCommand"))
            }
        }

        let footer: FormText? = if let error {
            IntegrationsUI.footer(error, color: .systemRed)
        } else if auth == .key, publicKey != nil {
            "The setup command adds this key to ~/.ssh/authorized_keys. Paste it into a terminal on the machine."
        } else if auth == .key {
            "Pi can make an Ed25519 key that stays on this iPhone, or use one of yours."
        } else {
            nil
        }
        return FormSection(header: "Login", footer: footer, rows: rows)
    }

    private var keyStatus: String {
        if let pendingKey { return pendingKey.encrypted ? "Imported (not saved)" : "New (not saved)" }
        return savedKeyLogin ? "Ed25519" : "Choose…"
    }

    private func copy(_ text: String, as tag: String) {
        UIPasteboard.general.string = text
        copied = tag
        Haptics.success()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if self?.copied == tag { self?.copied = nil }
        }
    }

    static func setupCommand(_ line: String) -> String {
        "mkdir -p ~/.ssh && chmod 700 ~/.ssh && echo '\(line.replacingOccurrences(of: "'", with: ""))' >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
    }

    private func confirmReplaceKey() {
        IntegrationsUI.confirm(
            "Replace the saved key?",
            message: "The machine still lists the old key in authorized_keys until you remove it there. Add the new one before saving.",
            button: "Make a New Key", from: self
        ) { [weak self] in self?.generateKey() }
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

    private func importKey() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item])
        picker.delegate = self
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        importKey(from: url)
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

    // MARK: Status

    /// The top of the page: the host, whether it works, and the one thing to do next.
    private func statusSection(_ host: SSHHost) -> FormSection {
        let status = status(of: host)
        var rows: [FormRow] = [
            .custom(id: "status", make: { SSHHostStatusView() }, update: { view in
                view.set(name: host.name, address: host.address, title: status.title, icon: status.icon, color: status.color)
            }),
        ]
        if let detail = status.detail {
            rows.append(IntegrationsUI.selectable(id: "detail", text: detail, font: .preferredFont(forTextStyle: .footnote), color: .secondaryLabel))
        }
        if let action = status.action {
            let busy = checkingKey || testing
            let title = action == .getKey ? "Get Host Key" : about == nil && connectionError == nil ? "Test Connection" : "Test Again"
            rows.append(.text(title, color: .tintColor, accessory: busy ? .spinner : .none, id: "action") { [weak self] in
                guard let self else { return }
                Task { if action == .getKey { await self.checkHostKey() } else { await self.test() } }
            }.enabled(!busy).identifier(action == .getKey ? "ssh.hostKey" : "ssh.test"))
        }
        return FormSection(id: "status", rows: rows)
    }

    private enum NextStep { case getKey, test }

    private struct Status {
        var title: String
        var icon: String
        var color: UIColor
        var detail: String?
        var action: NextStep?
    }

    /// Where the host stands, in the order setting it up goes: on, host key, login, connection.
    private func status(of host: SSHHost) -> Status {
        let vpnHint = host.needsVpn && !store.vpnUp ? " No VPN tunnel is up on this iPhone." : ""
        if !host.enabled {
            return Status(title: "Off", icon: "pause.circle.fill", color: .systemGray, detail: "Pi can't use this host until you make it available again.")
        }
        if host.hostKey == nil {
            return Status(
                title: "Confirm the host key", icon: "key.horizontal.fill", color: .systemOrange,
                detail: connectionError.map { $0 + vpnHint } ?? "Pi shows the machine's fingerprint before it sends any password or key.",
                action: .getKey
            )
        }
        if !hasSecret {
            return Status(title: "No login saved", icon: "exclamationmark.circle.fill", color: .systemOrange, detail: "Add a key or a password below.")
        }
        if testing && about == nil && connectionError == nil {
            return Status(title: "Connecting…", icon: "ellipsis.circle.fill", color: .secondaryLabel, action: .test)
        }
        if let connectionError {
            return Status(title: "Can't connect", icon: "xmark.circle.fill", color: .systemRed, detail: connectionError + vpnHint, action: .test)
        }
        if let about {
            let shell = about.shell.map { "login shell \(($0 as NSString).lastPathComponent)" }
            let detail = [about.hostname, about.system, shell].compactMap { $0 }.joined(separator: " · ")
            return Status(title: "Connected", icon: "checkmark.circle.fill", color: .systemGreen, detail: detail.isEmpty ? nil : detail, action: .test)
        }
        return Status(title: "Ready", icon: "checkmark.circle", color: .systemGreen, action: .test)
    }

    // MARK: Host key

    /// The pinned host key, in the Machine section; its menu checks it again.
    private func hostKeyRow(_ key: String) -> FormRow {
        let value = copied == "fingerprint" ? "Copied" : "\(SSHKeys.typeName(ofPublicKey: key)) \(SSHKeys.fingerprint(ofPublicKey: key) ?? "?")"
        return SSHMenuValueRow.row(id: "hostKey", title: "Host Key", value: value, font: .monospaced(.caption1)) { [weak self] in
            UIMenu(children: [
                UIAction(title: "Check Host Key Again", image: UIImage(systemName: "arrow.clockwise")) { _ in
                    Task { await self?.checkHostKey() }
                },
                UIAction(title: "Copy Fingerprint", image: UIImage(systemName: "doc.on.doc")) { _ in
                    self?.copy(SSHKeys.fingerprint(ofPublicKey: key) ?? "", as: "fingerprint")
                },
            ])
        }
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

    /// Asks whether to trust the key just fetched; Trust pins it and tests the connection.
    private func confirmKey(_ key: String) {
        let alert = UIAlertController(title: keyAlertTitle, message: keyAlertMessage(key), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Trust", style: .default) { [weak self] _ in
            guard let self, let id = self.current?.id else { return }
            Task {
                await self.store.trustSSHHostKey(id, key: key)
                self.fetchedKey = nil
                await self.test()
            }
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in self?.fetchedKey = nil })
        topPresented.present(alert, animated: true)
    }

    private func checkHostKey() async {
        guard let host = current else { return }
        checkingKey = true
        defer { checkingKey = false }
        do {
            let key = try await SSHConnections.shared.hostKey(host: host.host, port: host.port)
            fetchedKey = key
            confirmKey(key)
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

    private func confirmRemove() {
        IntegrationsUI.confirm(
            "Remove \(current?.name ?? "this host")?",
            message: "Its saved password or key is deleted from this iPhone. A key stays in the machine's authorized_keys until you remove it there.",
            button: "Remove", from: self
        ) { [weak self] in
            guard let self, let id = self.current?.id else { return }
            Task {
                await self.store.removeSSHHost(id)
                self.navigationController?.popViewController(animated: true)
            }
        }
    }

    // MARK: Load and save

    private func load() {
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
        view.endEditing(true)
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

/// The SSH host screen's top: the host's icon tinted by its state, its name and address, and the state.
final class SSHHostStatusView: UIView {
    private let icon = SettingsIconView(symbol: "terminal.fill", tint: .systemGray, size: 44)
    private let name = UILabel(font: .preferredFont(forTextStyle: .headline))
    private let address = UILabel(font: .monospaced(.subheadline), color: .secondaryLabel)
    private let state = IconLabel("", symbol: "circle", font: .preferred(.subheadline, weight: .medium))

    init() {
        super.init(frame: .zero)
        address.lineBreakMode = .byTruncatingMiddle
        let text = UIStackView(.vertical, spacing: 2, alignment: .leading, [name, address, state])
        text.setCustomSpacing(4, after: address)
        let row = UIStackView(.horizontal, spacing: 12, alignment: .center, [icon, text])
        addSubview(row, insets: .init(top: 4, leading: 0, bottom: 4, trailing: 0))
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(name: String, address: String, title: String, icon symbol: String, color: UIColor) {
        self.name.text = name
        self.address.text = address
        state.set(title, symbol: symbol)
        state.label.textColor = color
        state.imageView.tintColor = color
        icon.tint = color
        accessibilityLabel = "\(name), \(address), \(title)"
    }
}

/// A label and its value, the whole row opening a menu (a `Menu` around `LabeledContent`): the login key, the public
/// key, the host key.
final class SSHMenuValueRow: UIView {
    private let title = UILabel(nil)
    private let value = UILabel(nil, alignment: .right)
    private let button = UIButton(type: .system)

    init() {
        super.init(frame: .zero)
        title.hugging(.horizontal)
        value.lineBreakMode = .byTruncatingMiddle
        value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        title.isAccessibilityElement = false
        value.isAccessibilityElement = false
        let stack = UIStackView(.horizontal, spacing: 12, alignment: .center, [title, value])
        addFilling(stack)
        addFilling(button)
        button.showsMenuAsPrimaryAction = true
        heightAnchor.constraint(greaterThanOrEqualToConstant: 30).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The row in a form.
    @MainActor
    static func row(id: String, title: String, value: String, font: UIFont = .preferredFont(forTextStyle: .body), color: UIColor = .secondaryLabel,
                    identifier: String? = nil, menu: @escaping @MainActor () -> UIMenu) -> FormRow {
        .custom(id: id, make: { SSHMenuValueRow() }, update: { row in
            row.title.text = title
            row.value.text = value
            row.value.font = font
            row.value.textColor = color
            row.button.accessibilityLabel = title
            row.button.accessibilityValue = value
            row.button.accessibilityIdentifier = identifier
            row.button.menu = menu()
        })
    }
}
