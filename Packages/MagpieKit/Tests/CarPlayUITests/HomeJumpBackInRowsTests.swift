import Foundation
import MagpieCore
import Testing
@testable import CarPlayUI

/// Round 47 C2 (owner item 4, 2026-12-29; Q3): "In car play, at the home screen, you should be able to see all of the
/// latest played in the first view, depending on how something was played." Jump back in leads the car's Home with up
/// to 6 tiles, each as it was played (a playlist opens its page, an album its tracks); the other shelves share what is
/// left of the car's list, each up to 4 (D740). And which plays the car tells the phone about (D737).
@Suite struct HomeJumpBackInRowsTests {
    func album(_ id: String) -> Album { Album(id: id, name: "Album \(id)", artist: "Low", songCount: 3, duration: 9) }
    func playlist(_ id: String) -> Playlist { Playlist(id: id, name: "Playlist \(id)", songCount: 12, duration: 9) }

    // MARK: - D740: Jump back in first, up to 6

    @Test func jumpBackInClaimsSixFirst() {
        let jump = CPHomeShelf(section: .jumpBackIn, items: [.playlist(playlist("pl-road"))] + (1...8).map { .album(album("j\($0)")) })
        let added = CPHomeShelf(section: .recentlyAdded, items: (1...8).map { .album(album("n\($0)")) })
        let most = CPHomeShelf(section: .mostPlayed, items: (1...8).map { .album(album("m\($0)")) })
        let sections = CarPlayRows.home([jump, added, most], maxItems: 10, maxSections: 10)
        #expect(sections.map(\.header) == ["Jump back in", "Recently added", "Most played"])
        #expect(sections.map(\.rows.count) == [6, 2, 2], "Jump back in first takes its 6; the rest share what is left")
        #expect(sections[0].rows[0].action == .open(.playlist(id: "pl-road", title: "Playlist pl-road")),
                "a playlist played shows as the playlist, and opens it")
        #expect(sections[0].rows[0].detail == "12 songs")
        // A roomier car: Jump back in still 6, the others up to 4 each.
        #expect(CarPlayRows.home([jump, added, most], maxItems: 24, maxSections: 12).map(\.rows.count) == [6, 4, 4])
        // A tight one: Jump back in takes what there is first.
        // Round 47 fix round 2 (N1): nothing is dropped; what can't keep a tile is behind a last "More…" row.
        let tight = CarPlayRows.home([jump, added, most], maxItems: 5, maxSections: 12)
        #expect(tight.map(\.rows.count) == [4, 1] && tight.last?.rows.last?.id == "home.more")
        #expect(CarPlayRows.jumpBackInMaxSize == 6 && CarPlayRows.homeShelfMaxSize == 4)
    }

    @Test func otherShelvesKeepTheirShare() {
        let added = CPHomeShelf(section: .recentlyAdded, items: (1...8).map { .album(album("n\($0)")) })
        let most = CPHomeShelf(section: .mostPlayed, items: (1...8).map { .album(album("m\($0)")) })
        #expect(CarPlayRows.home([added, most], maxItems: 12, maxSections: 12).map(\.rows.count) == [4, 4],
                "without Jump back in, as before (D69, T23)")
        let short = CPHomeShelf(section: .jumpBackIn, items: [.album(album("j1")), .album(album("j2"))])
        #expect(CarPlayRows.home([short, added, most], maxItems: 10, maxSections: 12).map(\.rows.count) == [2, 4, 4])
    }

    // MARK: - D737: which car plays are kept, as played

    @Test func aPlayFromAnAlbumOrPlaylistPageKeepsItsContext() {
        let songs = [Song(id: "s1", title: "One", artist: "Low", album: "A", albumId: "al-1", duration: 60)]
        let play = CPPlayRequest.songs(songs, startAt: 0)
        #expect(CarPlayRows.playContext(top: .album(id: "al-1", title: "Night Drive"), request: play)
                == CPPlayContext(kind: .album, id: "al-1", title: "Night Drive"))
        #expect(CarPlayRows.playContext(top: .downloadedAlbum(id: "al-1", title: "Night Drive"), request: .shuffle(songs))
                == CPPlayContext(kind: .album, id: "al-1", title: "Night Drive"))
        #expect(CarPlayRows.playContext(top: .playlist(id: "pl-road", title: "Road trip"), request: play)
                == CPPlayContext(kind: .playlist, id: "pl-road", title: "Road trip"))
        #expect(CarPlayRows.playContext(top: .downloadedPlaylist(id: "pl-road", title: "Road trip"), request: play)
                == CPPlayContext(kind: .playlist, id: "pl-road", title: "Road trip"))
        let page = CPDestination.page(CPPageRef(base: .playlist(id: "pl-road", title: "Road trip"), baseTitle: "Road trip",
                                                title: "Road trip (2 of 3)", start: 200))
        #expect(CarPlayRows.playContext(top: page, request: play)
                == CPPlayContext(kind: .playlist, id: "pl-road", title: "Road trip"), "a page of it counts as the playlist")
        // An album row on an artist's page plays that album.
        #expect(CarPlayRows.playContext(top: .artist(id: "ar-1", name: "Low"), request: .album(id: "al-2", shuffled: false))
                == CPPlayContext(kind: .album, id: "al-2", title: nil))
    }

    @Test func otherPlaysKeepNothing() {
        let songs = [Song(id: "s1", title: "One", artist: "Low", album: "A", albumId: "al-1", duration: 60)]
        #expect(CarPlayRows.playContext(top: .artist(id: "ar-1", name: "Low"), request: .artistShuffle(id: "ar-1")) == nil)
        #expect(CarPlayRows.playContext(top: .artist(id: "ar-1", name: "Low"), request: .artistInOrder(id: "ar-1")) == nil)
        #expect(CarPlayRows.playContext(top: .genreGroup(id: "g", name: "Rock"), request: .genre(name: "Indie", shuffled: false)) == nil)
        #expect(CarPlayRows.playContext(top: .searchResults(query: "low"), request: .songs(songs, startAt: 0)) == nil)
        #expect(CarPlayRows.playContext(top: .favourites, request: .songs(songs, startAt: 0)) == nil)
        #expect(CarPlayRows.playContext(top: .madeForYou(id: "m", title: "Weekly Jams"), request: .songs(songs, startAt: 0)) == nil)
        #expect(CarPlayRows.playContext(top: nil, request: .songs(songs, startAt: 0)) == nil, "Up Next, Now Playing")
    }
}
