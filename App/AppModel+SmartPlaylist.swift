import AudioMuseKit
import Foundation
import MagpieCore
import NavidromeKit
import Observation
import Playback

/// Round 41 A3 (owner, 2026-12-16; plan decisions 14, 15, 29, 30; D609, D612, D613): a temporary "Smart playlist" made
/// from one song: the song first, then songs that sound like it, in a sheet with Play, Shuffle and Save as playlist. It
/// doesn't start by itself, so it never replaces a queue by surprise; closing it forgets it (a queue already playing goes
/// on). Its length is Settings › AudioMuse-AI's.
struct SmartPlaylistRequest: Identifiable {
    let id = UUID()
    let song: Song
}

enum SmartPlaylistCopy {
    static let menuItem = "Smart playlist"
    static let symbol = "sparkles.rectangle.stack"
    static func title(_ song: String) -> String { "Songs like \u{201C}\(song)\u{201D}" }
    static let play = "Play"
    static let shuffle = "Shuffle"
    static let save = "Save as playlist"
    static func likeName(_ song: String) -> String { "Like \(song)" }
    static func saved(_ name: String) -> String { "Saved as \u{201C}\(name)\u{201D}" }
    static let making = "Finding songs like this…"
    static let none = "Couldn't find songs like this yet."
    static let failed = "Couldn't find songs like this just now."
    static let tryAgain = "Try again"
    static let signedOut = "Smart playlists need you to sign in again."
    static let openSettings = "Open Settings"
    static func count(_ n: Int, wanted: Int) -> String {
        n < wanted ? "\(n) \(n == 1 ? "song" : "songs"), all that fit" : "\(n) songs"
    }
    static let lengthLabel = "Smart playlist length"
    static func lengthValue(_ n: Int) -> String { "\(n) songs" }
    /// Not in the plan's list; the web's words for the same two cases.
    static let saveUnknown = "Couldn't tell whether the playlist was saved. Look in Playlists before trying again."
    static let saveFailed = "Couldn't save the playlist just now."
}

extension AppModel {
    /// "Smart playlist" in a song's menu: a library song that isn't a find or one of Aurral's copies, online, with
    /// AudioMuse-AI connected and signed in (a phone-only song has no library id to ask about).
    func smartPlaylistAvailable(for song: Song) -> Bool {
        audioMuseReady && !isFind(song) && !knownAurralSongIds.contains(song.id) && !OfflineCatalog.isLocalId(song.id)
    }

    /// Opens the sheet (RootView presents it).
    func openSmartPlaylist(for song: Song) {
        guard smartPlaylistAvailable(for: song) else { return }
        suggestionsState.smartRequest = SmartPlaylistRequest(song: song)
    }

    func makeSmartPlaylist(from song: Song) -> SmartPlaylistMaker {
        SmartPlaylistMaker(model: self, seed: song, length: suggestionsState.smartLength)
    }
}

/// One smart playlist on its way, and its Save.
@MainActor @Observable final class SmartPlaylistMaker {
    enum Phase: Equatable {
        case making
        case ready([Song])
        /// AudioMuse-AI answered and has no songs like this.
        case none
        /// An outage (or a lookup that failed): Try again.
        case failed
        /// Open Settings.
        case signedOut
    }

    private(set) var phase = Phase.making
    /// The name it was saved under: the saved line replaces the button.
    private(set) var saved: String?
    /// What the last Save has to say when it didn't finish.
    private(set) var saveNotice: String?
    private(set) var isSaving = false

    let seed: Song
    let length: Int
    @ObservationIgnored private unowned let model: AppModel
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    /// An answer to Save was lost and the playlists couldn't be read back: nothing is sent again until they are.
    @ObservationIgnored private var unsure = false

    init(model: AppModel, seed: Song, length: Int) { self.model = model; self.seed = seed; self.length = length }

    var name: String { SmartPlaylistCopy.likeName(seed.title) }

    var songs: [Song] { if case .ready(let songs) = phase { songs } else { [] } }

    var countLine: String? {
        guard case .ready(let songs) = phase else { return nil }
        return SmartPlaylistCopy.count(songs.count, wanted: length)
    }

    // MARK: - Making

    /// Try again (and the first start from the sheet): one run at a time.
    func start() {
        task?.cancel()
        task = Task { [weak self] in await self?.make() }
    }

