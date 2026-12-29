import Foundation
import Testing
@testable import MagpieCore

/// Round 47 C2 (owner item 4, 2026-12-29): "if a playlist was last played, that playlist should be shown rather than the
/// albums in it." Jump back in's merge of what was played here (as it was played) with the server's recently played
/// albums (D737–D739).
@Suite struct PlayedLatelyTests {
    typealias Entry = PlayedLately.Entry

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    private func album(_ id: String, played: Date?) -> Album {
        var album = Album(id: id, name: id, artist: "Low", songCount: 1, duration: 60)
        album.played = played
        return album
    }

    private func ids(_ merged: [PlayedLately.Merged<Entry>]) -> [String] {
        merged.map { item in
            switch item {
            case .history(let entry): "\(entry.kind == .album ? "album" : "playlist")-\(entry.id)"
            case .album(let album): "album-\(album.id)"
            }
        }
    }

    private func merge(_ history: [Entry], _ server: [Album], count: Int = 20) -> [String] {
        ids(PlayedLately.merge(history: history, serverAlbums: server, count: count) { $0 })
    }

    @Test func aPlaylistPlayedHidesItsAlbumsAfterIt() {
        let road = Entry(kind: .playlist, id: "pl-road", playedAt: at(0), lastHeardAt: at(30), heardAlbumIds: ["a1", "a2"])
        let server = [album("a2", played: at(30)), album("a1", played: at(20)), album("b", played: at(-60))]
        #expect(merge([road], server) == ["playlist-pl-road", "album-b"])
    }

    @Test func anAlbumPlayedLaterOnItsOwnShowsAgain() {
        let road = Entry(kind: .playlist, id: "pl-road", playedAt: at(0), lastHeardAt: at(30), heardAlbumIds: ["a1", "a2"])
        let server = [album("a1", played: at(120)), album("a2", played: at(30))]
        #expect(merge([road], server) == ["album-a1", "playlist-pl-road"])
    }

    @Test func timeOrderAcrossHistoryAndServer() {
        let x = Entry(kind: .album, id: "x", playedAt: at(0))
        let road = Entry(kind: .playlist, id: "pl-road", playedAt: at(60))
        let server = [album("d", played: at(120)), album("c", played: at(30))]
        #expect(merge([road, x], server) == ["album-d", "playlist-pl-road", "album-c", "album-x"])
        // The same album played here and elsewhere shows once, at its latest play.
        let later = [album("x", played: at(90))]
        #expect(merge([road, x], later) == ["album-x", "playlist-pl-road"])
        #expect(merge([road, x], server, count: 2) == ["album-d", "playlist-pl-road"])
    }

    @Test func undatedServerAlbumsFollowInServerOrder() {
        let road = Entry(kind: .playlist, id: "pl-road", playedAt: at(0))
        let server = [album("u1", played: nil), album("d", played: at(10)), album("u2", played: nil)]
        #expect(merge([road], server) == ["album-d", "playlist-pl-road", "album-u1", "album-u2"])
    }

    @Test func tenMinuteGrace() {
        let road = Entry(kind: .playlist, id: "pl-road", playedAt: at(0), lastHeardAt: at(30), heardAlbumIds: ["a", "b"])
        let server = [album("a", played: at(39)), album("b", played: at(41))]
        #expect(merge([road], server) == ["album-b", "playlist-pl-road"], "within 10 minutes it is still the playlist's")
        #expect(PlayedLately.grace == 600)
    }

    @Test func heardAlbumsAreBounded() {
        var heard: [String] = []
        for i in 0..<150 { heard = PlayedLately.hearing("a\(i)", in: heard) }
        #expect(heard.count == PlayedLately.heardAlbumLimit && PlayedLately.heardAlbumLimit == 100)
        #expect(heard.first == "a50" && heard.last == "a149", "the newest kept")
        heard = PlayedLately.hearing("a60", in: heard)
        #expect(heard.last == "a60" && heard.count == 100 && heard.filter { $0 == "a60" }.count == 1, "heard again: once")
    }
}
