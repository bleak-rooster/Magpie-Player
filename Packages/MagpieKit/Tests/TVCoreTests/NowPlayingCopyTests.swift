import Foundation
import MagpieCore
import Testing
@testable import TVCore

/// Round 32 T3 (owner, 2026-12-06): Now Playing's words and times on the TV (plan §5.9; D474, D475).
struct NowPlayingCopyTests {
    @Test func findLineOnlyForAFind() {
        let find = Song(id: "f1", title: "Late Bloom", artist: "Kestrel", album: "Rooks", duration: 200, libraryId: 7)
        let main = Song(id: "m1", title: "Early", artist: "Kestrel", album: "Rooks", duration: 200, libraryId: 1)
        let unknown = Song(id: "u1", title: "Somewhere", artist: "Kestrel", album: "Rooks", duration: 200)
        #expect(TVFinds.isFind(find, findsLibraryId: 7))
        #expect(!TVFinds.isFind(main, findsLibraryId: 7))
        #expect(!TVFinds.isFind(unknown, findsLibraryId: 7))
        #expect(!TVFinds.isFind(find, findsLibraryId: nil))
        #expect(TVNowPlayingCopy.findLine == "Find · not counted")
        #expect(TVNowPlayingCopy.findSymbol == "sparkles")
    }

    @Test func linesAreThePhones() {
        #expect(TVNowPlayingCopy.didntPlay == "This song didn't play. Try it again, or skip to the next one.")
        #expect(TVNowPlayingCopy.upNext == "Up Next")
        #expect(TVNowPlayingCopy.subtitle(artist: "Kestrel", album: "Rooks") == "Kestrel — Rooks")
        #expect(TVNowPlayingCopy.subtitle(artist: "Kestrel", album: "") == "Kestrel")
    }

    @Test func timesAsTheStandardLayout() {
        #expect(TVNowPlayingCopy.elapsed(72) == "1:12")
        #expect(TVNowPlayingCopy.remaining(position: 72, duration: 223) == "\u{2212}2:31")
        #expect(TVNowPlayingCopy.elapsed(3725) == "1:02:05")
        #expect(TVNowPlayingCopy.elapsed(.nan) == "0:00")
        #expect(TVNowPlayingCopy.elapsed(-5) == "0:00")
        #expect(TVNowPlayingCopy.remaining(position: 10, duration: nil) == "")
        #expect(TVNowPlayingCopy.remaining(position: 300, duration: 200) == "\u{2212}0:00")
        #expect(TVNowPlayingCopy.elapsed(1e300) == TVNowPlayingCopy.elapsed(TVNowPlayingCopy.longest))
    }
}
