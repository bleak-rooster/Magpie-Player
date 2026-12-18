import Foundation
import LidarrKit
import MagpieCore
import NavidromeKit
import Observation
import Requests

/// Finds-mode setup (Task 6.1): local state only, nothing is written to Lidarr (G5). Finds-mode Try, the Finds
/// shelf and the no-scrobble rule for finds (Task 6.2a, D29).
extension AppModel {
    /// The signed-in Navidrome account (`FindsSetupStore.navidromeScope`). Round 29 E1 (owner, 2026-11-23, D379, plan
    /// §3 c): the active library account's, so in Aurral only it is Aurral's library (the name is kept): Home's shelves,
    /// records, downloads, the match index, Discover's and Finds' keys and the Aurral playlists placement are per library.
    var navidromeScope: String? {
        if let hubScope = hubLibraryScope { return hubScope }   // Round 43 I2 (D690): carried after a proven move
        return session.map { Self.libraryScope(base: $0.endpoint.bases[0], username: $0.username, source: $0.source) }
    }

    /// Reads the Finds setup of the current Lidarr and Navidrome account (nil unless both are there).
    func reloadFindsSetup() {
        // Round 29 E2 (D387, Q2): no Finds in Aurral only (as without a Lidarr): nothing of it shows or is set up.
        guard !hidesFindsAndTries, let lidarrScope, let navidromeScope else {
            if findsSetup != nil { findsSetup = nil }
            syncFindsIdentity()   // FM2: the Finds library is known per Navidrome account, with a Lidarr or not
            return
        }
        let loaded = findsStore.load(lidarrScope: lidarrScope, navidromeScope: navidromeScope)
        if let library = loaded.library { rememberFindsLibrary(library.id) }   // setups saved before FM2
        if loaded != findsSetup { findsSetup = loaded }
        let played = Set(appDefaults.stringArray(forKey: Self.playedFindsKey(navidromeScope)) ?? [])
        if played != playedFinds { playedFinds = played }
        syncFindsIdentity()   // the account may have changed even when the setup didn't
    }

    /// "Use a Finds folder". Turning it off keeps the confirmed folder, so turning it on again needs no redo.
    func setUseFindsFolder(_ on: Bool) {
        guard var setup = findsSetup else { return }
        setup.useFindsFolder = on
        saveFinds(setup)
    }

    /// G2: why `root` can't be the Finds folder, or nil when it can. It must be one of the Lidarr root folders
    /// last read, and is compared with every other one and with the main root new music goes to.
    func findsRootProblem(_ root: String) -> FindsProblem? { findsRootProblem(root, main: lidarrSetup?.rootFolderPath) }

    private func findsRootProblem(_ root: String, main: String?) -> FindsProblem? {
        guard findsSetup != nil, let status = lidarrStatus, status.reachable else { return .notConnected }
        // Round 35 L2 review N2: only from folders read whole (D556); the swap too. Try Again is at the page's top.
        if status.rootsFailure != nil { return .foldersNotRead }
        let roots = status.roots.map(\.path)
        guard roots.contains(root) else { return .notARootFolder }
        if let main, Self.sameFolder(main, root) { return .isMainRoot }
        let others = roots.filter { $0 != root }   // every other root, by Lidarr's exact path
        switch PathGuard.validateRoot(root, others: others) {
        case .ok: return nil
        case .equalsOther: return .sameAsOther
        case .nested: return .nested
        case .notAbsolute: return .notAbsolute
        }
    }

    /// Round 35 L2 fix round 1 (I2, D555): `root` is where new music goes now, and would otherwise do for Finds. The
    /// Finds page offers it as a swap, so a Finds folder confirmed on the wrong root can always be put right.
    func findsRootCanReplaceMainRoot(_ root: String) -> Bool {
        findsRootProblem(root) == .isMainRoot && findsRootProblem(root, main: nil) == nil
    }

