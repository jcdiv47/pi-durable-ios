import Foundation

/// What a music item ID names. IDs the tools hand the model are `<source>:<kind>:<MusicKit ID>`, so `music_play` knows
/// which request finds the item again: a catalog album and a library album with the same title have different IDs.
struct MusicItemRef: Equatable, Sendable {
    enum Source: String, Sendable { case catalog, library }
    enum Kind: String, CaseIterable, Sendable { case song, album, artist, playlist }

    let source: Source
    let kind: Kind
    let id: String

    var text: String { "\(source.rawValue):\(kind.rawValue):\(id)" }

    init(source: Source, kind: Kind, id: String) {
        (self.source, self.kind, self.id) = (source, kind, id)
    }

    init(_ text: String) throws {
        let parts = text.split(separator: ":", maxSplits: 2).map(String.init)
        guard parts.count == 3, let source = Source(rawValue: parts[0]), let kind = Kind(rawValue: parts[1]), !parts[2].isEmpty else {
            throw AppleToolError("id is not an ID from music_search: \(text)")
        }
        (self.source, self.kind, self.id) = (source, kind, parts[2])
    }

    /// The kinds a search asks for: the model's plural names, all four by default.
    static func kinds(_ names: [String]?) throws -> [Kind] {
        guard let names, !names.isEmpty else { return Kind.allCases }
        return try names.map { name in
            let singular = name.lowercased().hasSuffix("s") ? String(name.lowercased().dropLast()) : name.lowercased()
            guard let kind = Kind(rawValue: singular) else { throw AppleToolError("Unknown type: \(name). Use songs, albums, artists or playlists.") }
            return kind
        }
    }

    static func limit(_ value: Int?) -> Int { min(max(value ?? 5, 1), 25) }
}

/// An offset counts playlist entries, not just songs: MusicKit can also return videos and unavailable items.
struct MusicPlaylistSongsRequest: Decodable {
    let id: String
    let offset: Int?
    let limit: Int?

    func playlistRef() throws -> MusicItemRef {
        let ref = try MusicItemRef(id)
        guard ref.kind == .playlist else { throw AppleToolError("Use a playlist ID from music_search.") }
        return ref
    }

    var pageOffset: Int { max(offset ?? 0, 0) }
    var pageLimit: Int { min(max(limit ?? 25, 1), 50) }
}

#if os(iOS)
import MusicKit

/// Apple Music through MusicKit: search the catalog or the user's library, and play, pause and skip in the Music app
/// (`SystemMusicPlayer`), so playback keeps going after Pi is away and the Music app, Control Center and the Lock
/// Screen show it. The first call asks for Apple Music access. The catalog needs MusicKit under the App ID's App
/// Services; playing catalog items needs an Apple Music subscription, the library does not.
final class MusicTools: Sendable {
    struct SearchArguments: Decodable {
        let query: String
        let types: [String]?
        let library: Bool?
        let limit: Int?
    }

    struct PlayArguments: Decodable {
        let id: String
        let shuffle: Bool?
    }

    struct ControlArguments: Decodable {
        let action: String
    }

    private static let artworkSize = 200

    func search(_ args: SearchArguments) async throws -> [String: Any] {
        try await authorize()
        let term = args.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { throw AppleToolError("query is empty") }
        let kinds = try MusicItemRef.kinds(args.types)
        let limit = MusicItemRef.limit(args.limit)
        var result: [String: Any] = ["query": term, "source": args.library == true ? "library" : "catalog"]
        if args.library == true {
            var request = MusicLibrarySearchRequest(term: term, types: Self.types(kinds))
            request.limit = limit
            let response = try await request.response()
            add(&result, .library, songs: response.songs, albums: response.albums, artists: response.artists, playlists: response.playlists, kinds: kinds)
        } else {
            var request = MusicCatalogSearchRequest(term: term, types: Self.types(kinds))
            request.limit = limit
            let response = try await request.response()
            add(&result, .catalog, songs: response.songs, albums: response.albums, artists: response.artists, playlists: response.playlists, kinds: kinds)
            // A failed lookup is not "no subscription": the matches stand without the note.
            if (try? await MusicSubscription.current.canPlayCatalogContent) == false {
                result["note"] = "The user has no Apple Music subscription, so catalog items cannot be played; search the library (library: true) to find music to play."
            }
        }
        return result
    }

