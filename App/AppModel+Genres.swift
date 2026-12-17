import Foundation
import MagpieCore
import NavidromeKit
import Search

/// Genres (spec §4, Task 19): the server's genres grouped by `GenreGroups`, a group's albums merged from its genres, a
/// group's Shuffle (round-robin across its genres, capped at `groupSongCap`), a genre's songs in server order, and the
/// owner's overrides (move a genre, new groups, names, hidden groups) kept in Preferences.
///
/// Offline (spec §6) every answer comes from the downloads' snapshots instead, and nothing is sent: the genres are those
/// of the songs on the phone, and Play and Shuffle use only those songs.
extension AppModel {
    /// A group's Shuffle, and a genre's Play and Shuffle, take at most this many songs.
    static let groupSongCap = 500
    /// A genre page, and each genre of a group page, shows at most this many albums (one `getAlbumList2` page).
    static let genreAlbumCap = 500
    /// A group's genres are asked this many at a time.
    static let fetchWidth = 4

    // MARK: - Lists

    /// The visible groups, each with its genres (hidden and empty groups are left out).
    func genreSections() async throws -> [GenreGroupSection] {
        GenreGroups.grouped(try await rawGenres(), preferences: preferences.genres)
    }

    /// Every group with genres, the hidden ones too (Edit lists them so they can be shown again). Round 30 D fix round
    /// 1 (I1, D415): a group made with New group is listed even when none of its genres is on the server (or the phone)
    /// now, so it can still be renamed, edited or deleted, and its slot isn't held for good.
    func genreSectionsIncludingHidden() async throws -> [GenreGroupSection] {
        var prefs = preferences.genres
        prefs.hidden = []
        let sections = GenreGroups.grouped(try await rawGenres(), preferences: prefs)
        let listed = Set(sections.map(\.group.id))
        return sections + prefs.customGroups.filter { isMadeGroup($0) && !listed.contains($0) }.map(emptyMadeSection)
    }

    /// The flat "All genres" list, A–Z. Hiding a group doesn't hide its genres here.
    func allGenres() async throws -> [Genre] {
        GenreGroups.allGenres(try await rawGenres())
    }

    /// Where "Move to group…" can send a genre: every group not hidden, built in first, then the owner's.
    var genreGroupChoices: [GenreGroup] {
        let prefs = preferences.genres
        let custom = prefs.customGroups.map { GenreGroup(id: $0, name: prefs.groupNames[$0] ?? "Custom") }
        return (GenreGroups.builtIn.map { GenreGroup(id: $0.id, name: prefs.groupNames[$0.id] ?? $0.name) } + custom)
            .filter { !prefs.hidden.contains($0.id) }
    }

    /// Whether another group fits (Preferences keeps at most `GenrePreferences.maxCustomGroups`).
    var canCreateGroup: Bool { preferences.genres.customGroups.count < GenrePreferences.maxCustomGroups }

    // MARK: - Groups

    /// A group's page: its section, and its genres in the order the server lists them (from one `getGenres`).
    struct GenreGroupPage: Sendable {
        let section: GenreGroupSection
        let genres: [Genre]
    }

    /// One group, hidden or not, with its genres in server order; nil when it has no genres. Asks for the genres once.
    /// Round 30 D fix round 1 (I1): a made group with none of its genres here now is a page with no genres (its ⋯
    /// still offers Edit and Delete), never nil.
    func genreGroup(_ groupId: String) async throws -> GenreGroupPage? {
        let raw = try await rawGenres()
        var prefs = preferences.genres
        prefs.hidden = []
        guard let section = GenreGroups.grouped(raw, preferences: prefs).first(where: { $0.group.id == groupId }) else {
            return isMadeGroup(groupId) ? GenreGroupPage(section: emptyMadeSection(groupId), genres: []) : nil
        }
        let names = Set(section.genres.map(\.name))
        return GenreGroupPage(section: section, genres: raw.filter { names.contains($0.name) })
    }

    /// The albums of every genre in the group, merged and de-duplicated by id, in first-seen order (genres in server
    /// order).
    func groupAlbums(_ groupId: String) async throws -> [Album] {
        try await groupAlbums(in: try await genreGroup(groupId)?.genres ?? [])
    }

