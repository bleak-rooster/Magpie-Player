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
    /// Fix round 1 (I1): work cancelled by `forget`, still finishing its last await (tests wait for it).
    /// Round 29 P (E3 m1, D389): kept only until the next work starts, which waits for it and takes it over, so it
    /// holds at most the one chain `forget` stopped last.
    @ObservationIgnored var retired: [Task<Void, Never>] = []
    /// Round 29 P (E3 m2, D389): the new chain's first link is waiting for the stopped work to finish (tests see it).
    @ObservationIgnored var waitingForRetired = false
    /// Round 29 P (E3 m2, D389): moves on at every `forget`; a link started under an older epoch stops at its next check,
    /// even when the same Navidrome account is signed in again (its scope and account match again).
    @ObservationIgnored var epoch = 0

    /// Sign-out, Navidrome signed out or another Navidrome account connected (fix round 1, I1): the work under way is
    /// cancelled and nothing of the list stays in memory (its file stays, per account).
    func forget() {
        if let chain {
            chain.cancel()
            retired.append(chain)
        }
        epoch += 1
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

    /// Round 29 P (E3 m2, D389): what a link started under: the session's generation and the mirror's epoch.
    struct FavouriteMirrorRun: Equatable {
        let session: Int
        let epoch: Int
    }

    /// Fix round 1 (I2): what a search proved: the one match, none (a page that isn't full holds no fit), or nothing
    /// (no search ran, or the page was full).
    enum FavouriteMirrorFound: Equatable { case found(String), none, unproven }

    /// The search's page size: a full page proves nothing (I2).
    nonisolated static let favouriteMirrorPage = 50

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

    /// Fix round 1 (M4): the Navidrome account's libraries as Navidrome (with Aurral) last listed them; nil when never
    /// learnt (then which of them is Finds' or Discover's is unknown).
    var favouriteMirrorKnownFolders: Set<Int>? {
        guard let account = favouriteMirrorAccount, let ids = appDefaults.array(forKey: Self.musicFoldersKey(account)) as? [Int]
        else { return nil }
        return Set(ids)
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
        // Fix round 1 (M7): what else is due goes with it (a session in the car never "becomes active").
        let due = (favouriteMirror.ledger?.due(now: now) ?? []).map { FavouriteMirrorKey(kind: $0.kind, id: $0.aurralId) }
            .filter { !($0.kind == key.kind && $0.id == key.id) }
        enqueueMirrorWork([key] + due)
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
        guard let account = favouriteMirrorAccount, favouriteMirror.scope == navidromeScope,
              favouriteMirror.ledger?.navidromeAccount == account else { return 0 }   // fix round 1 (M5)
        return favouriteMirror.waiting
    }

    /// Waits for the mirror's work (tests; a pass started by an answer joins the chain).
    func favouriteMirrorSettled() async {
        var last: Task<Void, Never>?
        while let chain = favouriteMirror.chain, chain != last {
            await chain.value
            last = chain
        }
        while let retired = favouriteMirror.retired.popLast() { await retired.value }
    }

    /// Sign-out: the list and the flow note's mark go (the file goes with the scope's downloads too).
    func forgetMirrorLedger(scope: String?) {
        if let scope = scope ?? favouriteMirror.scope {
            FavouriteMirrorFile.eraseAll(root: dataDirectory, scope: scope)
            appDefaults.removeObject(forKey: Self.flowNoteKey(scope))
        }
        favouriteMirror.forget()
    }

    // MARK: - The list

    /// Reads the list for the session's library scope and the Navidrome beside it (once; again when either changed).
    private func loadMirrorLedger() -> Bool {
        guard let scope = navidromeScope, let account = favouriteMirrorAccount else { return false }
        if favouriteMirror.scope == scope, favouriteMirror.ledger?.navidromeAccount == account { return true }
        favouriteMirror.ledger = FavouriteMirrorFile(root: dataDirectory, scope: scope, account: account).load()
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
            try FavouriteMirrorFile(root: dataDirectory, scope: scope, account: ledger.navidromeAccount).save(ledger)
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

    /// Round 29 P (E3 m1, m2, D389): the first link after a `forget` waits for the stopped work (a star or unstar in
    /// flight lands before anything is re-proven) and takes it over from `retired`.
    private func enqueueMirrorWork(_ keys: [FavouriteMirrorKey]) {
        let previous = favouriteMirror.chain
        let stopped = favouriteMirror.retired
        favouriteMirror.retired = []
        let generation = FavouriteMirrorRun(session: favouriteMirrorGeneration, epoch: favouriteMirror.epoch)
        favouriteMirror.chain = Task { [weak self] in
            if !stopped.isEmpty {
                self?.favouriteMirror.waitingForRetired = true
                for task in stopped { await task.value }
                self?.favouriteMirror.waitingForRetired = false
            }
            await previous?.value
            await self?.mirrorFavourites(keys, generation: generation)
        }
    }

    /// Whether the mirror may still act for the session and the Navidrome account it started under (not after a
    /// sign-out, a library switch, going offline, Navidrome signed out or another Navidrome account: fix round 1, I1,
    /// the account is the one its client was made for), with its list still that scope's and that account's.
    /// Round 29 P (E3 m2): nor after any `forget` since it started (the epoch), the same account signed in again too.
    private func favouriteMirrorCurrent(_ generation: FavouriteMirrorRun, scope: String?, account: String?) -> Bool {
        !Task.isCancelled && favouriteMirrorGeneration == generation.session && favouriteMirror.epoch == generation.epoch
            && isAurralOnly && !isOffline
            && scope != nil && navidromeScope == scope && favouriteMirror.scope == scope
            && account != nil && favouriteMirrorAccount == account && favouriteMirror.ledger?.navidromeAccount == account
    }

    private func mirrorFavourites(_ keys: [FavouriteMirrorKey], generation: FavouriteMirrorRun) async {
        let scope = favouriteMirror.scope, account = favouriteMirrorAccount
        guard favouriteMirrorCurrent(generation, scope: scope, account: account), let client = mirrorNavidromeClient
        else { return }
        let wasUnanswered = favouriteMirror.ledger?.unanswered ?? false
        var answered = false, unanswered = false
        // Fix round 1 (M4): tried now, whatever the folders read below says (the daily pass waits a day).
        let now = favouriteMirror.now()
        for key in keys { favouriteMirror.ledger?.noteTried(key.kind, key.id, now: now) }
        _ = saveMirrorLedger()
        // Navidrome's search is kept to its main libraries, never Finds' or Discover's. Fix round 1 (M4): one library
        // can't have them beside it; several are searched only when Magpie learnt them (in Navidrome (with Aurral)) and
        // none is new; otherwise nothing is matched and the items wait.
        let separate = favouriteMirrorSeparateLibraries
        var canMatch = false
        do {
            let folders = try await client.musicFolders().map(\.id)
            answered = true
            if folders.count <= 1 {
                canMatch = true
            } else if let known = favouriteMirrorKnownFolders, Set(folders).isSubset(of: known) {
                let main = folders.filter { !separate.contains($0) }
                if main.count < folders.count { client.setLibraryScope(main) }
                canMatch = !main.isEmpty
            }
        } catch {
            if Self.navidromeAnswered(error) { answered = true } else { unanswered = true }
        }
        if !unanswered {
            for key in keys {
                guard favouriteMirrorCurrent(generation, scope: scope, account: account) else { return }
                switch await mirrorOne(key, client: client, separate: separate, canMatch: canMatch, generation: generation,
                                       account: account) {
                case .done, .answered: answered = true
                case .notAsked: break
                case .unanswered: unanswered = true
                }
            }
        }
        guard favouriteMirrorCurrent(generation, scope: scope, account: account) else { return }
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
                           generation: FavouriteMirrorRun, account: String?) async -> FavouriteMirrorOutcome {
        let scope = favouriteMirror.scope
        guard var entry = favouriteMirror.ledger?.entry(key.kind, key.id), !entry.done else { return .notAsked }
        let wants = entry.wants
        func current() -> Bool { favouriteMirrorCurrent(generation, scope: scope, account: account) }
        func still() -> Bool { current() && favouriteMirror.ledger?.entry(key.kind, key.id)?.wants == wants }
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
                // Fix round 1 (M2): only "not found" drops the pair; any other answer or none keeps it "sending".
                guard Self.navidromeNotFound(error) else { return Self.navidromeAnswered(error) ? .answered : .unanswered }
                guard still() else { return .answered }
                favouriteMirror.ledger?.update(key.kind, key.id) { $0.navidromeId = nil; $0.sending = false }
                entry.navidromeId = nil
                _ = saveMirrorLedger()
            }
        }
        if entry.navidromeId == nil {
            var found = FavouriteMirrorFound.unproven
            if canMatch, let item = entry.item {
                do {
                    found = try await favouriteMirrorFind(item, client: client, separate: separate)
                } catch {
                    return Self.navidromeAnswered(error) ? .answered : .unanswered
                }
            }
            guard still() else { return .answered }
            switch found {
            case .unproven:
                // Fix round 1 (M3, I2): nothing proved either way; a favourite or an unfavourite waits.
                return canMatch ? .answered : .notAsked
            case .none:
                // No match: Aurral's favourite stands and waits; an unfavourite has nothing to undo in Navidrome.
                if !wants {
                    favouriteMirror.ledger?.remove(key.kind, key.id)
                    _ = saveMirrorLedger()
                }
                return .answered
            case .found(let id):
                // Fix round 1 (M1): a Navidrome item already paired with another Aurral item is never paired twice:
                // a favourite waits; an unfavourite leaves it to its pair (which still wants it, or unstars it itself).
                if favouriteMirror.ledger?.holder(key.kind, navidromeId: id, besides: key.id) != nil {
                    guard !wants else { return .answered }
                    favouriteMirror.ledger?.remove(key.kind, key.id)
                    _ = saveMirrorLedger()
                    return .done
                }
                entry.navidromeId = id
            }
        }
        guard let target = entry.navidromeId else { return .notAsked }
        // Fix round 1 (M1): never unstar what another Aurral item still wants favourited.
        if !wants, favouriteMirror.ledger?.holder(key.kind, navidromeId: target, besides: key.id)?.wants == true {
            return finishMirrorEntry(key, wants: wants)
        }
        // The pair, marked "sending", is saved before anything goes to Navidrome (M6); if it can't be, nothing goes.
        favouriteMirror.ledger?.update(key.kind, key.id) { $0.navidromeId = target; $0.sending = true }
        guard current(), saveMirrorLedger() else { return .notAsked }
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

    /// Navidrome's pair for `item` (reads only): the recording's rows, else a search by artist and name (fix round 1,
    /// I2: the artist in the query keeps the page small; a full page proves nothing).
    func favouriteMirrorFind(_ item: FavouriteMirrorItem, client: NavidromeClient,
                             separate: Set<Int>) async throws -> FavouriteMirrorFound {
        let page = Self.favouriteMirrorPage
        let query = [item.artist, item.title].filter { !$0.isEmpty }.joined(separator: " ")
        switch item.kind {
        case .song:
            if let mbid = item.mbid {
                let byRecording = try await client.songs(recordingMBID: mbid, excludingLibrary: nil)
                if let found = FavouriteMirrorMatch.song(item, byRecording: byRecording, candidates: [], separate: separate) {
                    return .found(found)
                }
            }
            let found = try await client.search(query, songCount: page, albumCount: 0, artistCount: 0).songs
            return Self.proven(FavouriteMirrorMatch.song(item, byRecording: [], candidates: found, separate: separate,
                                                          pageLimit: page), count: found.count)
        case .album:
            let found = try await client.search(query, songCount: 0, albumCount: page, artistCount: 0).albums
            return Self.proven(FavouriteMirrorMatch.album(item, candidates: found, pageLimit: page), count: found.count)
        case .artist:
            let found = try await client.search(item.title, songCount: 0, albumCount: 0, artistCount: page).artists
            return Self.proven(FavouriteMirrorMatch.artist(item, candidates: found, pageLimit: page), count: found.count)
        }
    }

    private static func proven(_ match: String?, count: Int) -> FavouriteMirrorFound {
        if let match { return .found(match) }
        return FavouriteMirrorMatch.isFullPage(count, limit: favouriteMirrorPage) ? .unproven : .none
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

    /// Fix round 1 (M2): Navidrome says the item isn't there (Subsonic 70, or HTTP 404).
    nonisolated static func navidromeNotFound(_ error: Error) -> Bool {
        switch error as? NavidromeError {
        case .api(let code, _): code == 70
        case .http(let status): status == 404
        default: false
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

