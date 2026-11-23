import Foundation

/// Round 29 E3 (owner, 2026-11-23, Q4: "Have the functionality implemented from Aurral but ensure it also loads into
/// navidrome if it is set up like that"): in Aurral only, a favourite goes to Aurral, and is then mirrored into the
/// Navidrome kept signed in beside it. This file is the pure half: how the same song, album or artist is found in
/// Navidrome, and the list of what is waiting to be mirrored (D389).
public enum FavouriteMirrorKind: String, Codable, Sendable, Hashable { case song, album, artist }

/// What Aurral said about the item favourited: what Navidrome's copy is matched on.
public struct FavouriteMirrorItem: Codable, Sendable, Hashable {
    public var kind: FavouriteMirrorKind
    /// A song's title, an album's name, an artist's name.
    public var title: String
    /// A song's artist or an album's album artist ("" for an artist).
    public var artist: String
    /// A song's length, when known (a song is never matched without both lengths).
    public var duration: TimeInterval?
    /// A song's recording id, an album's release group id, an artist's id, when Aurral carries one.
    public var mbid: MBID?

    public init(kind: FavouriteMirrorKind, title: String, artist: String = "", duration: TimeInterval? = nil,
                mbid: MBID? = nil) {
        self.kind = kind; self.title = title; self.artist = artist; self.duration = duration; self.mbid = mbid
    }
}

/// The matching ladder (D389, after D59's): by MusicBrainz id first, else exactly one item with the same folded names
/// (and, for a song, lengths within 3 s, both known). Never a song by name alone, never a guess between two, never a
/// candidate tagged with another id, never a copy in Finds or Discover's library.
public enum FavouriteMirrorMatch {
    /// A song: `byRecording` are Navidrome's rows for the item's recording id (with their library ids), `candidates`
    /// what a search by name found. `separate`: Finds' and Discover's libraries, never taken. `pageLimit`: the search's
    /// page size; a full page proves nothing (fix round 1, I2: the one fit on it may not be the only one).
    public static func song(_ item: FavouriteMirrorItem, byRecording: [Song], candidates: [Song],
                            separate: Set<Int>, pageLimit: Int? = nil) -> String? {
        func inMain(_ song: Song) -> Bool {
            // A search row carries no library: the search itself was limited to the main libraries.
            guard let library = song.libraryId else { return true }
            return !separate.contains(library)
        }
        if let mbid = item.mbid {
            let hits = byRecording.filter { $0.recordingMBID == mbid && inMain($0) }
            if let lowest = hits.map(\.id).min() { return lowest }   // the lowest id when several (D59)
        }
        let fits = candidates.filter { c in
            inMain(c) && compatible(item.mbid, c.recordingMBID)
                && SongIdentity.same(title: item.title, artist: item.artist, duration: item.duration,
                                     as: c.title, artist: c.artist, duration: c.duration)
        }
        guard !isFullPage(candidates.count, limit: pageLimit) else { return nil }
        return exactlyOne(fits.map(\.id))
    }

    /// An album: by release group id when both carry one, else exactly one with the same folded album artist and name.
    public static func album(_ item: FavouriteMirrorItem, candidates: [Album], pageLimit: Int? = nil) -> String? {
        if let mbid = item.mbid, let lowest = candidates.filter({ $0.releaseGroupMBID == mbid }).map(\.id).min() {
            return lowest
        }
        let title = fold(item.title), artist = SongIdentity.artistKey(item.artist)
        guard !title.isEmpty, !artist.isEmpty, !isFullPage(candidates.count, limit: pageLimit) else { return nil }
        return exactlyOne(candidates.filter {
            compatible(item.mbid, $0.releaseGroupMBID) && fold($0.name) == title && SongIdentity.artistKey($0.artist) == artist
        }.map(\.id))
    }

    /// An artist: by MusicBrainz id when both carry one, else exactly one with the same folded name.
    public static func artist(_ item: FavouriteMirrorItem, candidates: [Artist], pageLimit: Int? = nil) -> String? {
        if let mbid = item.mbid, let lowest = candidates.filter({ $0.mbid == mbid }).map(\.id).min() { return lowest }
        let name = SongIdentity.artistKey(item.title)
        guard !name.isEmpty, !isFullPage(candidates.count, limit: pageLimit) else { return nil }
        return exactlyOne(candidates.filter { compatible(item.mbid, $0.mbid) && SongIdentity.artistKey($0.name) == name }.map(\.id))
    }

