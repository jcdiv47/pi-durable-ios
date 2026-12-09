import UIKit
import UniformTypeIdentifiers

/// Settings › Backup & Export: a backup archive of everything Pi keeps (`Backup`), to share or save in Files, and a
/// restore from one.
final class BackupViewController: FormViewController, UIDocumentPickerDelegate {
    let store: ChatStore
    private var archive: URL? { didSet { reload() } }
    private var working: String? { didSet { reload() } }

    private static let archiveType = UTType(filenameExtension: "aar") ?? .data

    private var lastBackup: Date? { UserDefaults.standard.object(forKey: Backup.lastBackupKey) as? Date }

    init(store: ChatStore) {
        self.store = store
        super.init()
        title = "Backup & Export"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func sections() -> [FormSection] {
        var backUp: [FormRow] = []
        if let archive {
            let size = (try? archive.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0).formatted(.byteCount(style: .file)) }
            backUp.append(FormRow(id: "share", kind: .content(.init(title: "Share or Save \(archive.lastPathComponent)", subtitle: size,
                                                                    symbol: ("square.and.arrow.up", .tintColor), titleColor: .tintColor)),
                                  action: { [weak self] in
                guard let self, let archive = self.archive else { return }
                ShareSheet.present([archive], from: self)
            }))
        }
        backUp.append(button(archive == nil ? "Create Backup" : "Create Another Backup", symbol: "externaldrive.badge.plus", id: "create",
                             busy: working == "backup") { [weak self] in Task { await self?.makeBackup() } }
            .enabled(working == nil && store.phase == .ready).identifier("backup.create"))

        var paragraphs = [
            "One file with every conversation (archived ones too, and each as Markdown to read anywhere), attachments, voice recordings, widgets, your instructions, skills, MCP servers, SSH hosts and settings. Save it in Files or on a Mac before you reinstall Pi or its profile runs out.",
            "API keys, tokens, SSH passwords and keys stay in this iPhone's Keychain and are not in the backup: enter them again after a restore.",
        ]
        if let lastBackup {
            paragraphs.append("Last backup \(lastBackup.formatted(date: .abbreviated, time: .shortened)).")
        }
        return [
            FormSection(header: "Back Up", footer: .attributed(Self.footer(paragraphs)), rows: backUp),
            FormSection(header: "Restore", footer: "Replaces the conversations on this iPhone with the backup's. Pi closes to restore it; open Pi again to finish.", rows: [
                button("Restore from Backup…", symbol: "arrow.counterclockwise", id: "restore", busy: working == "restore") { [weak self] in self?.pickArchive() }
                    .enabled(working == nil).identifier("backup.restore"),
            ]),
        ]
    }

    /// A button row with a symbol and, while `busy`, a spinner on the trailing side.
    private func button(_ title: String, symbol: String, id: String, busy: Bool, action: @escaping @MainActor () -> Void) -> FormRow {
        FormRow(id: id, kind: .content(.init(title: title, symbol: (symbol, .tintColor), titleColor: .tintColor, accessory: busy ? .spinner : .none)),
                action: action)
    }

    /// Paragraphs of a footer, 6 points apart.
    private static func footer(_ paragraphs: [String]) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 6
        return NSAttributedString(string: paragraphs.joined(separator: "\n"), attributes: [
            .font: UIFont.preferredFont(forTextStyle: .footnote), .foregroundColor: UIColor.secondaryLabel, .paragraphStyle: style,
        ])
    }

    private func pickArchive() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [Self.archiveType], asCopy: false)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        topPresented.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        Task { await stage(url) }
    }

    private func makeBackup() async {
        working = "backup"
        defer { working = nil }
        do {
            let made = try await Backup.export(store)
            archive = made
            store.diagnostics.record("info", "backup", "Created \(made.lastPathComponent)")
        } catch {
            fail("Couldn't create the backup: \(error.localizedDescription)")
            store.diagnostics.record("error", "backup", "Backup failed: \(error)")
        }
    }

    private func stage(_ url: URL) async {
        working = "restore"
        let staged: Backup.Manifest
        do {
            staged = try await Backup.stage(url)
            working = nil
        } catch {
            working = nil
            fail(error.localizedDescription)
            return
        }
        confirmDestructive(
            "Restore this backup?",
            message: "From \(staged.createdAt.formatted(date: .abbreviated, time: .shortened)): \(staged.conversations) conversations and \(staged.archived) archived. They replace every conversation on this iPhone. Pi closes now; open it again to finish.",
            button: "Restore and Close Pi",
            cancelled: { Backup.discardStaged() }
        ) { [weak self] in
            Task { await self?.restore() }
        }
    }

    private func restore() async {
        do {
            try Backup.commitStaged()
        } catch {
            fail("Couldn't restore: \(error.localizedDescription)")
            return
        }
        store.diagnostics.record("info", "backup", "Restore staged; closing Pi")
        await store.closeForRestore()
        // The restore runs at the next launch, before Pi opens its storage.
        exit(0)
    }

    private func fail(_ message: String) {
        topPresented.showAlert("Backup", message: message)
    }
}
