import PiUI
import UIKit

// The cards for the music tools (PiAppleTools' `MusicTools`): `music_search`'s matches, and what plays now after
// `music_play`, `music_control` and `music_now_playing`. Library items have no artwork here (their artwork is only
// MusicKit's to read), so they show the kind's symbol.

struct MusicItem: Decodable, Hashable, Identifiable {
    let id: String
    let kind: String
    let title: String
    let artist: String?
    let album: String?
    let curator: String?
    let year: Int?
    let tracks: Int?
    let seconds: Int?
    let artwork: String?
    let url: String?

    var symbol: String {
        switch kind {
        case "album": "square.stack"
        case "artist": "music.microphone"
        case "playlist": "music.note.list"
        default: "music.note"
        }
    }

    var subtitle: String? {
        let parts: [String?] = switch kind {
        case "song": [artist, album]
        case "album": [artist, year.map(String.init)]
        case "playlist": [curator]
        default: []
        }
        let text = parts.compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
        return text.isEmpty ? nil : text
    }
}

struct MusicSearchResult: Decodable, Equatable {
    let query: String
    let source: String?
    let songs: [MusicItem]?
    let albums: [MusicItem]?
    let artists: [MusicItem]?
    let playlists: [MusicItem]?
    let note: String?

    var sections: [(title: String, items: [MusicItem])] {
        [("Songs", songs), ("Albums", albums), ("Artists", artists), ("Playlists", playlists)]
            .compactMap { title, items in items.flatMap { $0.isEmpty ? nil : (title, $0) } }
    }

    var count: Int { sections.reduce(0) { $0 + $1.items.count } }
}

struct MusicPlaybackResult: Decodable, Equatable {
    struct NowPlaying: Decodable, Equatable {
        let status: String
        let title: String?
        let artist: String?
        let album: String?
        let artwork: String?
        let shuffle: Bool?
    }

    let nowPlaying: NowPlaying
    let playing: MusicItem?
}

/// `music_search`'s matches by kind (songs, albums, artists, playlists), a few of each until expanded.
final class MusicSearchCardView: UIView {
    private static let shown = 3

