import Foundation
import MagpieCore
import NavidromeKit
import Observation
import os

/// Round 29 E3 (owner, 2026-11-23, Q4; D389): the favourite mirror's state beside the session (one object, so
/// `AppModel` holds a single property for it).
@MainActor @Observable final class FavouriteMirrorState {
    /// Favourites not in Navidrome yet: Settings › Navidrome's line while any wait.
    var waiting = 0
    /// The list of the library account in use (`scope`) for the Navidrome kept beside it; nil until read, and outside
    /// Aurral only.
    @ObservationIgnored var ledger: FavouriteMirrorLedger?
    /// The library scope the list was read for.
    @ObservationIgnored var scope: String?
    /// The mirror's work, one item after another (an item's favourite and unfavourite reach Navidrome in order).
    @ObservationIgnored var chain: Task<Void, Never>?
    /// Tests: the mirror's clock (the daily pass, the 14 days).
    @ObservationIgnored var now: () -> Date = { Date() }

    /// Sign-out, or the list no longer belongs to the session: nothing of it stays in memory.
    func forget() {
        chain?.cancel()
        chain = nil
        ledger = nil
        scope = nil
        waiting = 0
    }
}

/// Section 8's copy (D389, D390). Settings › Navidrome may name Navidrome.
enum FavouriteMirrorCopy {
    static let flowSongNote = "Favouriting a song from a flow also keeps it in your library."

    /// "1 favourite isn’t in Navidrome yet. …"; nil when none wait.
    static func waiting(_ count: Int) -> String? {
        switch count {
        case ..<1: nil
        case 1: "1 favourite isn\u{2019}t in Navidrome yet. Magpie adds it when Navidrome has the song."
        default: "\(count) favourites aren\u{2019}t in Navidrome yet. Magpie adds them when Navidrome has the songs."
        }
    }
}

/// Round 29 E3 (owner, 2026-11-23, Q4: "Have the functionality implemented from Aurral but ensure it also loads into
/// navidrome if it is set up like that"; D389, D390, D380).
///
/// - In Aurral only, Favourite and Unfavourite go to Aurral (`AppModel+Favourites.swift`, through the library session).
/// - After Aurral's OK, and only while a Navidrome account is kept beside Aurral only (`mirrorNavidromeClient`), the
///   same item is found in Navidrome (`FavouriteMirrorMatch`: by MusicBrainz id, else exactly one by folded names, a
///   song's length within 3 s; never a song by name alone; never Finds' or Discover's libraries).
/// - The pair is saved (with "sending") before Navidrome's star or unstar is sent (M6's rule); an entry still
///   "sending" is re-proven by reading Navidrome's starred state before anything is sent again.
/// - No match, or Navidrome not answering: Aurral's favourite stands, nothing is sent, and the item waits (at most
///   5,000, per library and Navidrome account); it is tried again when Navidrome next answers and at most once a day
///   while online, and dropped after 14 days. An unfavourite of a still-waiting favourite simply drops it.
/// - This file is the only one that sends a star or unstar to Navidrome in Aurral only (`scripts/check-writes.sh`).
extension AppModel {
    /// A kind and Aurral id: one item of the mirror's list.
    typealias FavouriteMirrorKey = (kind: FavouriteMirrorKind, id: String)

    /// What one item's step learnt: Navidrome says what Aurral says now (`done`); Navidrome answered and the item still
    /// waits (`answered`: no match yet, or it refused); nothing was asked of Navidrome (`notAsked`: Aurral didn't
    /// describe it, or the owner changed it meanwhile); Navidrome didn't answer (`unanswered`).
    enum FavouriteMirrorOutcome { case done, answered, notAsked, unanswered }

    /// The Navidrome account kept beside Aurral only, as the mirror's list names it (nil without one, or outside Aurral
    /// only): the same hash Navidrome (with Aurral) keys that account's libraries on.
    var favouriteMirrorAccount: String? {
        guard isAurralOnly, let saved = librarySource.navidromeBeside, let base = saved.endpoint.bases.first else { return nil }
        return FindsSetupStore.navidromeScope(base: base, username: saved.credentials.username)
    }

