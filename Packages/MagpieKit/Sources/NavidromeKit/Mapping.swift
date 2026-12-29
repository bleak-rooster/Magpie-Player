import Foundation
import MagpieCore

/// DTO → domain mapping. MBIDs are always built with `MBID(_:)` so one bad ID cannot drop a response.
enum Mapping {
    static let variousArtists = "Various Artists"

    static func mbid(_ s: String?) -> MBID? { s.flatMap { MBID($0) } }

    /// Nil when the file carries none of the four values.
    static func replayGain(_ trackGain: Double?, _ albumGain: Double?, _ trackPeak: Double?, _ albumPeak: Double?) -> ReplayGain? {
        guard trackGain != nil || albumGain != nil || trackPeak != nil || albumPeak != nil else { return nil }
        return ReplayGain(trackGain: trackGain, albumGain: albumGain, trackPeak: trackPeak, albumPeak: albumPeak)
    }

    static func song(_ d: SubsonicSong) -> Song {
        var song = Song(id: d.id, title: d.title ?? "", artist: d.artist ?? "", artistId: d.artistId,
             album: d.album ?? "", albumId: d.albumId, track: d.track, disc: d.discNumber,
             duration: d.duration ?? 0, suffix: d.suffix, bitRate: d.bitRate, coverArtId: d.coverArt,
             recordingMBID: mbid(d.musicBrainzId), isrcs: d.isrc ?? [], libraryId: nil,
             starred: d.starred != nil, genre: d.genre,
             replayGain: replayGain(d.replayGain?.trackGain, d.replayGain?.albumGain,
                                    d.replayGain?.trackPeak, d.replayGain?.albumPeak))
        song.samplingRate = d.samplingRate.flatMap { $0 > 0 ? $0 : nil }
        song.bitDepth = d.bitDepth.flatMap { $0 > 0 ? $0 : nil }
        return song
    }

    static func song(_ d: NativeSong) -> Song {
        var song = Song(id: d.id, title: d.title ?? "", artist: d.artist ?? "", artistId: d.artistId,
             album: d.album ?? "", albumId: d.albumId, track: d.trackNumber, disc: d.discNumber,
             duration: d.duration ?? 0, suffix: d.suffix, bitRate: d.bitRate,
             coverArtId: d.hasCoverArt == true ? "mf-\(d.id)" : nil,
             recordingMBID: mbid(d.mbzRecordingID),
             artistMBID: mbid(d.mbzArtistId) ?? mbid(d.participants?.artist?.first?.mbzArtistId),
             isrcs: d.tags?.isrc ?? [], libraryId: d.libraryId,
             starred: d.starred ?? false, createdAt: date(d.createdAt), genre: d.genre,
             replayGain: replayGain(d.rgTrackGain, d.rgAlbumGain, d.rgTrackPeak, d.rgAlbumPeak))
        song.samplingRate = d.sampleRate.flatMap { $0 > 0 ? $0 : nil }
        song.bitDepth = d.bitDepth.flatMap { $0 > 0 ? $0 : nil }
        return song
    }

    /// Shared: creating a formatter per song is slow. `ISO8601DateFormatter` is thread-safe.
    nonisolated(unsafe) private static let iso8601 = ISO8601DateFormatter()

    /// An ISO 8601 time with any number of fraction digits (Navidrome sends nine); no zone designator reads as
    /// UTC (Navidrome stores UTC). Nil when unreadable.
    static func date(_ s: String?) -> Date? {
        guard var text = s else { return nil }
        var fraction = 0.0
        if let dot = text.firstIndex(of: ".") {
            let end = text[text.index(after: dot)...].firstIndex { !$0.isNumber } ?? text.endIndex
            fraction = Double("0" + text[dot..<end]) ?? 0
            text.removeSubrange(dot..<end)
        }
        if let t = text.firstIndex(of: "T"), !text[t...].contains(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) {
            text += "Z"
        }
        return iso8601.date(from: text).map { $0.addingTimeInterval(fraction) }
    }

    /// Disc, then track; songs without numbers keep server order at the end of their disc.
    static func ordered(_ songs: [Song]) -> [Song] {
        songs.enumerated().sorted { a, b in
            let (x, y) = (a.element, b.element)
            if (x.disc ?? 1) != (y.disc ?? 1) { return (x.disc ?? 1) < (y.disc ?? 1) }
            if (x.track ?? Int.max) != (y.track ?? Int.max) { return (x.track ?? Int.max) < (y.track ?? Int.max) }
            return a.offset < b.offset
        }.map(\.element)
    }

