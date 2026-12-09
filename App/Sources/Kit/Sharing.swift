import LinkPresentation
import UIKit
import UniformTypeIdentifiers

/// The share sheet (SwiftUI's `ShareLink`).
enum ShareSheet {
    /// Shares `items` (strings, URLs, images, `UIActivityItemSource`s) from `source`, a button or bar item it points at.
    @MainActor
    static func present(_ items: [Any], from controller: UIViewController, source: Any? = nil) {
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = sheet.popoverPresentationController {
            if let item = source as? UIBarButtonItem {
                popover.barButtonItem = item
            } else if let view = source as? UIView {
                popover.sourceView = view
                popover.sourceRect = view.bounds
            } else {
                popover.sourceView = controller.view
            }
        }
        controller.topPresented.present(sheet, animated: true)
    }

    /// A conversation as a Markdown file, written when the sheet asks for it.
    @MainActor
    static func shareConversation(id: Int, title: String, from controller: UIViewController, source: Any? = nil) {
        Task {
            guard let file = try? await ChatStore.ready().markdownFile(id) else { return }
            // Named after the conversation, as `ShareLink` named it.
            let named = FileManager.default.temporaryDirectory.appendingPathComponent("\(Self.fileName(title)).md")
            try? FileManager.default.removeItem(at: named)
            let url = (try? FileManager.default.copyItem(at: file, to: named)) != nil ? named : file
            present([ConversationFileItem(url: url, title: title)], from: controller, source: source)
        }
    }

    private static func fileName(_ title: String) -> String {
        let cleaned = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Conversation" : String(cleaned.prefix(80))
    }

    /// The UIAction that shares a conversation, for menus.
    @MainActor
    static func exportAction(id: Int, title: String, from controller: UIViewController, source: (() -> Any?)? = nil) -> UIAction {
        UIAction(title: "Export as Markdown", image: UIImage(systemName: "square.and.arrow.up")) { [weak controller] _ in
            guard let controller else { return }
            shareConversation(id: id, title: title, from: controller, source: source?())
        }
    }
}

/// A Markdown file with the conversation's title as the share sheet's preview.
private final class ConversationFileItem: NSObject, UIActivityItemSource {
    let url: URL
    let title: String

    init(url: URL, title: String) {
        self.url = url
        self.title = title
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any { url }
    func activityViewController(_ activityViewController: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?) -> Any? { url }

    func activityViewController(_ activityViewController: UIActivityViewController, dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?) -> String {
        (UTType("net.daringfireball.markdown") ?? .plainText).identifier
    }

    func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        metadata.originalURL = url
        return metadata
    }
}

/// Asking before a conversation is deleted, and renaming one.
enum ConversationDialogs {
    /// An alert, not an action sheet: iOS 26 draws a confirmation dialog for a list row as a popover with no Cancel.
    @MainActor
    static func confirmDelete(_ meta: ConversationMeta, store: ChatStore, from controller: UIViewController, deleted: @escaping @MainActor () -> Void = {}) {
        let alert = UIAlertController(
            title: "Delete “\(meta.title)”?",
            message: "Pi stops its work and scheduled tasks, takes its widgets off the Home Screen, and removes its attachments and voice recordings. This can't be undone; archive it instead to keep it.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Delete", style: .destructive) { _ in
            Task {
                await store.delete(meta.id)
                deleted()
            }
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        controller.topPresented.present(alert, animated: true)
    }

    @MainActor
    static func rename(_ meta: ConversationMeta, store: ChatStore, from controller: UIViewController) {
        controller.topPresented.promptForText("Rename", text: meta.title, placeholder: "Title") { title in
            Task { await store.rename(meta.id, to: title) }
        }
    }
}