    /// `groupAlbums` for a group's genres already in hand: at most `genreAlbumCap` albums from each genre, asked
    /// `fetchWidth` genres at a time and merged in the genres' order, so the result doesn't depend on which answers first.
    func groupAlbums(in genres: [Genre]) async throws -> [Album] {
        if isOffline { return await offlineAlbums(Set(genres.map(\.name))) }
        let pages = try await inOrder(genres.map(\.name)) { [weak self] name in try await self?.serverAlbums(name) ?? [] }
        var seen = Set<String>()
        return pages.joined().filter { seen.insert($0.id).inserted }
    }

    /// The group's songs for Shuffle (a group offers Shuffle only).
    func groupSongs(_ groupId: String) async throws -> [Song] {
        try await groupSongs(in: try await genreGroup(groupId)?.genres ?? [])
    }

    /// `groupSongs` for a group's genres already in hand: the songs of `groupSongsInFetchOrder`. Round 42 (D633): not shuffled
    /// here; the group's Shuffle is a `.once` play and the player shuffles it, once.
    func groupSongs(in genres: [Genre]) async throws -> [Song] {
        try await groupSongsInFetchOrder(genres)
    }

    /// Up to `groupSongCap` songs taken from each genre in turn (round-robin, so one big genre can't crowd out the
    /// rest), before the shuffle. Each round asks every genre that may have more for an equal share of what is still
    /// wanted; a genre that gives a short page, or nothing new (a server ignoring the offset), is done.
    func groupSongsInFetchOrder(_ genres: [Genre]) async throws -> [Song] {
        let cap = Self.groupSongCap
        if isOffline {
            var lists: [[Song]] = []
            for genre in genres { lists.append(await offlineSongs([genre.name])) }
            return Self.roundRobin(lists, cap: cap)
        }
        var lists = Array(repeating: [Song](), count: genres.count)
        var offsets = Array(repeating: 0, count: genres.count)
        var active = Array(genres.indices)
        var seen = Set<String>()
        var total = 0
        while total < cap, !active.isEmpty {
            let quota = (cap - total + active.count - 1) / active.count
            let asks = active.map { SongAsk(genre: genres[$0].name, offset: offsets[$0]) }
            let pages = try await inOrder(asks) { [weak self] ask in
                try await self?.request { try await $0.songs(genre: ask.genre, count: quota, offset: ask.offset) } ?? []
            }
            var still: [Int] = []
            for (index, page) in zip(active, pages) {
                let fresh = page.filter { seen.insert($0.id).inserted }
                lists[index] += fresh
                offsets[index] += page.count
                total += fresh.count
                if page.count == quota, !fresh.isEmpty { still.append(index) }
            }
            active = still
        }
        return Self.roundRobin(lists, cap: cap)
    }

    // MARK: - Genres

    /// A genre's albums, at most `genreAlbumCap`.
    func genreAlbums(_ name: String) async throws -> [Album] {
        if isOffline { return await offlineAlbums([name]) }
        return try await serverAlbums(name)
    }

    /// A genre's first `groupSongCap` songs in server order (Play); Shuffle shuffles them.
    func genreSongs(_ name: String) async throws -> [Song] {
        if isOffline { return Array(await offlineSongs([name]).prefix(Self.groupSongCap)) }
        return try await request { [cap = Self.groupSongCap] in try await $0.songs(genre: name, count: cap, offset: 0) }
    }

    // MARK: - Sorted and filtered albums (round 15 C4, D141–D145)

    /// The server's native album list for genre pages: each genre's native id by name (one `/api/genre` read), and
    /// pages of `/api/album` through the session's client.
    func serverGenreAlbums() async throws -> ServerGenreAlbums {
        let ids = try await request { try await $0.genreIds() }
        return ServerGenreAlbums(ids: ids) { [weak self] query, genreIds, start, end in
            guard let self else { throw CancellationError() }
            return try await self.request { try await $0.albumsPage(query, genreIds: genreIds, start: start, end: end) }
        }
    }