    /// Fix round 1 (I2): a search answered a whole page, so there may be more past it: "exactly one" is unproven.
    public static func isFullPage(_ count: Int, limit: Int?) -> Bool {
        guard let limit else { return false }
        return count >= limit
    }

    /// Case, accents, width and punctuation folded (an album's name compared whole).
    public static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// A candidate tagged with another id is another item, whatever its name.
    private static func compatible(_ mine: MBID?, _ theirs: MBID?) -> Bool {
        guard let mine, let theirs else { return true }
        return mine == theirs
    }

    private static func exactlyOne(_ ids: [String]) -> String? {
        let distinct = Set(ids)
        return distinct.count == 1 ? distinct.first : nil
    }
}

/// One item to mirror: a favourite (or unfavourite) Aurral took, and its Navidrome pair once found.
public struct FavouriteMirrorEntry: Codable, Sendable, Hashable {
    public var kind: FavouriteMirrorKind
    public var aurralId: String
    /// Favourited (true) or unfavourited (false) in Aurral: what Navidrome should end up saying.
    public var wants: Bool
    /// What Aurral said about it (nil until read).
    public var item: FavouriteMirrorItem?
    /// The Navidrome item it is mirrored to: saved before anything is sent to Navidrome (M6's rule).
    public var navidromeId: String?
    /// A star or unstar went to Navidrome and its answer hasn't been seen: before anything is sent again, Navidrome's
    /// starred state is read back (a lost answer is re-proven).
    public var sending: Bool
    /// Navidrome says what `wants` says.
    public var done: Bool
    /// When the owner asked: a favourite still waiting 14 days later is dropped.
    public var since: Date
    /// When the mirror last tried it: the daily pass tries it again a day later at the soonest.
    public var tried: Date?

    public init(kind: FavouriteMirrorKind, aurralId: String, wants: Bool, item: FavouriteMirrorItem? = nil,
                navidromeId: String? = nil, sending: Bool = false, done: Bool = false, since: Date, tried: Date? = nil) {
        self.kind = kind; self.aurralId = aurralId; self.wants = wants; self.item = item
        self.navidromeId = navidromeId; self.sending = sending; self.done = done; self.since = since; self.tried = tried
    }
}

/// The mirror's list for one Aurral-only library and one Navidrome account (D389): what waits, and the pairs that
/// an unfavourite follows. At most 5,000 entries; a favourite waiting longer than 14 days is dropped; the waiting are
/// tried again when Navidrome next answers and at most once a day while online.
public struct FavouriteMirrorLedger: Codable, Sendable, Equatable {
    public static let version = 1
    public static let maxEntries = 5_000
    public static let keepWaiting: TimeInterval = 14 * 86_400
    public static let tryEvery: TimeInterval = 86_400

    public var version = FavouriteMirrorLedger.version
    /// The Navidrome account (a hash) the pairs belong to: another account never inherits them.
    public var navidromeAccount: String
    public var entries: [FavouriteMirrorEntry] = []
    /// The last time Navidrome was tried it didn't answer: the next answer from it starts a pass.
    public var unanswered = false

    public init(navidromeAccount: String) { self.navidromeAccount = navidromeAccount }

    /// The owner favourited (`wants`) or unfavourited an item in Aurral, and Aurral said OK.
    /// - A favourite starts (or restarts) the item's wait, keeping a known pair.
    /// - An unfavourite of a favourite still waiting for a match simply drops it; of a pair, it makes the pair's
    ///   unstar; of an item never seen, a fresh match is tried.
    public mutating func ask(_ kind: FavouriteMirrorKind, _ id: String, wants: Bool, now: Date) {
        if let i = index(kind, id) {
            if !wants, entries[i].navidromeId == nil {
                entries.remove(at: i)
                return
            }
            entries[i].wants = wants
            entries[i].done = false
            entries[i].since = now
            return
        }
        entries.append(FavouriteMirrorEntry(kind: kind, aurralId: id, wants: wants, since: now))
        trim()
    }

    public mutating func update(_ kind: FavouriteMirrorKind, _ id: String, _ change: (inout FavouriteMirrorEntry) -> Void) {
        guard let i = index(kind, id) else { return }
        change(&entries[i])
    }

    public mutating func remove(_ kind: FavouriteMirrorKind, _ id: String) {
        entries.removeAll { $0.kind == kind && $0.aurralId == id }
    }