    static func album(_ d: SubsonicAlbum, withSongs: Bool = false) -> Album {
        let songs = withSongs ? ordered((d.song ?? []).map(song)) : nil
        let artist = d.isCompilation == true ? variousArtists : (d.artist ?? "")
        // Subsonic `musicBrainzId` on an album is the release id, not the release group: leave RG nil.
        return Album(id: d.id, name: d.name ?? "", artist: artist, artistId: d.artistId, year: d.year,
                     songCount: d.songCount ?? songs?.count ?? 0, duration: d.duration ?? 0,
                     coverArtId: d.coverArt, releaseGroupMBID: nil, songs: songs, starred: d.starred != nil,
                     created: date(d.created), playCount: d.playCount,
                     originalYear: d.originalReleaseDate?.year.flatMap { $0 > 0 ? $0 : nil })
            .playedAt(date(d.played).flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil })   // Round 47 C2 (D739; fix M2: a zero time is none)
    }

    /// A native `/api/album` row (round 15 C4): the same album getAlbumList2 gives, with its release group and plays.
    static func album(_ d: NativeAlbum) -> Album {
        let hash = d.imageHash.flatMap { $0.isEmpty ? nil : $0 }
        return Album(id: d.id, name: d.name ?? "", artist: d.compilation == true ? variousArtists : (d.albumArtist ?? ""),
                     artistId: d.albumArtistId, year: d.maxYear.flatMap { $0 > 0 ? $0 : nil },
                     songCount: d.songCount ?? 0, duration: d.duration ?? 0,
                     coverArtId: "al-\(d.id)" + (hash.map { "_\($0)" } ?? ""),
                     releaseGroupMBID: mbid(d.mbzReleaseGroupId), songs: nil, starred: d.starred ?? false,
                     created: date(d.createdAt), playCount: d.playCount, originalYear: leadingYear(d.originalDate))
    }

    /// The year at the start of a date ("1975-06-01" or "1975"); nil when empty or not a year.
    static func leadingYear(_ date: String?) -> Int? {
        guard let date, date.count >= 4, let year = Int(date.prefix(4)), year > 0 else { return nil }
        return year
    }

    static func artist(_ d: SubsonicArtist) -> Artist {
        Artist(id: d.id, name: d.name ?? "", albumCount: d.albumCount ?? d.album?.count ?? 0,
               coverArtId: d.coverArt, mbid: mbid(d.musicBrainzId), starred: d.starred != nil)
    }

    /// A native `/api/artist` row (every role). Its picture is Navidrome's `ar-` cover id unless the server says it
    /// has none.
    static func artist(_ d: NativeArtist) -> Artist {
        Artist(id: d.id, name: d.name ?? "", albumCount: d.albumCount ?? 0,
               coverArtId: d.imageAbsent == true ? nil : "ar-\(d.id)", mbid: mbid(d.mbzArtistId),
               starred: d.starred ?? false)
    }

    static func playlist(_ d: SubsonicPlaylist) -> Playlist {
        Playlist(id: d.id, name: d.name ?? "", songCount: d.songCount ?? d.entry?.count ?? 0,
                 duration: d.duration ?? 0, coverArtId: d.coverArt, owner: d.owner, readOnly: d.readonly,
                 changed: date(d.changed))
    }

    /// Prefers synced lyrics; line starts arrive in milliseconds.
    static func lyrics(_ list: SubsonicBody.LyricsList?) -> Lyrics? {
        guard let all = list?.structuredLyrics, !all.isEmpty else { return nil }
        let chosen = all.first { $0.synced == true && !($0.line ?? []).isEmpty }
            ?? all.first { !($0.line ?? []).isEmpty }
        guard let chosen else { return nil }
        let synced = chosen.synced == true
        let lines = (chosen.line ?? []).map { l in
            LyricLine(start: synced ? l.start.map { $0 / 1000 } : nil, text: l.value ?? "")
        }
        return Lyrics(synced: synced, lines: lines)
    }
}

extension Album {
    /// Round 47 C2 (D739): the album with the server's last played time.
    func playedAt(_ date: Date?) -> Album {
        var album = self
        album.played = date
        return album
    }
}