    /// The downloaded albums with a song in one of `genres` (offline, and Downloaded only).
    func phoneGenreAlbums(_ genres: Set<String>) async -> [Album] { await offlineAlbums(genres) }

    /// Whether a native album read failed because this server has no such list (too old, or a proxy in front of it),
    /// rather than because it is unreachable: the page then sorts the Subsonic list on the phone (D144).
    nonisolated static func nativeListUnsupported(_ error: Error) -> Bool {
        switch error as? NavidromeError {
        case .http(let status)?: status != 401 && status != 408 && status != 429 && status < 500
        case .unexpectedResponse?, .unexpectedData?: true
        case .notOnThisServer?: true   // Round 29 E2 (D386): Aurral only has no native list (nothing was sent)
        default: false
        }
    }

    // MARK: - The owner's overrides

    /// Why a move can't be kept (§5 voice); shown instead of dropping it.
    enum GenreMoveRefusal: Error, Equatable {
        case tooManyMoves, nameTooLong

        var message: String {
            switch self {
            case .tooManyMoves: "You've moved as many genres as Magpie can keep. Move some back first."
            case .nameTooLong: "This genre's name is too long to move."
            }
        }
    }

    /// Whether moving `name` to `groupId` can't be kept: Preferences holds at most `GenrePreferences.maxAssignments`
    /// moves, each named in at most `maxTextLength` characters. A move back to the rules' group always can be.
    func moveRefusal(_ name: String, toGroup groupId: String) -> GenreMoveRefusal? {
        guard !Self.isRuleGroup(name, groupId) else { return nil }
        let key = GenreGroups.key(name)
        if key.count > GenrePreferences.maxTextLength { return .nameTooLong }
        let assignments = preferences.genres.assignments
        if assignments[key] == nil, assignments.count >= GenrePreferences.maxAssignments { return .tooManyMoves }
        return nil
    }

    /// Puts the genre in `groupId`, or says why it can't (nothing changes then). Moving it to the group its rules
    /// already give clears the override, and a custom group left with no genre is let go (with its name), so the capped
    /// lists stay small.
    @discardableResult func moveGenre(_ name: String, toGroup groupId: String) -> GenreMoveRefusal? {
        if let refusal = moveRefusal(name, toGroup: groupId) { return refusal }
        let key = GenreGroups.key(name)
        let back = Self.isRuleGroup(name, groupId)
        updatePreferences { prefs in
            var g = prefs.genres
            g.assignments[key] = back ? nil : groupId
            // Round 30 D (D415): a group made with New group holds its picked genres, moved ones or not: never let go.
            let used = Set(g.assignments.values).union([groupId]).union(g.customMembers.keys)
            let unused = g.customGroups.filter { !used.contains($0) }
            g.customGroups.removeAll { unused.contains($0) }
            for id in unused { g.groupNames[id] = nil; g.hidden.remove(id) }
            prefs.genres = g
        }
        return nil
    }

    /// A new, empty group named `name` (trimmed); it shows once a genre is moved into it.
    @discardableResult func createGroup(named name: String) -> String {
        let id = "custom.\(UUID().uuidString)"
        let title = Self.groupTitle(name) ?? "Custom"
        updatePreferences {
            $0.genres.customGroups.append(id)
            $0.genres.groupNames[id] = title
        }
        return id
    }

    /// Renames a group. A blank name gives a built-in group its own name back and leaves a custom one as it was.
    func renameGroup(_ id: String, to name: String) {
        let title = Self.groupTitle(name)
        let builtIn = GenreGroups.builtIn.first { $0.id == id }
        if title == nil, builtIn == nil { return }
        updatePreferences { $0.genres.groupNames[id] = title == builtIn?.name ? nil : title }
    }

    func setGroupHidden(_ id: String, _ hidden: Bool) {
        updatePreferences {
            if hidden { $0.genres.hidden.insert(id) } else { $0.genres.hidden.remove(id) }
        }
    }

    // MARK: - Round 30 D: genre groups you make (owner, 2026-11-30; D415)