    /// The Navidrome account's Finds and Discover libraries, as Navidrome (with Aurral) last learnt them: never a match.
    var favouriteMirrorSeparateLibraries: Set<Int> {
        guard let account = favouriteMirrorAccount else { return [] }
        var ids = Set(appDefaults.array(forKey: Self.discoverLibrariesKey(account)) as? [Int] ?? [])
        if let finds = appDefaults.object(forKey: Self.findsLibraryKey(account)) as? Int { ids.insert(finds) }
        return ids
    }

    nonisolated static func flowNoteKey(_ scope: String) -> String { "magpie.favouriteMirror.flowNote." + scope }

    /// Hook from `setFavourite` once the library said OK (D389, D390). In Navidrome (with Aurral) nothing happens here.
    func favouriteTookInLibrary(_ target: FavouriteTarget, _ on: Bool) {
        guard isAurralOnly else { return }
        noteFlowSongFavourite(target, on)
        guard favouriteMirrorAccount != nil, loadMirrorLedger() else { return }
        let key = Self.mirrorKey(target)
        let now = favouriteMirror.now()
        let before = favouriteMirror.ledger?.entry(key.kind, key.id)
        favouriteMirror.ledger?.ask(key.kind, key.id, wants: on, now: now)
        // An unfavourite whose favourite never matched leaves nothing to send.
        guard favouriteMirror.ledger?.entry(key.kind, key.id) != nil else {
            if before != nil { _ = saveMirrorLedger() }
            return
        }
        _ = saveMirrorLedger()
        enqueueMirrorWork([key])
    }

    /// D390: the first favourite of a flow song in Aurral only says, once per account, that it keeps the song.
    private func noteFlowSongFavourite(_ target: FavouriteTarget, _ on: Bool) {
        guard on, case .song(let id) = target, id.hasPrefix("flow-song:"), let scope = navidromeScope,
              !appDefaults.bool(forKey: Self.flowNoteKey(scope)) else { return }
        appDefaults.set(true, forKey: Self.flowNoteKey(scope))
        libraryEdits.notify(FavouriteMirrorCopy.flowSongNote, symbol: "heart.circle", shown: .seconds(6))
    }

    /// Hook from `scenePhaseChanged`: Magpie became active (the launch's first phase included).
    func favouriteMirrorSceneChanged(active: Bool) {
        guard active else { return }
        runFavouriteMirrorPassIfDue()
    }

    /// The daily pass: what waits is tried again at most once a day while online; what waited 14 days is dropped.
    func runFavouriteMirrorPassIfDue() { runFavouriteMirrorPass(force: false) }

    /// A pass over what is due (`force`: everything still to do, as when Navidrome answers again).
    func runFavouriteMirrorPass(force: Bool) {
        guard isAurralOnly, favouriteMirrorAccount != nil, loadMirrorLedger(), var ledger = favouriteMirror.ledger else { return }
        let now = favouriteMirror.now()
        let count = ledger.entries.count
        ledger.expire(now: now)
        favouriteMirror.ledger = ledger
        if ledger.entries.count != count { _ = saveMirrorLedger() }
        guard !isOffline else { return }
        let keys = (force ? ledger.unfinished : ledger.due(now: now)).map { FavouriteMirrorKey(kind: $0.kind, id: $0.aurralId) }
        if !keys.isEmpty { enqueueMirrorWork(keys) }
    }

    /// Settings › Navidrome's count: favourites of this library waiting for the Navidrome beside it.
    var favouriteMirrorWaiting: Int {
        guard favouriteMirrorAccount != nil, favouriteMirror.scope == navidromeScope else { return 0 }
        return favouriteMirror.waiting
    }

    /// Waits for the mirror's work (tests; a pass started by an answer joins the chain).
    func favouriteMirrorSettled() async {
        var last: Task<Void, Never>?
        while let chain = favouriteMirror.chain, chain != last {
            await chain.value
            last = chain
        }
    }