    func playlistSongs(_ args: MusicPlaylistSongsRequest) async throws -> [String: Any] {
        let ref = try args.playlistRef()
        try await authorize()
        let playlist = try await findPlaylist(ref)

        switch ref.source {
        case .catalog:
            let loaded = try await playlist.with([.tracks], preferredSource: .catalog)
            return try await playlistSongPage(loaded.tracks, playlist: playlist, ref: ref, args: args) { track in
                guard case let .song(song) = track else { return nil }
                return song
            }
        case .library:
            let loaded = try await playlist.with([.entries], preferredSource: .library)
            return try await playlistSongPage(loaded.entries, playlist: playlist, ref: ref, args: args) { entry in
                guard case let .song(song)? = entry.item else { return nil }
                return song
            }
        }
    }

    private func playlistSongPage<Entry: MusicItem & Decodable>(
        _ firstBatch: MusicItemCollection<Entry>?, playlist: Playlist, ref: MusicItemRef,
        args: MusicPlaylistSongsRequest, song: (Entry) -> Song?
    ) async throws -> [String: Any] {
        var songs: [[String: Any]] = []
        var position = 0
        var remaining = args.pageLimit
        var nextOffset: Int?
        var batch = firstBatch
        // Use MusicKit's continuation, not the size of the initial relationship. The tool's offset is stateless
        // so that following it still works after a relaunch.
        while let current = batch {
            try Task.checkCancellation()
            let skip = min(max(args.pageOffset - position, 0), current.count)
            let entries = current.dropFirst(skip)
            position += skip
            let count = min(remaining, entries.count)
            for entry in entries.prefix(count) {
                position += 1
                guard let track = song(entry) else { continue }
                var row: [String: Any] = ["position": position, "title": track.title, "artist": track.artistName]
                row["album"] = track.albumTitle
                if let duration = track.duration { row["seconds"] = Int(duration.rounded()) }
                songs.append(row)
            }
            remaining -= count
            if remaining == 0 {
                if entries.count > count || current.hasNextBatch { nextOffset = position }
                break
            }
            batch = try await current.nextBatch()
        }
        var result: [String: Any] = ["playlist": describe(playlist, ref.source), "songs": songs]
        if let nextOffset { result["nextOffset"] = nextOffset }
        return result
    }

    func play(_ args: PlayArguments) async throws -> [String: Any] {
        try await authorize()
        let ref = try MusicItemRef(args.id)
        if ref.source == .catalog, try await !MusicSubscription.current.canPlayCatalogContent {
            throw AppleToolError("Playing from the Apple Music catalog needs an Apple Music subscription. Search the library (library: true) instead.")
        }
        let player = SystemMusicPlayer.shared
        let described: [String: Any]
        switch ref.kind {
        case .song:
            let song: Song = try await item(ref, catalog: { .init(matching: \.id, equalTo: $0) }, library: { id in Self.library { $0.filter(matching: \.id, equalTo: id) } })
            player.queue = [song]
            described = describe(song, ref.source)
        case .album:
            let album: Album = try await item(ref, catalog: { .init(matching: \.id, equalTo: $0) }, library: { id in Self.library { $0.filter(matching: \.id, equalTo: id) } })
            player.queue = [album]
            described = describe(album, ref.source)
        case .playlist:
            let playlist = try await findPlaylist(ref)
            player.queue = [playlist]
            described = describe(playlist, ref.source)
        case .artist:
            // An artist is not something a queue takes; their top songs are what "play Radiohead" means. The library
            // has no top songs, so it is the artist's songs there.
            let artist: Artist = try await item(ref, catalog: { .init(matching: \.id, equalTo: $0) }, library: { id in Self.library { $0.filter(matching: \.id, equalTo: id) } })
            let songs = try await artistSongs(artist, ref.source)
            guard !songs.isEmpty else { throw AppleToolError("Found no songs by \(artist.name) to play.") }
            player.queue = SystemMusicPlayer.Queue(for: songs)
            described = describe(artist, ref.source)
        }
        player.state.shuffleMode = args.shuffle == true ? .songs : .off
        try await player.play()
        return ["playing": described, "nowPlaying": await nowPlaying()]
    }

