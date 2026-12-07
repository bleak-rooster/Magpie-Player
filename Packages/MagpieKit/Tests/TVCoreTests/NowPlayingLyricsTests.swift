import Foundation
import MagpieCore
import Testing
@testable import TVCore

/// Round 33 N1 (owner, 2026-12-08): the TV's Lyrics view — which words it shows, and which synced line is being sung
/// (D510, D511).
struct NowPlayingLyricsTests {
    private let synced = Lyrics(synced: true, lines: [
        LyricLine(start: 5, text: "First light"),
        LyricLine(start: 9.5, text: "Over the rooks"),
        LyricLine(start: 14, text: ""),
        LyricLine(start: 20, text: "Home again"),
    ])

    /// The current line is the last one that has started; none before the first.
    @Test func currentLineFollowsThePosition() {
        let content = TVLyricsContent(synced)
        #expect(content.currentLine(at: 0) == nil)
        #expect(content.currentLine(at: 4.99) == nil)
        #expect(content.currentLine(at: 5) == 0)
        #expect(content.currentLine(at: 9.4) == 0)
        #expect(content.currentLine(at: 9.5) == 1)
        #expect(content.currentLine(at: 15) == 2)
        #expect(content.currentLine(at: 3600) == 3)
        // A position that isn't a number never picks a line.
        #expect(content.currentLine(at: .nan) == nil)
        #expect(content.currentLine(at: -.infinity) == nil)
    }

    /// Synced lines keep their times (an empty line shows as a note); unsynced words are plain lines, never followed.
    @Test func syncedAndUnsyncedContent() {
        guard case .synced(let lines) = TVLyricsContent(synced) else {
            Issue.record("synced lyrics should be synced"); return
        }
        #expect(lines.map(\.text) == ["First light", "Over the rooks", "\u{266A}", "Home again"])
        #expect(lines.map(\.start) == [5, 9.5, 14, 20])

        let plain = TVLyricsContent(Lyrics(synced: false, lines: [LyricLine(text: "Verse one"), LyricLine(text: "")]))
        #expect(plain == .plain(["Verse one", ""]))
        #expect(plain.currentLine(at: 30) == nil)
    }

    /// No lyrics, an empty list, or only blank lines: "No lyrics for this song".
    @Test func nothingToShowIsNone() {
        #expect(TVLyricsContent(nil) == .none)
        #expect(TVLyricsContent(Lyrics(synced: true, lines: [])) == .none)
        #expect(TVLyricsContent(Lyrics(synced: false, lines: [LyricLine(text: "  "), LyricLine(text: "")])) == .none)
        #expect(TVNowPlayingCopy.noLyrics == "No lyrics for this song")
    }

    /// Fix round 1 (M1): the queue's line for nothing coming says the music stops only when nothing repeats.
    @Test func nothingNextFollowsRepeat() {
        #expect(TVNowPlayingCopy.nothingNext(repeats: false)
                == "Nothing else is queued. When this song ends, the music stops.")
        #expect(TVNowPlayingCopy.nothingNext(repeats: true) == "Nothing else is queued.")
    }

    /// Synced lyrics whose lines carry no times are shown as plain words, in order; a line whose time isn't a number
    /// is left out, and lines out of order are put in time order.
    @Test func untimedOrDisorderedSyncedLines() {
        let untimed = Lyrics(synced: true, lines: [LyricLine(text: "One"), LyricLine(text: "Two")])
        #expect(TVLyricsContent(untimed) == .plain(["One", "Two"]))
        let bad = Lyrics(synced: true, lines: [LyricLine(start: .nan, text: "One"), LyricLine(start: 3, text: "Two"),
                                               LyricLine(start: 1, text: "Zero")])
        guard case .synced(let lines) = TVLyricsContent(bad) else { Issue.record("expected synced"); return }
        #expect(lines.map(\.text) == ["Zero", "Two"])
    }
}
