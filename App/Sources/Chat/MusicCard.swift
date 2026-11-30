import PiUI
import SwiftUI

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

struct MusicSearchResult: Decodable {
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

struct MusicPlaybackResult: Decodable {
    struct NowPlaying: Decodable {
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

struct MusicSearchCard: View {
    let value: MusicSearchResult
    private static let shown = 3

    var body: some View {
        let sections = value.sections
        ResultCardShell(
            source: value.source == "library" ? "Music Library" : "Apple Music",
            symbol: "music.note",
            tint: .pink,
            title: "\u{201C}\(value.query)\u{201D}",
            subtitle: value.count == 1 ? "1 match" : "\(value.count) matches",
            share: sections.flatMap(\.items).map { [$0.title, $0.subtitle, $0.url].compactMap(\.self).joined(separator: " – ") }.joined(separator: "\n"),
            expandable: sections.contains { $0.items.count > Self.shown }
        ) { expanded in
            VStack(alignment: .leading, spacing: 12) {
                if sections.isEmpty {
                    Text("No matches.").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(sections, id: \.title) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        if sections.count > 1 { Text(section.title.uppercased()).piKicker() }
                        ForEach(expanded ? section.items : Array(section.items.prefix(Self.shown))) { item in
                            MusicItemRow(item: item)
                        }
                    }
                }
                if let note = value.note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// A match; a tap opens it in the Music app (never the in-app browser, which cannot play it).
struct MusicItemRow: View {
    let item: MusicItem

    var body: some View {
        Button {
            if let url = item.url.flatMap(URL.init(string:)) { UIApplication.shared.open(url) }
        } label: {
            HStack(spacing: 10) {
                MusicArtwork(url: item.artwork, symbol: item.symbol, round: item.kind == "artist", size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.subheadline.weight(.medium)).lineLimit(1)
                    if let subtitle = item.subtitle {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if let seconds = item.seconds {
                    Text(Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(item.url == nil)
    }
}

struct MusicPlaybackCard: View {
    let value: MusicPlaybackResult

    var body: some View {
        let now = value.nowPlaying
        let title = now.title ?? value.playing?.title ?? "Nothing playing"
        ResultCardShell(
            source: "Music",
            symbol: "play.circle.fill",
            tint: .pink,
            title: Self.status(now.status),
            share: [title, now.artist].compactMap(\.self).joined(separator: " – ")
        ) { _ in
            HStack(spacing: 12) {
                MusicArtwork(url: now.artwork ?? value.playing?.artwork, symbol: value.playing?.symbol ?? "music.note", round: false, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).lineLimit(2)
                    if let line = [now.artist, now.album].compactMap(\.self).filter({ !$0.isEmpty }).joined(separator: " · ").nilIfEmpty {
                        Text(line).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if let playing = value.playing, playing.kind != "song" {
                        Label("From \(playing.title)", systemImage: playing.symbol).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if now.shuffle == true {
                    Image(systemName: "shuffle").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Shuffle")
                }
            }
        }
    }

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
struct MusicArtwork: View {
    let url: String?
    let symbol: String
    let round: Bool
    let size: CGFloat

    var body: some View {
        let placeholder = ZStack {
            Color(.tertiarySystemFill)
            Image(systemName: symbol).font(.system(size: size * 0.36)).foregroundStyle(.secondary)
        }
        Group {
            if let url = url.flatMap(URL.init(string:)) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else { placeholder }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(round ? AnyShape(.circle) : AnyShape(.rect(cornerRadius: PiDesign.Radius.chip, style: .continuous)))
        .accessibilityHidden(true)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