    /// Pause, resume and skip. Pausing what is already paused, or resuming what plays, changes nothing.
    func control(_ args: ControlArguments) async throws -> [String: Any] {
        try await authorize()
        let player = SystemMusicPlayer.shared
        switch args.action {
        case "pause": player.pause()
        case "resume":
            guard player.queue.currentEntry != nil else { throw AppleToolError("Nothing is queued in Music. Find something with music_search and play it with music_play.") }
            try await player.play()
        case "next": try await player.skipToNextEntry()
        case "previous": try await player.skipToPreviousEntry()
        case "restart": player.restartCurrentEntry()
        default: throw AppleToolError("Unknown action: \(args.action). Use pause, resume, next, previous or restart.")
        }
        return ["nowPlaying": await nowPlaying()]
    }

    func status() async throws -> [String: Any] {
        try await authorize()
        return ["nowPlaying": await nowPlaying()]
    }

    // MARK: Permission

    private func authorize() async throws {
        switch MusicAuthorization.currentStatus {
        case .authorized: return
        case .denied: throw AppleToolError("Pi is not allowed to use Apple Music. The user can turn it on in Settings › Apps › Pi › Media & Apple Music.")
        case .restricted: throw AppleToolError("Apple Music is restricted on this iPhone.")
        case .notDetermined: break
        @unknown default: break
        }
        if await MusicAuthorization.request() != .authorized {
            throw AppleToolError("The user did not allow Pi to use Apple Music.")
        }
    }

    // MARK: Items

    private static func types(_ kinds: [MusicItemRef.Kind]) -> [any MusicCatalogSearchable.Type] {
        kinds.map { kind -> any MusicCatalogSearchable.Type in
            switch kind {
            case .song: Song.self
            case .album: Album.self
            case .artist: Artist.self
            case .playlist: Playlist.self
            }
        }
    }

    private static func types(_ kinds: [MusicItemRef.Kind]) -> [any MusicLibrarySearchable.Type] {
        kinds.map { kind -> any MusicLibrarySearchable.Type in
            switch kind {
            case .song: Song.self
            case .album: Album.self
            case .artist: Artist.self
            case .playlist: Playlist.self
            }
        }
    }

    private func add(
        _ result: inout [String: Any], _ source: MusicItemRef.Source,
        songs: MusicItemCollection<Song>, albums: MusicItemCollection<Album>, artists: MusicItemCollection<Artist>, playlists: MusicItemCollection<Playlist>,
        kinds: [MusicItemRef.Kind]
    ) {
        if kinds.contains(.song) { result["songs"] = songs.map { describe($0, source) } }
        if kinds.contains(.album) { result["albums"] = albums.map { describe($0, source) } }
        if kinds.contains(.artist) { result["artists"] = artists.map { describe($0, source) } }
        if kinds.contains(.playlist) { result["playlists"] = playlists.map { describe($0, source) } }
    }

    /// The item an ID names, found again in the catalog or the library. Each kind's filter is its own type, so the
    /// caller builds the two requests.
    private func item<T>(
        _ ref: MusicItemRef,
        catalog: (MusicItemID) -> MusicCatalogResourceRequest<T>,
        library: (MusicItemID) -> MusicLibraryRequest<T>
    ) async throws -> T {
        let id = MusicItemID(ref.id)
        let found: T? = switch ref.source {
        case .catalog: try await catalog(id).response().items.first
        case .library: try await library(id).response().items.first
        }
        guard let found else { throw AppleToolError("No \(ref.kind.rawValue) with id \(ref.text); search again with music_search.") }
        return found
    }

