import UIKit
import UniformTypeIdentifiers

/// The composer's text: a UITextView, as a text field pastes only text, so with an image on the clipboard it offers no
/// Paste at all. Here a paste that holds images attaches them instead. Grows to `maxLines`, then scrolls; a one-line
/// placeholder while empty.
final class ComposerTextView: UIView, UITextViewDelegate {
    let textView = PastingTextView()
    private let placeholderLabel = UILabel(nil, font: .preferredFont(forTextStyle: .body), color: .tertiaryLabel)
    private var height: NSLayoutConstraint!
    private var measuredWidth: CGFloat = 0
    var maxLines = 6 { didSet { resize() } }

    /// The text changed by typing, dictation or a paste.
    var changed: ((String) -> Void)?
    /// The field took or gave up the keyboard.
    var focusChanged: ((Bool) -> Void)?

    var placeholder = "" {
        didSet {
            placeholderLabel.text = placeholder
            textView.accessibilityLabel = placeholder
        }
    }

    /// Not set while an input method composes (pinyin, kana), which replacing the text would cancel, unless clearing
    /// (Send): left in place, the composing text would be committed back into the draft.
    var text: String {
        get { textView.text }
        set {
            guard textView.text != newValue, textView.markedTextRange == nil || newValue.isEmpty else { return }
            textView.text = newValue
            textDidChange()
        }
    }

    /// The pasteboard's image items, on a paste that has any.
    var pasteImages: (([NSItemProvider]) -> Void)? {
        get { textView.pasteImages }
        set { textView.pasteImages = newValue }
    }

    /// Whether the field should hold the keyboard.
    var wantsFocus: Bool {
        get { textView.wantsFocus }
        set { textView.wantsFocus = newValue }
    }

    init() {
        super.init(frame: .zero)
        textView.delegate = self
        textView.font = .preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.isScrollEnabled = false
        textView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        textView.setContentHuggingPriority(.defaultLow, for: .vertical)
        textView.accessibilityIdentifier = "composer"
        addFilling(textView)
        placeholderLabel.isAccessibilityElement = false
        placeholderLabel.isUserInteractionEnabled = false
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholderLabel)
        height = heightAnchor.constraint(equalToConstant: lineHeight)
        height.priority = .init(999)
        NSLayoutConstraint.activate([
            placeholderLabel.topAnchor.constraint(equalTo: topAnchor),
            placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            height,
        ])
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: ComposerTextView, _) in view.resize() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var lineHeight: CGFloat { ceil(textView.font?.lineHeight ?? 22) }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width != measuredWidth {
            measuredWidth = bounds.width
            resize()
        }
    }

    /// The text's height at this width, up to `maxLines`; past that it scrolls.
    private func resize() {
        guard measuredWidth > 0 else { return }
        let fitting = ceil(textView.sizeThatFits(CGSize(width: measuredWidth, height: .greatestFiniteMagnitude)).height)
        let limit = ceil(lineHeight * CGFloat(maxLines))
        let scrolls = fitting > limit + 1
        if textView.isScrollEnabled != scrolls {
            textView.isScrollEnabled = scrolls
            if !scrolls { textView.contentOffset = .zero }
        }
        let target = max(lineHeight, min(fitting, limit))
        if height.constant != target { height.constant = target }
    }

    private func textDidChange() {
        placeholderLabel.isHidden = !textView.text.isEmpty
        resize()
    }

    func textViewDidChange(_ view: UITextView) {
        textDidChange()
        changed?(view.text)
    }

    func textViewDidBeginEditing(_: UITextView) {
        if !textView.wantsFocus { textView.wantsFocus = true }
        focusChanged?(true)
    }

    func textViewDidEndEditing(_: UITextView) {
        if textView.wantsFocus { textView.wantsFocus = false }
        focusChanged?(false)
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
        // Out of the update that set it: responder changes call back into the delegate, which writes state.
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