    /// The owner confirmed `root` ("Use … for Finds?"). The library and mapping are chosen again afterwards.
    /// `replacingMainRoot` (fix round 1, I2): the owner confirmed the swap; new music stops going to `root` and the
    /// row offers the roots left (nothing adopted, D555). The two are never the same folder.
    func confirmFindsRoot(_ root: String, replacingMainRoot: Bool = false) throws(FindsProblem) {
        let replaces = replacingMainRoot && findsRootCanReplaceMainRoot(root)
        if !replaces, let problem = findsRootProblem(root) { throw problem }
        guard var setup = findsSetup else { throw .notConnected }
        if replaces, var lidarr = lidarrSetup {
            lidarr.rootFolderPath = nil
            lidarrSetup = lidarr
            setupStore.save(lidarr)
        }
        setup.findsRoot = root
        setup.library = nil
        setup.mapping = nil
        saveFinds(setup)
    }

    /// B6 / G2: `library` must be the Finds folder as Navidrome sees it (through `mapping` when the paths
    /// differ). The mapping is a mount prefix: the main root new music goes to must map too, and the library
    /// must neither equal, hold nor sit inside it, any other mapped Lidarr root, or any other Navidrome library.
    func chooseFindsLibrary(_ library: NavidromeLibrary, among all: [NavidromeLibrary],
                            mapping: PathMapping?) throws(FindsProblem) {
        guard var setup = findsSetup, let root = setup.findsRoot else { throw .notConnected }
        guard let main = lidarrSetup?.rootFolderPath else { throw .mainRootFirst }
        let toNavidrome: (String) -> String? = { path in mapping.map { $0.toNavidrome(path) } ?? PathGuard.standardize(path) }
        guard let mapped = toNavidrome(root), mapped == PathGuard.standardize(library.path) else {
            throw mapping == nil ? .pathsDiffer : .mappingMismatch
        }
        guard let mappedMain = toNavidrome(main) else { throw .mainRootNotMapped }
        let otherRoots = (lidarrStatus?.roots.map(\.path) ?? []).filter { $0 != root }.compactMap(toNavidrome)
        let others = [mappedMain] + otherRoots + all.filter { $0.id != library.id }.map(\.path)
        guard PathGuard.validateRoot(mapped, others: others) == .ok else { throw .overlapsLibrary }
        setup.library = library
        setup.mapping = mapping
        rememberFindsLibrary(library.id)
        saveFinds(setup)
        Task { await refreshFinds() }
    }

    /// Navidrome's library folders (`/api/library`).
    func navidromeLibraries() async throws -> [NavidromeLibrary] {
        guard libraryListsLibraries else { throw NavidromeError.notOnThisServer }   // Round 29 E2 (D386): nothing sent
        return try await request { try await $0.libraries() }
    }

    /// Deletes in Finds can't be undone when Lidarr's recycle bin is unset (G3, D10). Advice only (G5).
    var findsNeedsRecycleBinWarning: Bool { lidarrStatus?.reachable == true && lidarrStatus?.recycleBinSet == false }

    /// The confirmed Finds folder is never also where new music goes.
    /// Round 35 L2 fix round 1 (I1): only this Lidarr's Finds set-up counts; one left in memory from the Lidarr connected
    /// before never shapes what's offered or adopted for this one.
    func isFindsRoot(_ path: String) -> Bool {
        guard let finds = findsSetup, finds.lidarrScope == lidarrScope, let root = finds.findsRoot else { return false }
        return Self.sameFolder(root, path)
    }

    // MARK: - Finds-mode Try (Task 6.2a)