    /// Why a group from New group (or Edit group's Save) can't be kept; the editor says so instead of dropping it.
    enum GenreGroupRefusal: Error, Equatable {
        case noName, noGenres, tooManyGroups, tooManyInGroup, tooManyInAll

        /// What the editor shows; nil where its disabled Create or Save already says it (no name, no genre).
        var message: String? {
            switch self {
            case .noName, .noGenres: nil
            case .tooManyGroups: "You have as many groups as Magpie keeps. Rename one instead."
            case .tooManyInGroup: "A group can hold up to \(GenrePreferences.maxMembersPerGroup) genres."
            // Not in plan §5.5 (its caps name only the 64): proposed words, flagged in the R30D report.
            case .tooManyInAll: "Your groups hold as many genres as Magpie keeps. Take some out of another group first."
            }
        }
    }

    /// Whether `id` is a group made with New group (it holds picked genres): only those offer Edit and Delete.
    func isMadeGroup(_ id: String) -> Bool { preferences.genres.customMembers[id]?.isEmpty == false }

    /// Fix round 1 (I1): a made group's section with no genres (none of its picks is here now).
    private func emptyMadeSection(_ id: String) -> GenreGroupSection {
        GenreGroupSection(group: GenreGroup(id: id, name: preferences.genres.groupNames[id] ?? "Custom"), genres: [],
                          albumCount: 0, songCount: 0)
    }

    /// The genres picked for a made group, by folded name.
    func madeGroupGenres(_ id: String) -> Set<String> { Set(preferences.genres.customMembers[id] ?? []) }

    /// Whether a group named `name` holding `genres` can be kept: a name, one genre, room for another group (not when
    /// `editing` one), at most `maxMembersPerGroup` genres, and `maxMembers` across every made group.
    func genreGroupRefusal(name: String, genres: [String], editing id: String? = nil) -> GenreGroupRefusal? {
        guard Self.groupTitle(name) != nil else { return .noName }
        let keys = Self.memberKeys(genres)
        guard !keys.isEmpty else { return .noGenres }
        let prefs = preferences.genres
        if id == nil, !canCreateGroup { return .tooManyGroups }
        if keys.count > GenrePreferences.maxMembersPerGroup { return .tooManyInGroup }
        let others = prefs.customMembers.filter { $0.key != id && prefs.customGroups.contains($0.key) }.values
            .reduce(0) { $0 + $1.count }
        return others + keys.count > GenrePreferences.maxMembers ? .tooManyInAll : nil
    }

    /// A new group named `name` (trimmed) holding `genres` (names or folded names), after the owner's other groups;
    /// its genres stay in their usual groups too (Q2). Nothing changes when it can't be kept.
    func createGenreGroup(named name: String, genres: [String]) -> Result<String, GenreGroupRefusal> {
        if let refusal = genreGroupRefusal(name: name, genres: genres) { return .failure(refusal) }
        let id = "custom.\(UUID().uuidString)"
        let title = Self.groupTitle(name) ?? "Custom"
        let keys = Self.memberKeys(genres)
        updatePreferences {
            $0.genres.customGroups.append(id)
            $0.genres.groupNames[id] = title
            $0.genres.customMembers[id] = keys
        }
        return .success(id)
    }

    /// Edit group's Save: the made group's new name and genres. Nothing changes when they can't be kept, or when the
    /// group isn't one made with New group.
    @discardableResult func saveGenreGroup(_ id: String, named name: String, genres: [String]) -> GenreGroupRefusal? {
        guard isMadeGroup(id) else { return nil }
        if let refusal = genreGroupRefusal(name: name, genres: genres, editing: id) { return refusal }
        let title = Self.groupTitle(name) ?? "Custom"
        let keys = Self.memberKeys(genres)
        updatePreferences {
            $0.genres.groupNames[id] = title
            $0.genres.customMembers[id] = keys
        }
        return nil
    }

    /// Delete group: a made group goes with its name, its picks and its hidden mark; a genre moved into it goes back to
    /// its usual group. Every genre stays where it was otherwise. Only groups made with New group.
    func deleteGenreGroup(_ id: String) {
        guard isMadeGroup(id) else { return }
        updatePreferences { prefs in
            prefs.genres.customGroups.removeAll { $0 == id }
            prefs.genres.groupNames[id] = nil
            prefs.genres.hidden.remove(id)
            prefs.genres.customMembers[id] = nil
            prefs.genres.assignments = prefs.genres.assignments.filter { $0.value != id }
        }
    }

