import Testing
@testable import PiAppleTools

struct MusicToolsTests {
    @Test func itemIDsRoundTrip() throws {
        let ref = MusicItemRef(source: .library, kind: .album, id: "i.abc:def")
        #expect(ref.text == "library:album:i.abc:def")
        #expect(try MusicItemRef(ref.text) == ref)
        #expect(try MusicItemRef("catalog:song:1440857781") == MusicItemRef(source: .catalog, kind: .song, id: "1440857781"))
    }

    @Test func malformedIDsAreRefused() {
        for text in ["", "1440857781", "catalog:song:", "store:song:1", "catalog:station:1"] {
            #expect(throws: AppleToolError.self) { try MusicItemRef(text) }
        }
    }

    @Test func playlistRequestsAcceptBothSourcesAndBoundThePageSize() throws {
        let catalog = MusicPlaylistSongsRequest(id: "catalog:playlist:pl.abc", offset: nil, limit: nil)
        #expect(try catalog.playlistRef().source == .catalog)
        #expect(catalog.pageOffset == 0 && catalog.pageLimit == 25)

        let library = MusicPlaylistSongsRequest(id: "library:playlist:p.abc", offset: 25, limit: 500)
        #expect(try library.playlistRef().source == .library)
        #expect(library.pageOffset == 25 && library.pageLimit == 50)

        let song = MusicPlaylistSongsRequest(id: "catalog:song:1", offset: -1, limit: 0)
        #expect(throws: AppleToolError.self) { try song.playlistRef() }
        #expect(song.pageOffset == 0 && song.pageLimit == 1)
    }

    @Test func searchKindsAndLimit() throws {
        #expect(try MusicItemRef.kinds(nil) == MusicItemRef.Kind.allCases)
        #expect(try MusicItemRef.kinds(["albums", "Songs"]) == [.album, .song])
        #expect(throws: AppleToolError.self) { try MusicItemRef.kinds(["videos"]) }
        #expect(MusicItemRef.limit(nil) == 5 && MusicItemRef.limit(0) == 1 && MusicItemRef.limit(100) == 25)
    }
}