    /// Sign-out: the list and the flow note's mark go (the file goes with the scope's downloads too).
    func forgetMirrorLedger(scope: String?) {
        if let scope = scope ?? favouriteMirror.scope {
            FavouriteMirrorFile(root: dataDirectory, scope: scope).erase()
            appDefaults.removeObject(forKey: Self.flowNoteKey(scope))
        }
        favouriteMirror.forget()
    }

    // MARK: - The list

    /// Reads the list for the session's library scope and the Navidrome beside it (once; again when either changed).
    private func loadMirrorLedger() -> Bool {
        guard let scope = navidromeScope, let account = favouriteMirrorAccount else { return false }
        if favouriteMirror.scope == scope, favouriteMirror.ledger?.navidromeAccount == account { return true }
        favouriteMirror.ledger = FavouriteMirrorFile(root: dataDirectory, scope: scope).load(navidromeAccount: account)
        favouriteMirror.scope = scope
        favouriteMirror.waiting = favouriteMirror.ledger?.waitingCount ?? 0
        return true
    }

    /// Saves the list, only while it still belongs to the session's scope (never into a switched-away library's folder).
    private func saveMirrorLedger() -> Bool {
        guard let ledger = favouriteMirror.ledger, let scope = favouriteMirror.scope, scope == navidromeScope else {
            return false
        }
        favouriteMirror.waiting = ledger.waitingCount
        do {
            try FavouriteMirrorFile(root: dataDirectory, scope: scope).save(ledger)
            return true
        } catch {
            Log.logger("session").error("favourite mirror not saved: \(Log.category(of: error), privacy: .public)")
            return false
        }
    }

    private static func mirrorKey(_ target: FavouriteTarget) -> FavouriteMirrorKey {
        switch target {
        case .song(let id): (.song, id)
        case .album(let id): (.album, id)
        case .artist(let id): (.artist, id)
        }
    }

    // MARK: - Mirroring

    private func enqueueMirrorWork(_ keys: [FavouriteMirrorKey]) {
        let previous = favouriteMirror.chain
        let generation = favouriteMirrorGeneration
        favouriteMirror.chain = Task { [weak self] in
            await previous?.value
            await self?.mirrorFavourites(keys, generation: generation)
        }
    }

    /// Whether the mirror may still act for the session it started under (not after a sign-out, a library switch,
    /// going offline, Navidrome signed out or another Navidrome account, or with its list belonging to another scope).
    private func favouriteMirrorCurrent(_ generation: Int, scope: String?) -> Bool {
        !Task.isCancelled && favouriteMirrorGeneration == generation && isAurralOnly && !isOffline
            && scope != nil && navidromeScope == scope && favouriteMirror.scope == scope
            && favouriteMirrorAccount != nil && favouriteMirror.ledger?.navidromeAccount == favouriteMirrorAccount
    }

    private func mirrorFavourites(_ keys: [FavouriteMirrorKey], generation: Int) async {
        let scope = favouriteMirror.scope
        guard favouriteMirrorCurrent(generation, scope: scope), let client = mirrorNavidromeClient else { return }
        let wasUnanswered = favouriteMirror.ledger?.unanswered ?? false
        var answered = false, unanswered = false
        let separate = favouriteMirrorSeparateLibraries
        // Navidrome's search is kept to its main libraries, never Finds' or Discover's (unknown: none matched).
        var canMatch = true
        if !separate.isEmpty {
            do {
                let main = try await client.musicFolders().map(\.id).filter { !separate.contains($0) }
                client.setLibraryScope(main)
                canMatch = !main.isEmpty
                answered = true
            } catch {
                canMatch = false
                if Self.navidromeAnswered(error) { answered = true } else { unanswered = true }
            }
        }
        if !unanswered {
            for key in keys {
                guard favouriteMirrorCurrent(generation, scope: scope) else { return }
                switch await mirrorOne(key, client: client, separate: separate, canMatch: canMatch, generation: generation) {
                case .done, .answered: answered = true
                case .notAsked: break
                case .unanswered: unanswered = true
                }
            }
        }
        guard favouriteMirrorCurrent(generation, scope: scope) else { return }
        if answered || unanswered { favouriteMirror.ledger?.unanswered = !answered }
        _ = saveMirrorLedger()
        // Navidrome answered after a time it didn't: what waits is tried now (D389: "when Navidrome next answers").
        if wasUnanswered, answered, let rest = favouriteMirror.ledger?.unfinished {
            let tried = Set(keys.map { "\($0.kind.rawValue)|\($0.id)" })
            let more = rest.map { FavouriteMirrorKey(kind: $0.kind, id: $0.aurralId) }
                .filter { !tried.contains("\($0.kind.rawValue)|\($0.id)") }
            if !more.isEmpty { enqueueMirrorWork(more) }
        }
    }