    /// What the runner adds with: fallback mode, plus Finds mode only when "Use a Finds folder" is on, the
    /// Finds setup is complete for this Lidarr and Navidrome account, and both tags are known. The runner
    /// checks the Finds root again against fresh root folders before each add (G2).
    var runnerSetup: RequestRunner.Setup? {
        guard var setup = lidarrSetup?.runnerSetup else { return nil }
        if let finds = findsSetup, finds.isComplete, let root = finds.findsRoot,
           let magpie = lidarrSetup?.magpieTagId, let find = lidarrSetup?.findTagId,
           !Self.sameFolder(root, setup.rootFolderPath) {
            setup.finds = RequestRunner.Setup.Finds(rootFolderPath: root, tagIds: [magpie, find])
        }
        return setup
    }

    /// Try sends new artists into the Finds folder.
    var triesGoIntoFinds: Bool { runnerSetup?.finds != nil }

    /// Where "Use a Finds folder" stands, for Settings.
    var findsStatus: FindsStatus {
        guard let finds = findsSetup, finds.useFindsFolder else { return .off }
        guard finds.isComplete else { return .notFinished }
        // Round 34 L1 (D542): set-up is per device (D439). A Lidarr set up on another device (shared sign-ins) isn't set
        // up here until "Set up Magpie in Lidarr" has run here, and until then nothing goes into Finds.
        guard lidarrSetup?.isProvisioned == true else { return .needsSetUpAgain }
        return lidarrSetup?.findTagId == nil ? .needsSetUpAgain : .on
    }

    /// Where Try says the song goes (B8: honest about fallback).
    var tryNote: String { triesGoIntoFinds ? TryCopy.findsNote : TryCopy.fallbackNote }

    // MARK: - Finds shelf (Task 6.2a)

    nonisolated static let playedFindsKeyPrefix = "magpie.findsPlayed."
    nonisolated static func playedFindsKey(_ navidromeScope: String) -> String { playedFindsKeyPrefix + navidromeScope }
    nonisolated static let findSongIdsKeyPrefix = "magpie.findsSongs."
    /// The Finds library's song ids as last read, per Navidrome account and library (D29 on a cold start).
    nonisolated static func findSongIdsKey(_ navidromeScope: String, libraryId: Int) -> String {
        "\(findSongIdsKeyPrefix)\(navidromeScope).\(libraryId)"
    }

    /// FM2: the Finds library id per Navidrome account, for the finds identity (D29). It is a Navidrome fact, so it
    /// outlives the Lidarr-scoped Finds setup: a Lidarr disconnect, a new key or address keep it. Replaced when the
    /// owner chooses another Finds library; forgotten on sign-out.
    nonisolated static let findsLibraryKeyPrefix = "magpie.findsLibrary."
    nonisolated static func findsLibraryKey(_ navidromeScope: String) -> String { findsLibraryKeyPrefix + navidromeScope }

    /// The library whose songs are finds: the Finds setup's, else the one remembered for this Navidrome account.
    var findsLibraryId: Int? {
        if let id = findsSetup?.library?.id { return id }
        return navidromeScope.flatMap { appDefaults.object(forKey: Self.findsLibraryKey($0)) as? Int }
    }

    private func rememberFindsLibrary(_ id: Int) {
        guard let scope = navidromeScope, appDefaults.object(forKey: Self.findsLibraryKey(scope)) as? Int != id else { return }
        appDefaults.set(id, forKey: Self.findsLibraryKey(scope))
        findsLibraryLearned()   // Y3: the Finds library is kept out of the lists, and may change the pick
    }

    /// FM2: the ids a read of the Finds library proves are all its songs; nil (unknown, so every song without a
    /// library id counts as a find) when the read stopped at its page limit.
    nonisolated static func findIds(_ read: NavidromeClient.LibrarySongs) -> Set<String>? {
        read.complete ? Set(read.songs.map(\.id)) : nil
    }

    /// FM2: the songs of ready Finds-mode requests are finds before any read lists them.
    func syncRequestFinds() {
        findsIdentity.setRequestFinds(Set(requests.filter { $0.isFind && $0.state == .ready }.compactMap(\.songId)))
    }

