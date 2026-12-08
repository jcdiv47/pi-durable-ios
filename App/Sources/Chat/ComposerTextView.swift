import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The composer's text, a UITextView: SwiftUI's TextField pastes only text, so with an image on the clipboard it offers
/// no Paste at all. Here a paste that holds images attaches them instead. Grows to `maxLines`, then scrolls.
struct ComposerTextView: UIViewRepresentable {
    let placeholder: String
    @Binding var text: String
    @Binding var focused: Bool
    var maxLines = 6
    /// The pasteboard's image items, on a paste that has any.
    let pasteImages: ([NSItemProvider]) -> Void

    func makeUIView(context: Context) -> PastingTextView {
        let view = PastingTextView()
        view.delegate = context.coordinator
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.accessibilityIdentifier = "composer"
        return view
    }

    func updateUIView(_ view: PastingTextView, context: Context) {
        context.coordinator.parent = self
        view.pasteImages = pasteImages
        view.accessibilityLabel = placeholder
        // Not while an input method composes (pinyin, kana), which replacing the text would cancel, unless clearing
        // (Send): left in place, the composing text would be committed back into the draft.
        if view.text != text, view.markedTextRange == nil || text.isEmpty { view.text = text }
        view.wantsFocus = focused
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: PastingTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        let fitting = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let limit = ceil((view.font?.lineHeight ?? 22) * CGFloat(maxLines))
        let scrolls = fitting > limit + 1
        if view.isScrollEnabled != scrolls {
            view.isScrollEnabled = scrolls
            if !scrolls { view.contentOffset = .zero }
        }
        return CGSize(width: width, height: min(fitting, limit))
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: ComposerTextView

        init(parent: ComposerTextView) { self.parent = parent }

        func textViewDidChange(_ view: UITextView) {
            parent.text = view.text
        }

        func textViewDidBeginEditing(_: UITextView) {
            if !parent.focused { parent.focused = true }
        }

        func textViewDidEndEditing(_: UITextView) {
            if parent.focused { parent.focused = false }
        }
    }
}

final class PastingTextView: UITextView {
    var pasteImages: (([NSItemProvider]) -> Void)?

    /// Whether the field should hold the keyboard; applied once the view is in a window, since it can be set before.
    var wantsFocus = false {
        didSet { if wantsFocus != oldValue { applyFocus() } }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        applyFocus()
    }

    private func applyFocus() {
        guard window != nil else { return }
        // Out of the SwiftUI update that set it: responder changes call back into the delegate, which writes state.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            if self.wantsFocus, !self.isFirstResponder {
                self.becomeFirstResponder()
            } else if !self.wantsFocus, self.isFirstResponder {
                self.resignFirstResponder()
            }
        }
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        // `hasImages` only looks at the types, so it asks no permission; the paste itself is the user's.
        if action == #selector(paste(_:)), pasteImages != nil, UIPasteboard.general.hasImages { return true }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        let images = UIPasteboard.general.itemProviders.filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        guard let pasteImages, !images.isEmpty else { return super.paste(sender) }
        pasteImages(images)
    }
}
