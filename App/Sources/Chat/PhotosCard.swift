import Photos
import PiUI
import UIKit

/// `photos_search`: the matches' IDs and dates. The thumbnails are read from the
/// library here, on the device; the model only ever saw the IDs.
struct PhotosResult: Decodable, Equatable {
    struct Match: Decodable, Hashable, Identifiable {
        let id: String
        let date: String?
        let score: Double?
        let favorite: Bool?
    }

    let query: String
    let results: [Match]
    let indexed: Int?
    let total: Int?
    let note: String?
}

/// The matching photos as a grid of thumbnails, four across; a tap opens one full screen.
final class PhotosCardView: UIView {
    private static let collapsed = 8

    init(value: PhotosResult) {
        super.init(frame: .zero)
        let shell = ResultCardShellView(
            source: "Photos",
            symbol: "photo.on.rectangle.angled",
            tint: .systemOrange,
            title: "\u{201C}\(value.query)\u{201D}",
            subtitle: value.results.count == 1 ? "1 match" : "\(value.results.count) matches",
            share: value.query,
            expandable: value.results.count > Self.collapsed
        ) { expanded in
            var views: [UIView] = []
            if value.results.isEmpty {
                views.append(UILabel("No matching photos.", font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel))
            } else {
                views.append(Self.grid(expanded ? value.results : Array(value.results.prefix(Self.collapsed))))
            }
            if let note = value.note {
                views.append(UILabel(note, font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel, lines: 0))
            }
            return UIStackView(.vertical, spacing: 8, views)
        }
        addFilling(shell)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func grid(_ matches: [PhotosResult.Match]) -> UIView {
        let rows = stride(from: 0, to: matches.count, by: 4).map { start in
            let row = matches[start ..< min(start + 4, matches.count)].map { PhotoThumbnailView(match: $0) as UIView }
            // A short last row keeps the columns' width.
            let padding = (row.count ..< 4).map { _ in UIView() }
            return UIStackView(.horizontal, spacing: 4, distribution: .fillEqually, row + padding) as UIView
        }
        return UIStackView(.vertical, spacing: 4, rows)
    }
}

/// A square thumbnail from the library; a gray tile when the photo is gone or access was taken away. A tap opens it.
private final class PhotoThumbnailView: TapRowControl {
    private let imageView: UIImageView
    private var loading: Task<Void, Never>?

    init(match: PhotosResult.Match) {
        let tile = UIView()
        tile.backgroundColor = .tertiarySystemFill
        tile.layer.cornerRadius = PiDesign.Radius.chip
        tile.layer.cornerCurve = .continuous
        tile.clipsToBounds = true
        tile.translatesAutoresizingMaskIntoConstraints = false
        tile.heightAnchor.constraint(equalTo: tile.widthAnchor).isActive = true
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFill
        tile.addFilling(imageView)
        self.imageView = imageView
        if match.favorite == true {
            let heart = UIImageView(symbol: "heart.fill", style: .caption2, color: .white)
            heart.layer.shadowColor = UIColor.black.cgColor
            heart.layer.shadowOpacity = 0.33
            heart.layer.shadowRadius = 2
            heart.layer.shadowOffset = .zero
            heart.translatesAutoresizingMaskIntoConstraints = false
            tile.addSubview(heart)
            NSLayoutConstraint.activate([
                heart.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -4),
                heart.bottomAnchor.constraint(equalTo: tile.bottomAnchor, constant: -4),
            ])
        }
        var presenter: (() -> UIViewController?)?
        super.init(content: tile) { if let controller = presenter?() { PhotoViewerController.present(match, from: controller) } }
        presenter = { [weak self] in self?.owningViewController }
        accessibilityLabel = match.date.flatMap(ISODate.date).map { "Photo from \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Photo"
        accessibilityTraits = [.button, .image]
        let id = match.id
        loading = Task { [weak self] in
            let image = await PhotoLoader.image(id, size: CGSize(width: 240, height: 240), mode: .aspectFill)
            self?.imageView.image = image
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { loading?.cancel() }
}

/// A photo full screen, with its date as the title, Share and Done.
final class PhotoViewerController: UIViewController {
    private let match: PhotosResult.Match
    private let imageView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var loading: Task<Void, Never>?

    init(match: PhotosResult.Match) {
        self.match = match
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { loading?.cancel() }

    /// In a sheet over `controller`'s top.
    static func present(_ match: PhotosResult.Match, from controller: UIViewController) {
        controller.topPresented.present(UINavigationController(rootViewController: PhotoViewerController(match: match)), animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = match.date.flatMap(ISODate.date)?.formatted(date: .abbreviated, time: .shortened) ?? "Photo"
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        imageView.contentMode = .scaleAspectFit
        view.addSubview(imageView, pinnedTo: view.safeAreaLayoutGuide)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)
        NSLayoutConstraint.activate([spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor), spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor)])
        spinner.startAnimating()
        // The full view may fetch the original from iCloud; thumbnails never do.
        let id = match.id
        loading = Task { [weak self] in
            let image = await PhotoLoader.image(id, size: CGSize(width: 1400, height: 1400), mode: .aspectFit, network: true)
            self?.show(image)
        }
    }

    private func show(_ image: UIImage?) {
        spinner.stopAnimating()
        imageView.image = image
        guard let image else { return }
        let share = UIBarButtonItem(systemItem: .action)
        share.primaryAction = UIAction(image: UIImage(systemName: "square.and.arrow.up")) { [weak self, weak share] _ in
            guard let self else { return }
            ShareSheet.present([image], from: self, source: share)
        }
        share.accessibilityLabel = "Share"
        navigationItem.leftBarButtonItem = share
    }
}

enum PhotoLoader {
    /// The asset's image at about `size` points, or nil when it is gone or Pi may not read it.
    @MainActor
    static func image(_ id: String, size: CGSize, mode: PHImageContentMode, network: Bool = false) async -> UIImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = network
        let scale = 3.0
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: pixels, contentMode: mode, options: options) { image, _ in
                // `highQualityFormat` calls back once.
                continuation.resume(returning: image)
            }
        }
    }
}