    /// One item: describe it from Aurral, re-prove a lost answer, find its Navidrome pair, save the pair, then send.
    /// The step stops as soon as the owner changes the item again (the newer step, queued behind, takes over).
    private func mirrorOne(_ key: FavouriteMirrorKey, client: NavidromeClient, separate: Set<Int>, canMatch: Bool,
                           generation: Int) async -> FavouriteMirrorOutcome {
        let scope = favouriteMirror.scope
        guard var entry = favouriteMirror.ledger?.entry(key.kind, key.id), !entry.done else { return .notAsked }
        let wants = entry.wants
        func still() -> Bool {
            favouriteMirrorCurrent(generation, scope: scope) && favouriteMirror.ledger?.entry(key.kind, key.id)?.wants == wants
        }
        favouriteMirror.ledger?.noteTried(key.kind, key.id, now: favouriteMirror.now())
        if entry.item == nil {
            // Aurral didn't describe it (yet): nothing is asked of Navidrome; tried again later.
            guard let item = try? await describeInAurral(key), still() else { return .notAsked }
            entry.item = item
            favouriteMirror.ledger?.update(key.kind, key.id) { $0.item = item }
        }
        // A lost answer is re-proven (Navidrome's starred state read) before anything is sent again.
        if entry.sending, let paired = entry.navidromeId {
            do {
                let starred = try await navidromeStarred(key.kind, paired, client: client)
                guard still() else { return .answered }
                if starred == wants { return finishMirrorEntry(key, wants: wants) }
            } catch {
                guard Self.navidromeAnswered(error) else { return .unanswered }
                guard still() else { return .answered }
                // Navidrome no longer has that item: the pair goes, and a fresh match is tried below.
                favouriteMirror.ledger?.update(key.kind, key.id) { $0.navidromeId = nil; $0.sending = false }
                entry.navidromeId = nil
                _ = saveMirrorLedger()
            }
        }
        if entry.navidromeId == nil {
            var found: String?
            if canMatch, let item = entry.item {
                do {
                    found = try await findInNavidrome(item, client: client, separate: separate)
                } catch {
                    return Self.navidromeAnswered(error) ? .answered : .unanswered
                }
            }
            guard still() else { return .answered }
            guard let found else {
                // No match: Aurral's favourite stands and waits; an unfavourite has nothing to undo in Navidrome.
                if !wants {
                    favouriteMirror.ledger?.remove(key.kind, key.id)
                    _ = saveMirrorLedger()
                }
                return .answered
            }
            entry.navidromeId = found
        }
        guard let target = entry.navidromeId else { return .notAsked }
        // The pair, marked "sending", is saved before anything goes to Navidrome (M6); if it can't be, nothing goes.
        favouriteMirror.ledger?.update(key.kind, key.id) { $0.navidromeId = target; $0.sending = true }
        guard favouriteMirrorCurrent(generation, scope: scope), saveMirrorLedger() else { return .notAsked }
        do {
            try await Self.sendMirrorStar(client, key.kind, target, wants)
        } catch {
            // The answer may be lost: the entry stays "sending" and is re-proven before anything is sent again.
            Log.logger("session").error("favourite mirror send failed: \(Log.category(of: error), privacy: .public)")
            return Self.navidromeAnswered(error) ? .answered : .unanswered
        }
        // Changed meanwhile: it stays "sending", so the newer step reads Navidrome back before it sends.
        guard still() else { return .answered }
        return finishMirrorEntry(key, wants: wants)
    }