    /// Leaving the sheet: what is on its way stops, and nothing is shown or counted for it.
    func stop() {
        task?.cancel(); task = nil
        run += 1
    }

    func make() async {
        run += 1
        let mine = run
        phase = .making
        guard let deps = model.suggestionDeps() else { phase = .failed; return }
        if model.audioMuseNeedsSignIn { phase = .signedOut; return }
        do {
            let limiter = model.suggestionsState.limiter
            // Where the starting song lies: an Aurral copy or a missing song has no songs like it to offer here, and its
            // library is the only one the rest may come from.
            guard let place = try await SuggestionLookup.places([seed.id], deps: deps, limiter: limiter)[seed.id],
                  !deps.barredByPlace(place) else {
                guard run == mine, !Task.isCancelled else { return }
                phase = .none
                return
            }
            let rule = deps.libraryRule([place])
            let answer = try await deps.similar(SimilarMix.request(seed.id, length: length))
            deps.report(.success(()))
            let first = SimilarSong(id: seed.id, title: seed.title, artist: seed.artist)
            var found: [String: Song] = [:]
            var barred = deps.barredIds
            var mix: [SimilarSong] = []
            // Each looked up in the library, a set at a time in one read: what is gone, finds, Aurral's copies and songs
            // from other libraries are left out and the next ones fill their places (the kit's "make it again with them").
            while true {
                mix = SimilarMix.songs(from: first, answer: answer, length: length, barred: barred)
                let missing = mix.map(\.id).filter { $0 != seed.id && found[$0] == nil }
                if missing.isEmpty { break }
                let read = try await SuggestionLookup.places(Array(missing.prefix(100)), deps: deps, limiter: limiter)
                for id in missing.prefix(100) {
                    if let place = read[id], !deps.barredByPlace(place), rule.allows(libraryId: place.song.libraryId) {
                        found[id] = place.song
                    } else {
                        barred.insert(id)
                    }
                }
            }
            guard run == mine, !Task.isCancelled else { return }
            let songs = mix.compactMap { $0.id == seed.id ? seed : found[$0.id] }
            phase = songs.count > 1 ? .ready(songs) : .none
        } catch {
            guard run == mine, !Task.isCancelled, !SuggestionEntry.isCut(error) else { return }
            switch error {
            case AudioMuseError.unknownSong: phase = .none   // it hasn't heard the song: an answer
            case AudioMuseError.needsSignIn: phase = .signedOut
            case AudioMuseError.notReady:
                deps.report(.failure(.notReady))
                phase = .failed
            default: phase = .failed
            }
        }
    }

    // MARK: - Saving

    /// Save as playlist: one `createPlaylist`; after a lost answer the playlists are read back before anything is sent
    /// again; after it, the button is the saved line.
    func save() async {
        guard case .ready(let songs) = phase, saved == nil, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        saveNotice = nil
        let ids = songs.map(\.id)
        if unsure {
            switch await arrived(ids) {
            case .found: return done()
            case .unreadable: saveNotice = SmartPlaylistCopy.saveUnknown; return
            case .absent: unsure = false
            }
        }
        do {
            if try await model.createPlaylist(named: name, songIds: ids) != nil { return done() }
            // No id back: sent but unnamed, or not sent at all. Read back before saying either.
            switch await arrived(ids) {
            case .found: done()
            case .absent: saveNotice = SmartPlaylistCopy.saveFailed
            case .unreadable: unsure = true; saveNotice = SmartPlaylistCopy.saveUnknown
            }
        } catch PlaylistEditError.outcomeUnknown {
            unsure = true
            saveNotice = SmartPlaylistCopy.saveUnknown
        } catch {
            guard !SuggestionEntry.isCut(error) else { return }
            saveNotice = PlaylistEditError.message(for: error)
        }
    }

    private func done() {
        saved = name
        saveNotice = nil
        unsure = false
    }

    private enum Arrival { case found, absent, unreadable }

    /// Is the playlist there, with these songs, in this order?
    private func arrived(_ wanted: [String]) async -> Arrival {
        do {
            let lists = try await model.request { try await $0.playlists() }.filter { $0.name == self.name }
            for list in lists {
                let ids = try await model.request { [id = list.id] in try await $0.playlist(id: id) }.1.map(\.id)
                if ids == wanted { return .found }
            }
            return .absent
        } catch {
            return .unreadable
        }
    }
}
