import Foundation
import MagpieCore
import Testing

/// Round 29 E3 (owner, 2026-11-23, Q4): the favourite mirror's matching ladder and its pending list (D389).
@Suite struct FavouriteMirrorTests {
    static let rec = MBID("11111111-1111-1111-1111-111111111111")!
    static let other = MBID("22222222-2222-2222-2222-222222222222")!
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static func song(title: String = "Lullaby", artist: String = "Low", duration: TimeInterval? = 200,
                     mbid: MBID? = nil) -> FavouriteMirrorItem {
        FavouriteMirrorItem(kind: .song, title: title, artist: artist, duration: duration, mbid: mbid)
    }

    static func nd(_ id: String, _ title: String = "Lullaby", artist: String = "Low", duration: TimeInterval = 201,
                   mbid: MBID? = nil, library: Int? = nil) -> Song {
        Song(id: id, title: title, artist: artist, album: "Things", duration: duration, recordingMBID: mbid, libraryId: library)
    }

    // MARK: - Songs

    @Test func mirror_songByRecordingMBID() {
        let item = Self.song(mbid: Self.rec)
        // The recording's rows: the lowest id wins (D59); a Finds or Discover library's copy never counts.
        let rows = [Self.nd("nd-9", mbid: Self.rec, library: 1), Self.nd("nd-3", mbid: Self.rec, library: 1),
                    Self.nd("nd-1", mbid: Self.rec, library: 7)]
        #expect(FavouriteMirrorMatch.song(item, byRecording: rows, candidates: [], separate: [7]) == "nd-3")
        // Only Finds has it: no match by recording; the name rung still needs exactly one.
        #expect(FavouriteMirrorMatch.song(item, byRecording: [rows[2]], candidates: [], separate: [7]) == nil)
        // A row whose recording id differs is never taken by the recording rung.
        #expect(FavouriteMirrorMatch.song(item, byRecording: [Self.nd("nd-4", mbid: Self.other, library: 1)],
                                          candidates: [], separate: []) == nil)
    }

    @Test func mirror_songByArtistTitleLength() {
        let item = Self.song(title: "Lullaby (Remastered 2011)", artist: "Lów")
        let candidates = [Self.nd("nd-1", "lullaby", artist: "LOW", duration: 202), Self.nd("nd-2", "Sunday")]
        #expect(FavouriteMirrorMatch.song(item, byRecording: [], candidates: candidates, separate: []) == "nd-1")
        // An Aurral song with a recording id the library doesn't tag: the name rung still finds exactly one.
        #expect(FavouriteMirrorMatch.song(Self.song(mbid: Self.rec), byRecording: [], candidates: candidates,
                                          separate: []) == "nd-1")
    }

    @Test func mirror_neverByNameAlone() {
        let candidate = Self.nd("nd-1")
        // Length unknown on either side: no match.
        #expect(FavouriteMirrorMatch.song(Self.song(duration: nil), byRecording: [], candidates: [candidate], separate: []) == nil)
        #expect(FavouriteMirrorMatch.song(Self.song(), byRecording: [], candidates: [Self.nd("nd-1", duration: 0)],
                                          separate: []) == nil)
        // More than 3 s apart: no match.
        #expect(FavouriteMirrorMatch.song(Self.song(duration: 196), byRecording: [], candidates: [candidate], separate: []) == nil)
        // Two that fit: never a guess.
        #expect(FavouriteMirrorMatch.song(Self.song(), byRecording: [], candidates: [candidate, Self.nd("nd-2")],
                                          separate: []) == nil)
        // Another artist with the same title: no match.
        #expect(FavouriteMirrorMatch.song(Self.song(artist: "Lowe"), byRecording: [], candidates: [candidate],
                                          separate: []) == nil)
        // A candidate tagged as another recording is not this song, whatever its name.
        #expect(FavouriteMirrorMatch.song(Self.song(mbid: Self.rec), byRecording: [],
                                          candidates: [Self.nd("nd-1", mbid: Self.other)], separate: []) == nil)
        // A candidate in Finds or Discover's library is never taken.
        #expect(FavouriteMirrorMatch.song(Self.song(), byRecording: [], candidates: [Self.nd("nd-1", library: 7)],
                                          separate: [7]) == nil)
        // An empty title never matches.
        #expect(FavouriteMirrorMatch.song(Self.song(title: "  "), byRecording: [],
                                          candidates: [Self.nd("nd-1", "  ")], separate: []) == nil)
        // The same row listed twice is one candidate.
        #expect(FavouriteMirrorMatch.song(Self.song(), byRecording: [], candidates: [candidate, candidate], separate: []) == "nd-1")
    }

    // MARK: - Albums and artists

    @Test func mirror_albumByMBIDElseOne() {
        func album(_ id: String, _ name: String = "Things We Lost", artist: String = "Low", mbid: MBID? = nil) -> Album {
            Album(id: id, name: name, artist: artist, songCount: 10, duration: 2000, releaseGroupMBID: mbid)
        }
        let item = FavouriteMirrorItem(kind: .album, title: "Things We Lost", artist: "Low", mbid: Self.rec)
        // By MusicBrainz id when both carry one (lowest id when several).
        #expect(FavouriteMirrorMatch.album(item, candidates: [album("al-9", "Other", mbid: Self.rec),
                                                              album("al-5", "Other 2", mbid: Self.rec)]) == "al-5")
        // Else exactly one with the same folded album artist and title.
        #expect(FavouriteMirrorMatch.album(item, candidates: [album("al-1", "things we lost", artist: "LOW")]) == "al-1")
        #expect(FavouriteMirrorMatch.album(item, candidates: [album("al-1"), album("al-2")]) == nil)
        #expect(FavouriteMirrorMatch.album(item, candidates: [album("al-1", artist: "Lowe")]) == nil)
        // A candidate tagged as another release group is not this album.
        #expect(FavouriteMirrorMatch.album(item, candidates: [album("al-1", mbid: Self.other)]) == nil)
        // Without ids on either side, the name rung.
        let plain = FavouriteMirrorItem(kind: .album, title: "Things We Lost", artist: "Low")
        #expect(FavouriteMirrorMatch.album(plain, candidates: [album("al-3", mbid: Self.other)]) == "al-3")
    }

    @Test func mirror_artistByMBIDElseOne() {
        func artist(_ id: String, _ name: String = "Low", mbid: MBID? = nil) -> Artist {
            Artist(id: id, name: name, albumCount: 3, mbid: mbid)
        }
        let item = FavouriteMirrorItem(kind: .artist, title: "Low", mbid: Self.rec)
        #expect(FavouriteMirrorMatch.artist(item, candidates: [artist("ar-2", "Low (US)", mbid: Self.rec),
                                                               artist("ar-1", "Low")]) == "ar-2")
        #expect(FavouriteMirrorMatch.artist(item, candidates: [artist("ar-1", "LÓW")]) == "ar-1")
        #expect(FavouriteMirrorMatch.artist(item, candidates: [artist("ar-1"), artist("ar-2")]) == nil)
        #expect(FavouriteMirrorMatch.artist(item, candidates: [artist("ar-1", mbid: Self.other)]) == nil)
        #expect(FavouriteMirrorMatch.artist(item, candidates: [artist("ar-1", "Lowe")]) == nil)
    }

    // MARK: - The pending list

    @Test func ledger_unfavouriteOfAStillPendingFavouriteDropsIt() {
        var ledger = FavouriteMirrorLedger(navidromeAccount: "acct")
        ledger.ask(.song, "song:1", wants: true, now: Self.t0)
        #expect(ledger.waitingCount == 1)
        ledger.ask(.song, "song:1", wants: false, now: Self.t0)
        #expect(ledger.entries.isEmpty, "a still-pending favourite is simply dropped")
    }

    @Test func ledger_unfavouriteOfAPairKeepsThePair() {
        var ledger = FavouriteMirrorLedger(navidromeAccount: "acct")
        ledger.ask(.song, "song:1", wants: true, now: Self.t0)
        ledger.update(.song, "song:1") { $0.navidromeId = "nd-1"; $0.done = true }
        #expect(ledger.waitingCount == 0)
        ledger.ask(.song, "song:1", wants: false, now: Self.t0)
        let entry = try? #require(ledger.entry(.song, "song:1"))
        #expect(entry?.navidromeId == "nd-1" && entry?.wants == false && entry?.done == false)
        #expect(ledger.waitingCount == 0, "an unfavourite isn't a favourite waiting")
        // An unfavourite with nothing saved needs a fresh match.
        ledger.ask(.album, "album:9", wants: false, now: Self.t0)
        #expect(ledger.entry(.album, "album:9")?.navidromeId == nil && ledger.entry(.album, "album:9")?.wants == false)
    }

    @Test func mirror_pendingRetriedThenDropped() {
        var ledger = FavouriteMirrorLedger(navidromeAccount: "acct")
        ledger.ask(.song, "song:1", wants: true, now: Self.t0)
        // Due at once; once tried, at most once a day.
        #expect(ledger.due(now: Self.t0).map(\.aurralId) == ["song:1"])
        ledger.noteTried(.song, "song:1", now: Self.t0)
        #expect(ledger.due(now: Self.t0.addingTimeInterval(86_399)).isEmpty)
        #expect(ledger.due(now: Self.t0.addingTimeInterval(86_400)).map(\.aurralId) == ["song:1"])
        // A clock that went back never stops the tries.
        #expect(ledger.due(now: Self.t0.addingTimeInterval(-60)).map(\.aurralId) == ["song:1"])
        // Each item on its own day: one tried now isn't held back by another's try.
        ledger.ask(.album, "album:1", wants: true, now: Self.t0.addingTimeInterval(3_600))
        #expect(ledger.due(now: Self.t0.addingTimeInterval(7_200)).map(\.aurralId) == ["album:1"])
        ledger.remove(.album, "album:1")
        // Fourteen days on, it is still kept; after that it is dropped.
        ledger.expire(now: Self.t0.addingTimeInterval(14 * 86_400))
        #expect(ledger.waitingCount == 1)
        ledger.expire(now: Self.t0.addingTimeInterval(14 * 86_400 + 1))
        #expect(ledger.entries.isEmpty)
        // A pair that's done never expires (it is how an unfavourite finds its Navidrome item).
        ledger.ask(.song, "song:2", wants: true, now: Self.t0)
        ledger.update(.song, "song:2") { $0.navidromeId = "nd-2"; $0.done = true }
        ledger.expire(now: Self.t0.addingTimeInterval(30 * 86_400))
        #expect(ledger.entry(.song, "song:2")?.navidromeId == "nd-2")
    }

    @Test func ledger_atMost5000() {
        var ledger = FavouriteMirrorLedger(navidromeAccount: "acct")
        ledger.ask(.song, "song:done", wants: true, now: Self.t0)
        ledger.update(.song, "song:done") { $0.navidromeId = "nd"; $0.done = true }
        for i in 0..<5_000 {
            ledger.ask(.song, "song:\(i)", wants: true, now: Self.t0.addingTimeInterval(TimeInterval(i)))
        }
        #expect(ledger.entries.count == FavouriteMirrorLedger.maxEntries)
        #expect(ledger.entry(.song, "song:done") == nil, "a done pair goes before anything waiting")
        ledger.ask(.song, "song:new", wants: true, now: Self.t0.addingTimeInterval(9_999))
        #expect(ledger.entries.count == FavouriteMirrorLedger.maxEntries)
        #expect(ledger.entry(.song, "song:0") == nil, "then the oldest waiting")
        #expect(ledger.entry(.song, "song:new") != nil)
    }

    @Test func ledger_roundTripsAndRefusesAnotherVersion() throws {
        var ledger = FavouriteMirrorLedger(navidromeAccount: "acct")
        ledger.ask(.artist, "artist:a1", wants: true, now: Self.t0)
        ledger.update(.artist, "artist:a1") {
            $0.item = FavouriteMirrorItem(kind: .artist, title: "Low", mbid: Self.rec)
            $0.navidromeId = "ar-1"; $0.sending = true
        }
        let dir = FileManager.default.temporaryDirectory.appending(path: "FavouriteMirror-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = FavouriteMirrorFile(root: dir, scope: "abc123")
        #expect(file.url.path.hasSuffix("Magpie/Audio/abc123/favourite-mirror-abc123.json"))
        try file.save(ledger)
        #expect(file.load(navidromeAccount: "acct") == ledger)
        // Another Navidrome account never inherits this one's list.
        #expect(file.load(navidromeAccount: "other").entries.isEmpty)
        // A damaged file reads as empty (nothing is sent on its word).
        try Data("{".utf8).write(to: file.url)
        #expect(file.load(navidromeAccount: "acct").entries.isEmpty)
        // A scope that isn't a scope name is refused.
        #expect(throws: (any Error).self) { try FavouriteMirrorFile(root: dir, scope: "../x").save(ledger) }
    }
}