    /// The shelf now: the Finds library's songs, finds on their way, New finds.
    func findsShelf(now: Date = Date()) -> FindsShelf {
        // Round 29 E2 (D387): no Finds shelf in Aurral only, whatever Lidarr's requests hold.
        if hidesFindsAndTries { return FindsShelf(songs: [], requests: [], played: [], now: now) }
        return FindsShelf(songs: findSongs, requests: requests, played: playedFinds, now: now)
    }

    /// Reads the Finds library's songs again. A failure keeps what was read before. The finds identity reads the
    /// remembered Finds library even without a Lidarr (FM2); the shelf shows it only with a Finds setup.
    func refreshFinds() async {
        guard !isOffline else { return }   // Task 14: read again once back online (the saved ids stand meanwhile)
        guard let libraryId = findsLibraryId else {
            if !findSongs.isEmpty { findSongs = [] }
            return
        }
        do {
            let read = try await request { try await $0.songs(inLibrary: libraryId) }
            guard findsLibraryId == libraryId, let scope = navidromeScope else { return }   // changed meanwhile
            let key = Self.findSongIdsKey(scope, libraryId: libraryId)
            let ids = Self.findIds(read)
            if let ids {
                appDefaults.set(Array(ids).sorted(), forKey: key)
                lettingGoSongIds.formIntersection(ids)   // gone from the library: nothing left to hide
            } else {
                // FM2: never a silent cap. Unknown songs count as finds (no scrobble) until a complete read.
                Log.logger("finds").error("Finds library read stopped at its limit (\(read.songs.count, privacy: .public) songs): unknown songs count as finds")
                appDefaults.removeObject(forKey: key)
            }
            findIdsCache = (key, ids)
            let shelf = findsSetup?.library?.id == libraryId ? read.songs.filter { !lettingGoSongIds.contains($0.id) } : []
            if shelf != findSongs { findSongs = shelf } else { syncFindsIdentity() }
        } catch {
            Log.logger("finds").error("finds not read: \(Log.category(of: error), privacy: .public)")
        }
    }

    /// D29: the song is in the Finds library (never scrobbled).
    func isFind(_ song: Song) -> Bool { findsIdentity.isFind(song) }

    /// The Finds library counts whenever one is chosen, even with "Use a Finds folder" off: what's already in
    /// it is still a find. Its song ids come from the last read, saved per account and library; until there
    /// is one, the identity fails closed (`FindsIdentity`).
    func syncFindsIdentity() {
        guard let libraryId = findsLibraryId, let scope = navidromeScope else {
            findIdsCache = nil
            findsIdentity.set(libraryId: findsLibraryId, songIds: nil)
            return
        }
        let key = Self.findSongIdsKey(scope, libraryId: libraryId)
        if findIdsCache?.key != key {
            findIdsCache = (key, appDefaults.stringArray(forKey: key).map { Set($0) })
        }
        findsIdentity.set(libraryId: libraryId, songIds: findIdsCache?.ids)
    }

    /// A find that starts playing is no longer new (saved per Navidrome account).
    func watchFindPlays() {
        findPlaysWatch = Task { [weak self, player] in
            let current = Observations { @MainActor in player.queue.current?.song }
            for await song in current {
                guard let self else { return }
                guard let song, self.isFind(song), let scope = self.navidromeScope,
                      !self.playedFinds.contains(song.id) else { continue }
                self.playedFinds.insert(song.id)
                self.appDefaults.set(Array(self.playedFinds), forKey: Self.playedFindsKey(scope))
            }
        }
    }

    private func saveFinds(_ setup: FindsSetup) {
        findsSetup = setup
        findsStore.save(setup)
    }

    /// The same folder after standardising, ignoring case (refusing more is the safe side).
    nonisolated static func sameFolder(_ a: String, _ b: String) -> Bool {
        guard let a = PathGuard.standardize(a), let b = PathGuard.standardize(b) else { return a == b }
        return a.lowercased() == b.lowercased()
    }
}