    /// Fix round 1 (M1): another Aurral item of the same kind paired with this Navidrome item, if any.
    public func holder(_ kind: FavouriteMirrorKind, navidromeId: String, besides aurralId: String) -> FavouriteMirrorEntry? {
        entries.first { $0.kind == kind && $0.navidromeId == navidromeId && $0.aurralId != aurralId }
    }

    public func entry(_ kind: FavouriteMirrorKind, _ id: String) -> FavouriteMirrorEntry? {
        index(kind, id).map { entries[$0] }
    }

    /// Favourites not yet in Navidrome (Settings › Navidrome's line).
    public var waitingCount: Int { entries.filter { $0.wants && !$0.done }.count }

    /// Entries with something still to do, oldest first.
    public var unfinished: [FavouriteMirrorEntry] { entries.filter { !$0.done }.sorted { $0.since < $1.since } }

    /// What the daily pass tries: still to do, and never tried, tried a day ago or more, or tried "later" than now
    /// (the clock went back). Oldest first.
    public func due(now: Date) -> [FavouriteMirrorEntry] {
        unfinished.filter { e in e.tried.map { $0 > now || now.timeIntervalSince($0) >= Self.tryEvery } ?? true }
    }

    public mutating func noteTried(_ kind: FavouriteMirrorKind, _ id: String, now: Date) {
        update(kind, id) { $0.tried = now }
    }

    /// Drops what has waited more than 14 days. A done pair stays: an unfavourite follows it. Fix round 1 (M6): an
    /// entry still "sending" stays too: its re-proof is owed whatever its age.
    public mutating func expire(now: Date) {
        entries.removeAll { !$0.done && !$0.sending && now.timeIntervalSince($0.since) > Self.keepWaiting }
    }

    private func index(_ kind: FavouriteMirrorKind, _ id: String) -> Int? {
        entries.firstIndex { $0.kind == kind && $0.aurralId == id }
    }

    /// Over 5,000: the oldest done pairs go first (a fresh match finds them again), then the oldest waiting; never one
    /// still "sending" (fix round 1, M6).
    private mutating func trim() {
        while entries.count > Self.maxEntries {
            let pool = entries.indices.filter { entries[$0].done && !entries[$0].sending }
            let candidates = pool.isEmpty ? entries.indices.filter { !entries[$0].sending } : pool
            guard let oldest = candidates.min(by: { entries[$0].since < entries[$1].since }) else { return }
            entries.remove(at: oldest)
        }
    }
}

/// Where the list is kept: `Magpie/Audio/<scope>/favourite-mirror-<scope>-<account>.json`, beside the scope's
/// downloads, so a sign-out or a library switch (E1's per-scope erase, D379) takes it with them. Fix round 1 (M5): one
/// file per Navidrome account, so connecting another account never overwrites the first one's pairs.
public struct FavouriteMirrorFile: Sendable {
    public static let prefix = "favourite-mirror-"
    public let url: URL
    let scope: String
    let account: String

    public init(root: URL, scope: String, account: String) {
        self.scope = scope
        self.account = account
        url = Self.folder(root: root, scope: scope).appending(path: "\(Self.prefix)\(scope)-\(account).json")
    }

    static func folder(root: URL, scope: String) -> URL {
        root.appending(path: "Magpie/Audio", directoryHint: .isDirectory).appending(path: scope, directoryHint: .isDirectory)
    }

    static func isName(_ text: String) -> Bool { text.wholeMatch(of: /[A-Za-z0-9_-]{1,64}/) != nil }

    /// Written atomically; refused for anything but a scope and an account name (never a path).
    public func save(_ ledger: FavouriteMirrorLedger) throws {
        guard Self.isName(scope), Self.isName(account), ledger.navidromeAccount == account else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try AtomicFile.write(ledger, to: url)
    }

    /// The account's list; empty when there is none, it can't be read or decoded, it is another version, or it names
    /// another Navidrome account (nothing is ever sent on a damaged file's word).
    public func load() -> FavouriteMirrorLedger {
        let empty = FavouriteMirrorLedger(navidromeAccount: account)
        guard Self.isName(scope), Self.isName(account),
              let saved = try? AtomicFile.read(FavouriteMirrorLedger.self, from: url),
              saved.version == FavouriteMirrorLedger.version, saved.navidromeAccount == account else { return empty }
        return saved
    }

    /// Sign-out: every account's list of the scope goes.
    public static func eraseAll(root: URL, scope: String) {
        guard isName(scope) else { return }
        let folder = folder(root: root, scope: scope)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(prefix + scope) && name.hasSuffix(".json") {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }
}