    /// Navidrome says what Aurral says: a favourite's pair is kept (an unfavourite follows it), an unfavourite's goes.
    private func finishMirrorEntry(_ key: FavouriteMirrorKey, wants: Bool) -> FavouriteMirrorOutcome {
        if wants {
            favouriteMirror.ledger?.update(key.kind, key.id) { $0.sending = false; $0.done = true }
        } else {
            favouriteMirror.ledger?.remove(key.kind, key.id)
        }
        _ = saveMirrorLedger()
        return .done
    }

    /// What Aurral says about the item (the library session: Aurral's `/rest`).
    private func describeInAurral(_ key: FavouriteMirrorKey) async throws -> FavouriteMirrorItem {
        let id = key.id
        switch key.kind {
        case .song:
            let song = try await request { try await $0.song(id: id) }
            return FavouriteMirrorItem(kind: .song, title: song.title, artist: song.artist,
                                       duration: song.duration > 0 ? song.duration : nil, mbid: song.recordingMBID)
        case .album:
            let album = try await request { try await $0.album(id: id) }
            return FavouriteMirrorItem(kind: .album, title: album.name, artist: album.artist, mbid: album.releaseGroupMBID)
        case .artist:
            let artist = try await request { try await $0.artist(id: id) }.0
            return FavouriteMirrorItem(kind: .artist, title: artist.name, mbid: artist.mbid)
        }
    }

    /// Navidrome's pair for `item` (reads only): the recording's rows, else a search by name.
    private func findInNavidrome(_ item: FavouriteMirrorItem, client: NavidromeClient,
                                 separate: Set<Int>) async throws -> String? {
        switch item.kind {
        case .song:
            var byRecording: [Song] = []
            if let mbid = item.mbid { byRecording = try await client.songs(recordingMBID: mbid, excludingLibrary: nil) }
            if let found = FavouriteMirrorMatch.song(item, byRecording: byRecording, candidates: [], separate: separate) {
                return found
            }
            let found = try await client.search(item.title, songCount: 50, albumCount: 0, artistCount: 0).songs
            return FavouriteMirrorMatch.song(item, byRecording: [], candidates: found, separate: separate)
        case .album:
            let found = try await client.search(item.title, songCount: 0, albumCount: 50, artistCount: 0).albums
            return FavouriteMirrorMatch.album(item, candidates: found)
        case .artist:
            let found = try await client.search(item.title, songCount: 0, albumCount: 0, artistCount: 50).artists
            return FavouriteMirrorMatch.artist(item, candidates: found)
        }
    }

    /// Navidrome's starred state of its item (a read: how a lost answer is re-proven).
    private func navidromeStarred(_ kind: FavouriteMirrorKind, _ id: String, client: NavidromeClient) async throws -> Bool {
        switch kind {
        case .song: try await client.song(id: id).starred
        case .album: try await client.album(id: id).starred
        case .artist: try await client.artist(id: id).0.starred
        }
    }

    /// The mirror's one send to Navidrome: a star or an unstar of the saved pair's item.
    private nonisolated static func sendMirrorStar(_ client: NavidromeClient, _ kind: FavouriteMirrorKind,
                                                        _ id: String, _ on: Bool) async throws {
        switch kind {
        case .song: on ? try await client.star(id: id) : try await client.unstar(id: id)
        case .album: on ? try await client.star(albumId: id) : try await client.unstar(albumId: id)
        case .artist: on ? try await client.star(artistId: id) : try await client.unstar(artistId: id)
        }
    }

    /// Navidrome answered (a refusal or a "not found" is an answer); a connection error or a server-path failure isn't.
    nonisolated static func navidromeAnswered(_ error: Error) -> Bool {
        switch error as? NavidromeError {
        case .api, .badCredentials, .unexpectedData: true
        case .http(let status): status < 500
        default: false
        }
    }
}