    /// Folded (`GenreGroups.key`, which a folded name passes through unchanged), without blanks, repeats or names
    /// longer than Preferences keeps, A–Z.
    private static func memberKeys(_ genres: [String]) -> [String] {
        var seen = Set<String>()
        return genres.map(GenreGroups.key)
            .filter { !$0.isEmpty && $0.count <= GenrePreferences.maxTextLength && seen.insert($0).inserted }
            .sorted()
    }

    // MARK: - Private

    private struct SongAsk: Sendable {
        let genre: String
        let offset: Int
    }

    /// Trimmed and cut to what Preferences keeps; nil when blank.
    private static func groupTitle(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(GenrePreferences.maxTextLength))
    }

    /// Whether `groupId` is the one group the genre's rules already give it.
    private static func isRuleGroup(_ name: String, _ groupId: String) -> Bool {
        Set(GenreGroups.split(name).map(GenreGroups.groupId(for:))) == [groupId]
    }

    /// The server's genres, or offline the downloads' genres.
    private func rawGenres() async throws -> [Genre] {
        if isOffline { return await offlineCatalog.genres() }
        return try await request { try await $0.genres() }
    }

    /// A genre's first `genreAlbumCap` albums (one page).
    private func serverAlbums(_ name: String) async throws -> [Album] {
        try await request { [cap = Self.genreAlbumCap] in try await $0.albums(genre: name, size: cap, offset: 0) }
    }

    /// `op` over `items`, at most `fetchWidth` at a time, with the results in the items' order.
    private func inOrder<Item: Sendable, T: Sendable>(
        _ items: [Item], _ op: @escaping @Sendable @MainActor (Item) async throws -> T
    ) async throws -> [T] {
        // B1 fix round (D120): each answer is awaited into a constant before it is paired with its position.
        try await withThrowingTaskGroup(of: GenreAnswer<T>.self) { group in
            var results = [T?](repeating: nil, count: items.count)
            for (index, item) in items.enumerated() {
                if index >= Self.fetchWidth, let done = try await group.next() { results[done.index] = done.value }
                group.addTask {
                    let value = try await op(item)
                    return GenreAnswer(index: index, value: value)
                }
            }
            for try await done in group { results[done.index] = done.value }
            // Positions must line up with `items` (callers zip them): a gap means the read was cut short, so stop
            // rather than shift later results onto the wrong genre (same failure as the build 8 Home crash).
            guard results.allSatisfy({ $0 != nil }) else { throw CancellationError() }
            return results.map { $0! }
        }
    }

    /// One song from each list in turn until `cap` or the lists run out.
    private static func roundRobin(_ lists: [[Song]], cap: Int) -> [Song] {
        var out: [Song] = []
        var row = 0
        while out.count < cap, lists.contains(where: { row < $0.count }) {
            for list in lists where row < list.count && out.count < cap { out.append(list[row]) }
            row += 1
        }
        return out
    }

    /// The downloaded albums with a song in one of `genres`, A–Z.
    private func offlineAlbums(_ genres: Set<String>) async -> [Album] {
        await offlineCatalog.albums().filter { album in album.songs?.contains { Self.inGenres($0, genres) } == true }
    }

    /// The downloaded songs in `genres`, album by album in track order.
    private func offlineSongs(_ genres: Set<String>) async -> [Song] {
        await offlineCatalog.albums().flatMap { $0.songs ?? [] }.filter { Self.inGenres($0, genres) }
    }

    /// As `OfflineCatalog.genres()` names them (trimmed).
    private static func inGenres(_ song: Song, _ genres: Set<String>) -> Bool {
        guard let genre = song.genre?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return genres.contains(genre)
    }
}

/// One genre read's answer and where it goes (B1 fix round, D120).
private struct GenreAnswer<T: Sendable>: Sendable {
    let index: Int
    let value: T
}