    private func findPlaylist(_ ref: MusicItemRef) async throws -> Playlist {
        try await item(ref, catalog: { .init(matching: \.id, equalTo: $0) }, library: { id in Self.library { $0.filter(matching: \.id, equalTo: id) } })
    }

    private static func library<T: MusicLibraryRequestable>(_ build: (inout MusicLibraryRequest<T>) -> Void) -> MusicLibraryRequest<T> {
        var request = MusicLibraryRequest<T>()
        build(&request)
        return request
    }

    private func artistSongs(_ artist: Artist, _ source: MusicItemRef.Source) async throws -> [Song] {
        switch source {
        case .catalog:
            return Array(try await artist.with([.topSongs]).topSongs ?? [])
        case .library:
            var request = MusicLibraryRequest<Song>()
            request.filter(matching: \.artistName, equalTo: artist.name)
            request.limit = 100
            return Array(try await request.response().items)
        }
    }

    // MARK: Results

    private func base(_ ref: MusicItemRef, title: String, artwork: Artwork?, url: URL?) -> [String: Any] {
        var result: [String: Any] = ["id": ref.text, "kind": ref.kind.rawValue, "title": title]
        // Catalog artwork is an https URL the card loads; library artwork is a `musicKit:` URL only MusicKit reads.
        if let link = artwork?.url(width: Self.artworkSize, height: Self.artworkSize), link.scheme == "https" {
            result["artwork"] = link.absoluteString
        }
        if let url { result["url"] = url.absoluteString }
        return result
    }

    private func describe(_ song: Song, _ source: MusicItemRef.Source) -> [String: Any] {
        var result = base(.init(source: source, kind: .song, id: song.id.rawValue), title: song.title, artwork: song.artwork, url: song.url)
        result["artist"] = song.artistName
        if let album = song.albumTitle { result["album"] = album }
        if let duration = song.duration { result["seconds"] = Int(duration.rounded()) }
        return result
    }

    private func describe(_ album: Album, _ source: MusicItemRef.Source) -> [String: Any] {
        var result = base(.init(source: source, kind: .album, id: album.id.rawValue), title: album.title, artwork: album.artwork, url: album.url)
        result["artist"] = album.artistName
        if let date = album.releaseDate { result["year"] = Calendar.current.component(.year, from: date) }
        if album.trackCount > 0 { result["tracks"] = album.trackCount }
        return result
    }

    private func describe(_ artist: Artist, _ source: MusicItemRef.Source) -> [String: Any] {
        base(.init(source: source, kind: .artist, id: artist.id.rawValue), title: artist.name, artwork: artist.artwork, url: artist.url)
    }

    private func describe(_ playlist: Playlist, _ source: MusicItemRef.Source) -> [String: Any] {
        var result = base(.init(source: source, kind: .playlist, id: playlist.id.rawValue), title: playlist.name, artwork: playlist.artwork, url: playlist.url)
        if let curator = playlist.curatorName { result["curator"] = curator }
        return result
    }

    /// What the Music app plays now: its title and artist, and whether it is playing.
    private func nowPlaying() async -> [String: Any] {
        let player = SystemMusicPlayer.shared
        let status: String = switch player.state.playbackStatus {
        case .playing: "playing"
        case .paused: "paused"
        case .stopped: "stopped"
        case .interrupted: "interrupted"
        case .seekingForward, .seekingBackward: "seeking"
        @unknown default: "unknown"
        }
        var result: [String: Any] = ["status": status, "shuffle": player.state.shuffleMode == .songs]
        guard let entry = player.queue.currentEntry else { return result }
        result["title"] = entry.title
        if let subtitle = entry.subtitle { result["artist"] = subtitle }
        if let link = entry.artwork?.url(width: Self.artworkSize, height: Self.artworkSize), link.scheme == "https" {
            result["artwork"] = link.absoluteString
        }
        if case let .song(song) = entry.item {
            if let album = song.albumTitle { result["album"] = album }
            if let duration = song.duration { result["seconds"] = Int(duration.rounded()) }
        }
        if player.state.playbackStatus != .stopped { result["position"] = Int(player.playbackTime.rounded()) }
        return result
    }
}
#endif