    init(value: MusicSearchResult) {
        super.init(frame: .zero)
        let sections = value.sections
        let shell = ResultCardShellView(
            source: value.source == "library" ? "Music Library" : "Apple Music",
            symbol: "music.note",
            tint: .systemPink,
            title: "\u{201C}\(value.query)\u{201D}",
            subtitle: value.count == 1 ? "1 match" : "\(value.count) matches",
            share: sections.flatMap(\.items).map { [$0.title, $0.subtitle, $0.url].compactMap(\.self).joined(separator: " – ") }.joined(separator: "\n"),
            expandable: sections.contains { $0.items.count > Self.shown }
        ) { expanded in
            var views: [UIView] = []
            if sections.isEmpty {
                views.append(UILabel("No matches.", font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel))
            }
            for section in sections {
                var rows: [UIView] = []
                if sections.count > 1 { rows.append(UILabel.kicker(section.title.uppercased())) }
                rows += (expanded ? section.items : Array(section.items.prefix(Self.shown))).map { MusicItemRowView(item: $0) as UIView }
                views.append(UIStackView(.vertical, spacing: 8, rows))
            }
            if let note = value.note {
                views.append(UILabel(note, font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel, lines: 0))
            }
            return UIStackView(.vertical, spacing: 12, views)
        }
        addFilling(shell)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// A match; a tap opens it in the Music app (never the in-app browser, which cannot play it).
final class MusicItemRowView: TapRowControl {
    init(item: MusicItem) {
        let artwork = MusicArtworkView(url: item.artwork, symbol: item.symbol, round: item.kind == "artist", size: 44)
        var texts: [UIView] = [UILabel(item.title, font: .preferred(.subheadline, weight: .medium))]
        if let subtitle = item.subtitle {
            texts.append(UILabel(subtitle, font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel))
        }
        let text = UIStackView(.vertical, spacing: 2, texts)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        var row: [UIView] = [artwork, text, SpacerView()]
        var duration: String?
        if let seconds = item.seconds {
            duration = Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
            row.append(UILabel(duration, font: UIFont.preferredFont(forTextStyle: .caption1).monospacedDigits(), color: .secondaryLabel).hugging())
        }
        let url = item.url.flatMap(URL.init(string:))
        super.init(content: UIStackView(.horizontal, spacing: 10, alignment: .center, row)) {
            if let url { UIApplication.shared.open(url) }
        }
        isEnabled = item.url != nil
        accessibilityLabel = [item.title, item.subtitle, duration].compactMap(\.self).joined(separator: ", ")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

/// What plays now after `music_play`, `music_control` or `music_now_playing`.
final class MusicPlaybackCardView: UIView {
    init(value: MusicPlaybackResult) {
        super.init(frame: .zero)
        let now = value.nowPlaying
        let title = now.title ?? value.playing?.title ?? "Nothing playing"
        let shell = ResultCardShellView(
            source: "Music",
            symbol: "play.circle.fill",
            tint: .systemPink,
            title: Self.status(now.status),
            share: [title, now.artist].compactMap(\.self).joined(separator: " – ")
        ) { _ in
            let artwork = MusicArtworkView(url: now.artwork ?? value.playing?.artwork, symbol: value.playing?.symbol ?? "music.note", round: false, size: 56)
            var texts: [UIView] = [UILabel(title, font: .preferredFont(forTextStyle: .headline), lines: 2)]
            if let line = [now.artist, now.album].compactMap(\.self).filter({ !$0.isEmpty }).joined(separator: " · ").nilIfEmpty {
                texts.append(UILabel(line, font: .preferredFont(forTextStyle: .subheadline), color: .secondaryLabel))
            }
            if let playing = value.playing, playing.kind != "song" {
                texts.append(IconLabel("From \(playing.title)", symbol: playing.symbol, font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel))
            }
            let text = UIStackView(.vertical, spacing: 2, alignment: .leading, texts)
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            var row: [UIView] = [artwork, text, SpacerView()]
            if now.shuffle == true {
                let shuffle = UIImageView(symbol: "shuffle", style: .caption1, color: .secondaryLabel)
                shuffle.isAccessibilityElement = true
                shuffle.accessibilityLabel = "Shuffle"
                row.append(shuffle)
            }
            return UIStackView(.horizontal, spacing: 12, alignment: .center, row)
        }
        addFilling(shell)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func status(_ status: String) -> String {
        switch status {
        case "playing": "Playing"
        case "paused": "Paused"
        case "stopped": "Stopped"
        case "interrupted": "Interrupted"
        default: "Now playing"
        }
    }
}

/// Catalog artwork from Apple Music's image URL; a tile with the kind's symbol while it loads or when there is none.
final class MusicArtworkView: UIView {
    private let imageView = UIImageView()
    private var loading: Task<Void, Never>?

    init(url: String?, symbol: String, round: Bool, size: CGFloat) {
        super.init(frame: .zero)
        self.size(width: size, height: size)
        backgroundColor = .tertiarySystemFill
        clipsToBounds = true
        layer.cornerRadius = round ? size / 2 : PiDesign.Radius.chip
        layer.cornerCurve = round ? .circular : .continuous
        let placeholder = UIImageView(symbol: symbol, pointSize: size * 0.36, color: .secondaryLabel)
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholder)
        NSLayoutConstraint.activate([placeholder.centerXAnchor.constraint(equalTo: centerXAnchor), placeholder.centerYAnchor.constraint(equalTo: centerYAnchor)])
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        addFilling(imageView)
        accessibilityElementsHidden = true
        guard let url = url.flatMap(URL.init(string:)) else { return }
        if let image = RemoteImage.cached(url) {
            imageView.image = image
        } else {
            loading = Task { [weak self] in
                let image = await RemoteImage.load(url)
                guard !Task.isCancelled else { return }
                self?.imageView.image = image
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { loading?.cancel() }
}

/// Images from the web (music artwork, Apple Weather's mark), kept in memory once loaded.
@MainActor
enum RemoteImage {
    private static let cache = NSCache<NSURL, UIImage>()

    static func cached(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    static func load(_ url: URL) async -> UIImage? {
        if let image = cached(url) { return image }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse).map({ $0.statusCode < 400 }) ?? true,
              let image = UIImage(data: data)
        else { return nil }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
