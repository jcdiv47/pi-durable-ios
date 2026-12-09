import UIKit

/// How an attachment draws: a thumbnail for an image, a small card for text and links.
enum AttachmentLook: Hashable {
    case image(file: String)
    case text(title: String, detail: String)
    case link(title: String, url: URL)
}

extension AttachmentLook {
    init(_ attachment: Attachment) {
        switch attachment.content {
        case let .image(file): self = .image(file: file)
        case let .text(text): self = .text(title: attachment.name ?? "Text", detail: Self.preview(text))
        case let .link(url): self = .link(title: attachment.name ?? url.host() ?? "Link", url: url)
        }
    }

    static func preview(_ text: String) -> String {
        String(text.prefix(200)).split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}

/// One attachment as the composer, the share sheet and the transcript draw it: a thumbnail for an image, a small card
/// with a symbol, a title and a line of detail for text and links. `remove` adds an ✕.
final class AttachmentChipView: UIView {
    let look: AttachmentLook
    private let height: CGFloat

    init(look: AttachmentLook, height: CGFloat = 64, remove: (() -> Void)? = nil) {
        self.look = look
        self.height = height
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let content: UIView
        switch look {
        case let .image(file):
            let image = AttachmentImageView(file: file, maxPixel: height * 3)
            image.layer.cornerRadius = 12
            image.layer.cornerCurve = .continuous
            image.clipsToBounds = true
            image.isAccessibilityElement = true
            image.accessibilityLabel = "Image"
            content = image
            NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: height), heightAnchor.constraint(equalToConstant: height)])
        case let .text(title, detail):
            content = Self.card(symbol: "doc.text", title: title, detail: detail, trailing: remove == nil ? 0 : 18)
            NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 180), heightAnchor.constraint(equalToConstant: height)])
        case let .link(title, url):
            content = Self.card(symbol: "link", title: title, detail: url.host() ?? url.absoluteString, trailing: remove == nil ? 0 : 18)
            NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: 180), heightAnchor.constraint(equalToConstant: height)])
        }
        addFillingSubview(content)
        if let remove {
            var config = UIButton.Configuration.plain()
            config.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(font: .preferredFont(forTextStyle: .caption2)).applying(UIImage.SymbolConfiguration(weight: .bold)))
            config.baseForegroundColor = .white
            config.background.backgroundColor = UIColor.black.withAlphaComponent(0.6)
            config.cornerStyle = .capsule
            config.contentInsets = .zero
            let button = UIButton(configuration: config, primaryAction: UIAction { _ in remove() })
            button.accessibilityLabel = "Remove"
            button.accessibilityIdentifier = "attachment.remove"
            button.translatesAutoresizingMaskIntoConstraints = false
            addSubview(button)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 20), button.heightAnchor.constraint(equalToConstant: 20),
                button.topAnchor.constraint(equalTo: topAnchor, constant: 4), trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: 4),
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func card(symbol: String, title: String, detail: String, trailing: CGFloat) -> UIView {
        let card = UIView()
        card.backgroundColor = .tertiarySystemFill
        card.layer.cornerRadius = 12
        card.layer.cornerCurve = .continuous
        let icon = UIImageView(image: UIImage(systemName: symbol))
        icon.preferredSymbolConfiguration = .init(textStyle: .body)
        icon.contentMode = .top
        icon.tintColor = .tintColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = UIFont.preferredFont(forTextStyle: .footnote).withSymbolicTraits(.traitBold)
        titleLabel.adjustsFontForContentSizeCategory = true
        let detailLabel = UILabel()
        detailLabel.text = detail
        detailLabel.font = .preferredFont(forTextStyle: .caption2)
        detailLabel.textColor = .secondaryLabel
        detailLabel.numberOfLines = 2
        detailLabel.adjustsFontForContentSizeCategory = true
        let text = UIStackView(arrangedSubviews: [titleLabel, detailLabel])
        text.axis = .vertical
        text.spacing = 2
        let row = UIStackView(arrangedSubviews: [icon, text])
        row.spacing = 8
        row.alignment = .top
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: 8),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            card.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: 10 + trailing),
            row.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -8),
        ])
        card.isAccessibilityElement = true
        card.accessibilityLabel = "\(title), \(detail)"
        return card
    }

    private func addFillingSubview(_ view: UIView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchor), view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor), view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
}

/// An attachment's JPEG, decoded at the size it is drawn; a placeholder while it loads or when the file is gone.
final class AttachmentImageView: UIView {
    let file: String
    private let imageView = UIImageView()
    private let placeholder = UIImageView(image: UIImage(systemName: "photo"))
    private let maxPixel: CGFloat
    private var loading: Task<Void, Never>?

    /// `fit`: the whole image in the frame, instead of filling it.
    init(file: String, maxPixel: CGFloat = 600, fit: Bool = false) {
        self.file = file
        self.maxPixel = maxPixel
        super.init(frame: .zero)
        backgroundColor = .tertiarySystemFill
        clipsToBounds = true
        imageView.contentMode = fit ? .scaleAspectFit : .scaleAspectFill
        placeholder.tintColor = .secondaryLabel
        placeholder.contentMode = .center
        for view in [placeholder, imageView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: topAnchor), view.leadingAnchor.constraint(equalTo: leadingAnchor),
                view.trailingAnchor.constraint(equalTo: trailingAnchor), view.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        load()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { loading?.cancel() }

    private func load() {
        guard let url = Attachments.imageURL(file) else { return }
        let size = maxPixel
        loading = Task { [weak self] in
            let image = await Task.detached { () -> UIImage? in
                guard let full = UIImage(contentsOfFile: url.path) else { return nil }
                let scale = min(1, size / max(full.size.width, full.size.height, 1))
                return full.preparingThumbnail(of: CGSize(width: full.size.width * scale, height: full.size.height * scale))
            }.value
            guard let self, let image, !Task.isCancelled else { return }
            self.imageView.image = image
            self.backgroundColor = .clear
            self.placeholder.isHidden = true
        }
    }
}

/// A row of chips that scrolls sideways.
final class AttachmentStripView: UIView {
    private let scroll = UIScrollView()
    private let row = UIStackView()
    private var shown: [Attachment] = []
    private let remove: ((Attachment) -> Void)?

    init(remove: ((Attachment) -> Void)? = nil) {
        self.remove = remove
        super.init(frame: .zero)
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        row.spacing = 8
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        scroll.addSubview(row)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor), scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor), scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(_ attachments: [Attachment]) {
        guard attachments != shown else { return }
        let kept = Dictionary(row.arrangedSubviews.compactMap { view in (view as? AttachmentChipView).map { ($0.accessibilityIdentifier ?? "", $0) } },
                              uniquingKeysWith: { first, _ in first })
        shown = attachments
        row.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for attachment in attachments {
            let key = "attachment.\(attachment.id)"
            let chip = kept[key] ?? AttachmentChipView(look: .init(attachment), remove: remove.map { remove in { remove(attachment) } })
            chip.accessibilityIdentifier = key
            row.addArrangedSubview(chip)
        }
    }
}

private extension UIFont {
    func withSymbolicTraits(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        fontDescriptor.withSymbolicTraits(traits).map { UIFont(descriptor: $0, size: 0) } ?? self
    }
}
