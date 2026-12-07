import Foundation
import MagpieCore

/// Round 33 N1 (owner, 2026-12-08; R5, D510, D511): what the TV's Lyrics view shows for a song. Synced lyrics keep their
/// times and follow the song (the line being sung is the last one that has started); unsynced words are plain lines,
/// scrolled by hand; no lyrics, or only blank lines, is "No lyrics for this song". The phone's rule
/// (`LyricsTimeline`, App) as a pure TVCore type, so the TV doesn't link App files.
public enum TVLyricsContent: Sendable, Equatable {
    /// A synced line: when it starts (seconds into the song) and its words ("♪" for an instrumental gap).
    public struct Line: Sendable, Equatable {
        public let start: TimeInterval
        public let text: String
    }

    case synced([Line])
    case plain([String])
    case none

    /// The note shown for a synced line with no words (an instrumental gap), as the phone does.
    public static let gapNote = "\u{266A}"

    public init(_ lyrics: Lyrics?) {
        guard let lyrics,
              lyrics.lines.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        else { self = .none; return }
        if lyrics.synced {
            // A time that isn't a number is left out; a negative one starts the song; out of order is put in order.
            let timed = lyrics.lines.compactMap { line -> Line? in
                guard let start = line.start, start.isFinite else { return nil }
                return Line(start: max(0, start), text: line.text.isEmpty ? Self.gapNote : line.text)
            }
            if !timed.isEmpty {
                self = .synced(timed.enumerated().sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }
                    .map(\.element))
                return
            }
        }
        self = .plain(lyrics.lines.map(\.text))
    }

    /// The synced line being sung at `position`: the last one that has started. Nil before the first line, for
    /// unsynced or absent lyrics, and for a position that isn't a number.
    public func currentLine(at position: TimeInterval) -> Int? {
        guard case .synced(let lines) = self, position.isFinite else { return nil }
        var low = 0, high = lines.count   // the first line starting after `position`
        while low < high {
            let mid = (low + high) / 2
            if lines[mid].start <= position { low = mid + 1 } else { high = mid }
        }
        return low == 0 ? nil : low - 1
    }
}

/// Round 33 N1 (owner, 2026-12-08; R5, D508): Now Playing's sizes from the space it is given (the screen less its safe
/// area), never fixed sizes that can run off a television. Every TV is 1920×1080 points (a 4K set at 2×), but a zoomed
/// or overscan-trimmed screen gives less, so everything scales from the width and height.
public struct TVNowPlayingLayout: Sendable, Equatable {
    /// The scrubber with its times and the transport row, in points at the system's text sizes (an estimate the cover
    /// leaves room for). Fix round 1 (M5): it covers the scrubber's 44-point track, its 10-point gap and the times line
    /// (about 30 points at `.caption`), and the transport row's tallest button (Play/Pause, 116 points) with room for
    /// its focus lift (about 10 % more, about 12 points each side): 44 + 10 + 30 + 116 + 24 ≈ 224, rounded up to 250.
    /// The gaps between the rows are `sectionGap`, counted separately.
    public static let controls: Double = 250

    /// Now Playing's cover, square.
    public let coverSide: Double
    /// The smaller cover beside the Queue and Lyrics lists.
    public let sideCoverSide: Double
    /// Between the cover and the words beside it.
    public let columnGap: Double
    /// Between the cover row, the scrubber and the transport row.
    public let sectionGap: Double
    /// Room kept for the scrubber and the transport row.
    public let controlsHeight: Double
    /// The narrowest the title column (or a list) may become.
    public let minimumTextWidth: Double

    public init(width: Double, height: Double) {
        let w = width.isFinite ? max(0, width) : 0
        let h = height.isFinite ? max(0, height) : (width.isFinite ? max(0, width) : 0)
        columnGap = w * 0.04
        sectionGap = h * 0.04
        controlsHeight = min(Self.controls, h * 0.4)
        minimumTextWidth = min(560, w * 0.4)
        coverSide = max(0, min(h - controlsHeight - sectionGap * 2, h * 0.56, w * 0.36))
        sideCoverSide = max(0, min(h * 0.42, w * 0.24))
    }
}
