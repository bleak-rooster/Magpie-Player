import AurralKit
import Foundation
import HubKit
import LidarrKit
import ListenBrainzKit
import MagpieCore
import NavidromeKit
import Playback
import Requests

/// Round 43 I2 (owner answer 7, 2026-12-18, verbatim: "I should be able to transition from a traditional login to a
/// Magpie webapp login without losing my settings and my downloaded content."; plan §4.9, D-P23–D-P28; D690–D694):
/// what a move ended in.
enum HubMoveResult: Equatable, Sendable {
    /// Moved; the Lidarr ledger came too only when `carriedLidarr` (§6: the "Moved without Lidarr" line otherwise).
    case moved(carriedLidarr: Bool)
    /// The server's music isn't the music on this device: nothing moved ("Start fresh" or "Stay as I am").
    case notTheSame
    /// A read failed: nothing changed, the device credential was signed out at the server.
    case couldntCheck
    /// A Lidarr or slskd write is under way.
    case busy
    case offline
    /// Plain http to a public address: the owner's yes first (nothing sent).
    case needsConsent(URL)
    /// The sign-in itself failed: §6's words for it, and whether "Open Magpie server" applies.
    case signInFailed(String, opensServer: Bool)
}

/// The lines a move adds after "Moved." (§6).
struct HubMoveNotes: Equatable, Sendable {
    var carriedLidarr = false
    var hadLidarr = false
    var slskdOff = false
    var listenBrainzHeld = false

    var lines: [String] {
        var lines = [HubCopy.moved]
        if hadLidarr, !carriedLidarr { lines.append(HubCopy.movedWithoutLidarr) }
        if slskdOff { lines.append(HubCopy.slskdOff) }
        if listenBrainzHeld { lines.append(HubCopy.listenBrainzHeld) }
        return lines
    }
}

/// A signed-in device credential waiting for "Start fresh" or "Stay as I am" (in memory only, §4.9 step 2).
struct HubPendingMove: Sendable {
    var address: URL
    var signIn: HubSignIn
}

extension AppModel {
    // MARK: - What I3 reads

    var hubPendingMove: HubPendingMove? {
        get { hub.pendingMove }
        set { hub.pendingMove = newValue }
    }
    var hubMoveNotes: HubMoveNotes? {
        get { hub.moveNotes }
        set { hub.moveNotes = newValue }
    }
    var hubWriteInFlightForTesting: Bool { hub.writeInFlightForTesting }

    /// Magpie server mode with the direct library sign-in still on this device: "Sign in directly instead" and "Forget
    /// earlier sign-ins" are offered (D-P27, D-P28).
    var hasEarlierSignIns: Bool {
        _ = hub.earlierRevision
        return hub.box.active != nil && hub.direct.hasLibrarySignIn
    }

    /// The direct sign-in this device runs on has data a move can keep (Connect's Magpie server row, and Settings' row,
    /// move instead of starting fresh, §4.9). The proof reads the direct library account's keys, so its session must be
    /// open (a saved sign-in waiting for consent opens none: Connect then signs in plainly, and that account's data stays
    /// under its own keys for when it is used again).
    var hasDirectDataForMove: Bool { !hub.box.isActive && session != nil && hub.direct.hasLibrarySignIn }

    // MARK: - Moving

    /// §4.9 steps 1–5: refuse while busy or offline; sign in (the credential in memory only); prove (D-P24, D-P25)
    /// through a transport used only for the proof, reads only; then write the item with what is carried and switch in
    /// place. Never `signOut()`; the direct sign-ins stay (D-P27).
    func moveToHub(address: URL, username: String, password: String) async -> HubMoveResult {
        guard hubMode == nil, session != nil else { return .couldntCheck }
        if isOffline { return .offline }
        if hubMoveWriteInFlight { return .busy }
        hubPendingMove = nil
        let signIn: HubSignIn
        do {
            signIn = try await hubDeviceSignIn(address: address, username: username, password: password)
        } catch let consent as PlainHTTPConsentRequired {
            return .needsConsent(consent.urls.first ?? address)
        } catch {
            return .signInFailed(HubCopy.message(for: error, address: address), opensServer: HubCopy.offersOpenServer(for: error))
        }
        let proof = await proveMove(address: address, signIn: signIn)
        // A write that started while the proof read (or a session that changed): nothing is carried.
        guard hubMode == nil, session != nil else { await signOutDevice(address, signIn.credential); return .couldntCheck }
        if hubMoveWriteInFlight { await signOutDevice(address, signIn.credential); return .busy }
        switch proof {
        case .couldntCheck:
            await signOutDevice(address, signIn.credential)
            return .couldntCheck
        case .notTheSame:
            hubPendingMove = HubPendingMove(address: address, signIn: signIn)
            return .notTheSame
        case .same(let carried, let notes):
            let connection = HubConnection(base: address, username: signIn.me.user.username, credential: signIn.credential,
                                           carried: carried, me: signIn.me)
            do { try hub.store.save(connection) } catch {
                await signOutDevice(address, signIn.credential)   // M6: nothing switches without the item saved
                return .couldntCheck
            }
            hubMoveNotes = notes
            switchToHub(connection, me: signIn.me)
            return .moved(carriedLidarr: carried.lidarr != nil)
        }
    }

    /// "Start fresh with the Magpie server": the item without `carried`; the old data stays under its keys.
    func startFreshWithHub() async {
        guard let pending = hubPendingMove, hubMode == nil else { return }
        hubPendingMove = nil
        let connection = HubConnection(base: pending.address, username: pending.signIn.me.user.username,
                                       credential: pending.signIn.credential, me: pending.signIn.me)
        guard (try? hub.store.save(connection)) != nil else {
            await signOutDevice(pending.address, pending.signIn.credential)
            return
        }
        // Round 43 S43 M2 (D687): plays that could not be set aside are never sent to the other library: no switch.
        guard await stashScrobblesForModeSwitch() else {
            hub.store.clear()   // the item just written goes again: the device stays signed in directly
            await signOutDevice(pending.address, pending.signIn.credential)
            return
        }
        hubMoveNotes = HubMoveNotes()
        switchToHub(connection, me: pending.signIn.me)
        await restoreStashedScrobbles()   // plays set aside the last time this device ran through this library
    }

    /// "Stay as I am": the device credential is signed out at the server; nothing written.
    func stayAsIAm() async {
        guard let pending = hubPendingMove else { return }
        hubPendingMove = nil
        await signOutDevice(pending.address, pending.signIn.credential)
    }

    /// §4.9 step 6, "Sign in directly instead": the device signs out at the server (best effort), the item goes, and the
    /// kept direct sign-ins connect the normal way. The keys are the direct ones, so everything is there.
    func signInDirectlyInstead() async {
        guard let active = hub.box.active, hasEarlierSignIns else { return }
        if active.carriedForLibrary == nil { await stashScrobblesForModeSwitch() }   // the server's library's own plays
        await signOutDevice(active.base, active.credential)
        hub.store.clear()
        hub.connection = nil
        hub.setCredential(nil)
        hub.box.set(.direct)
        hub.signedOutNotice = false
        syncHubMode()
        switchLibraryForMode()
        await restoreStashedScrobbles()
    }

    /// "Forget earlier sign-ins": the direct sign-ins go from this device (the data stays; nothing is sent).
    func forgetEarlierSignIns() {
        guard hub.box.active != nil else { return }
        hub.direct.clearAll()
        (slskdStore as? HubSwitchedSlskdStore)?.direct.clear()
        (audioMuseState.store as? HubSwitchedAudioMuseStore)?.direct.clear()
        hub.earlierRevision += 1   // observers read `hasEarlierSignIns` again
    }

    // MARK: - Steps

    /// Switches in place (§4.9 step 5): playback paused (the queue kept), downloads re-queued with the server's URLs,
    /// every client rebuilt from `me`, the server's credential on every bound transport.
    func switchToHub(_ connection: HubConnection, me: HubMe) {
        hub.connection = connection
        hub.signedOutNotice = false
        activateHub(connection, me: me)
        switchLibraryForMode()
    }

    func signOutDevice(_ base: URL, _ credential: HubDeviceCredential) async {
        let client = HubClient(base: base, transport: HubTransport(transport, credential: HubCredential(base: base, token: credential.deviceToken)),
                               deviceToken: credential.deviceToken)
        try? await client.signOut()
    }

    /// A Lidarr or slskd write may be under way: a request being resolved or added, a Keep, Not for me, clean-up, kept
    /// single or Bring in more still going (when in doubt, don't move).
    var hubMoveWriteInFlight: Bool {
        if hubWriteInFlightForTesting { return true }
        return requests.contains { r in
            switch r.state {
            case .resolving, .adding: return true
            default: break
            }
            return r.keep != nil || r.notForMe != nil || r.cleanupPending || (r.keptSingle?.isOpen ?? false)
                || !(r.bringingIn ?? []).isEmpty || (r.lossless?.isActive ?? false)
        }
    }

    enum HubProof: Equatable {
        case same(HubCarried, HubMoveNotes)
        case notTheSame
        case couldntCheck
    }

    /// D-P24 and D-P25, through a `HubTransport` used only for this (bearer added, reads only).
    func proveMove(address: URL, signIn: HubSignIn) async -> HubProof {
        guard let s = session, let directScope = navidromeScope, let directArtwork = artworkScope else { return .couldntCheck }
        let me = signIn.me
        let proofTransport = HubTransport(transport, credential: HubCredential(base: address, token: signIn.credential.deviceToken))
        // The library kinds must agree, and (1) the server's saved upstream username must be the direct one.
        let kind: HubServiceKind = s.source == .aurralOnly ? .aurral : .navidrome
        let active = HubBox.Active(base: address, username: me.user.username, credential: signIn.credential, me: me, carried: nil)
        guard active.libraryKind == kind, let libraryBase = active.base(kind), let libraryInstance = me.service(kind).instance,
              HubMoveProof.usernameMatches(direct: s.username, hub: me.service(kind).username) else { return .notTheSame }
        // (2) the songs, read fresh.
        let flavour: LibraryFlavour = kind == .aurral
            ? .aurral(username: me.user.username, password: signIn.credential.libraryKey) : .navidrome
        let library = NavidromeClient(endpoint: ServerEndpoint(bases: [libraryBase]),
                                      credentials: NavidromeCredentials(username: me.user.username, password: signIn.credential.libraryKey),
                                      transport: proofTransport, flavour: flavour)
        if kind == .navidrome { guard (try? await library.connect()) != nil else { return .couldntCheck } }
        let samples = await hubMoveSamples()
        let savedFolders = appDefaults.array(forKey: Self.musicFoldersKey(directScope)) as? [Int]
        let outcome = await HubMoveProof.proveLibrary(
            samples: samples,
            read: { id in
                do { return try await library.song(id: id) } catch { throw HubMoveProof.readFailure(error) }
            },
            savedFolderIds: savedFolders, readFolders: { try await library.musicFolders() })
        switch outcome {
        case .notTheSame: return .notTheSame
        case .couldntCheck: return .couldntCheck
        case .same: break
        }
        var notes = HubMoveNotes()
        var carried = HubCarried(libraryScope: directScope, artworkScope: directArtwork, libraryInstance: libraryInstance,
                                 aurralFeedScope: nil, aurralAccountKey: nil, aurralInstance: nil, lidarr: nil,
                                 listenBrainzHeld: false, directBase: s.endpoint.bases[0], directUsername: s.username,
                                 provedAt: Date())
        // Aurral's keys: only when the emulated login names the saved Aurral user (D-P24).
        if let direct = discover.connection, let directUser = direct.login?.user.id, active.ready(.aurral),
           let aurralBase = active.base(.aurral), let aurralInstance = me.service(.aurral).instance,
           let login = try? await AurralClient.signIn(base: aurralBase, username: me.user.username,
                                                      password: HubPlaceholders.aurralPassword, transport: proofTransport),
           login.user.id == directUser {
            carried.aurralFeedScope = aurralFeedsScope
            carried.aurralAccountKey = Self.aurralAccountKey(direct)
            carried.aurralInstance = aurralInstance
        }
        // Lidarr's ledger: only on proof of the same Lidarr, bound to its instance (D-P25).
        if let direct = lidarrClient {
            notes.hadLidarr = true
            // The runner's own view of the direct Lidarr's ledger (its scope; nothing read from another). None: unproven.
            if active.ready(.lidarr), let instance = me.service(.lidarr).instance, let lidarrBase = active.base(.lidarr),
               let view = ledger, view.instance == direct.instanceScope,
               let entries = try? await view.entries {   // unreadable: unproven, nothing carried
                let hubLidarr = LidarrClient(base: lidarrBase, apiKey: HubPlaceholders.lidarrKey(instance: instance),
                                             transport: proofTransport)
                let reads = HubMoveProof.LidarrReads(album: { try await hubLidarr.album(id: $0) },
                                                     artist: { try await hubLidarr.artist(id: $0) },
                                                     rootFolders: { try await hubLidarr.rootFolders().map(\.path) })
                if await HubMoveProof.proveLidarr(entries: entries, findsRoot: findsSetup?.findsRoot, reads: reads) == .same {
                    carried.lidarr = HubCarried.CarriedLidarr(instanceScope: direct.instanceScope, instance: instance)
                    notes.carriedLidarr = true
                }
            }
        }
        // slskd's records are never carried (D-P26).
        notes.slskdOff = slskd != nil
        // ListenBrainz (D-P27): queued plays go through the server only for the same user.
        carried.listenBrainzHeld = await listenBrainzPlaysStayDirect(hubUser: me.service(.listenbrainz))
        notes.listenBrainzHeld = carried.listenBrainzHeld
        return .same(carried, notes)
    }

    /// Up to 20 songs the phone knows: its downloads, then the songs kept from playing, then the scrobble queue (played
    /// lately keeps ids only, so it can't be compared).
    func hubMoveSamples() async -> [HubMoveProof.Sample] {
        let entries = await downloads?.store.entries() ?? []
        func sample(_ entry: AudioEntry) -> HubMoveProof.Sample {
            HubMoveProof.Sample(songId: entry.songId, title: entry.metadata.title, albumId: entry.metadata.albumId,
                                duration: entry.metadata.duration,
                                suffix: entry.kind == .download && entry.quality == .original ? entry.metadata.suffix : nil)
        }
        let byDate = entries.sorted { $0.downloadedAt > $1.downloadedAt }
        let queued = await scrobbles.queue.pending(.navidrome) + scrobbles.queue.pending(.listenBrainz)
        return HubMoveProof.samples(
            downloads: byDate.filter { $0.kind == .download }.map(sample),
            catalogue: byDate.filter { $0.kind == .cache }.map(sample),
            playedLately: [],
            queue: queued.map { HubMoveProof.Sample(songId: $0.song.songId, title: $0.song.title, albumId: $0.song.albumId,
                                                    duration: $0.song.duration, suffix: nil) })
    }

    /// True when ListenBrainz plays wait in the queue for the direct token's user and the server's ListenBrainz is
    /// another user (or none): they stay with the earlier account. Asked while still direct (the direct client).
    func listenBrainzPlaysStayDirect(hubUser: HubService) async -> Bool {
        guard let token = (tokenStore.load()), !(await scrobbles.queue.pending(.listenBrainz)).isEmpty else { return false }
        guard hubUser.state == .ready, let hubName = hubUser.username else { return true }
        guard let directName = try? await makeListenBrainzClient(token: token).tokenUser() else { return true }
        return directName.compare(hubName, options: .caseInsensitive) != .orderedSame
    }
}

// MARK: - The scrobble queue across "Start fresh" (D693)

extension AppModel {
    /// The file plays queued for a direct account wait in while this device runs through a Magpie server as another
    /// library ("Start fresh"): one queue belongs to one account, so they are set aside (never sent to the server's
    /// library, never lost) and come back when that account signs in directly again.
    nonisolated static func stashedScrobblesURL(in directory: URL, scope: String) -> URL {
        let name = FindsSetupStore.navidromeScope(base: URL(string: "magpie:stash")!, username: scope)
            .addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "stash"
        return directory.appending(path: "Magpie/ScrobbleStash/\(name.prefix(80)).json")
    }

    /// Before a switch that changes the library account ("Start fresh", and back from it): the queue's plays go aside
    /// under the account's scope, and the queue is emptied, so the other library is never sent them.
    /// False: the plays could not be set aside (S43 M2), and nothing was cleared.
    @discardableResult
    func stashScrobblesForModeSwitch() async -> Bool {
        guard let scope = navidromeScope else { return true }
        let queue = scrobbles.queue
        let items = await queue.pending(.navidrome) + queue.pending(.listenBrainz)
        guard !items.isEmpty else { forgetScrobbleQueueAccount(); return true }   // nothing to set aside, nothing to clear
        guard let data = try? JSONEncoder().encode(items) else { return false }
        let url = Self.stashedScrobblesURL(in: dataDirectory, scope: scope)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            return false   // not set aside: the queue stays as it is, and the caller does not switch
        }
        await queue.clear()
        forgetScrobbleQueueAccount()
        return true
    }

    /// Back on the direct account: its set-aside plays join the queue again (once), then go as usual.
    func restoreStashedScrobbles() async {
        guard let scope = navidromeScope else { return }
        let url = Self.stashedScrobblesURL(in: dataDirectory, scope: scope)
        guard let data = try? Data(contentsOf: url), data.count <= 4 * 1024 * 1024,
              let items = try? JSONDecoder().decode([QueuedScrobble].self, from: data) else { return }
        // S43 M2: queue first (the queue dedupes by id), then the stash goes: a crash between keeps the plays.
        let queue = scrobbles.queue
        let have = Set((await queue.pending(.navidrome) + queue.pending(.listenBrainz)).map(\.id))
        for item in items.prefix(5_000) where !have.contains(item.id) { await queue.enqueue(item) }
        try? FileManager.default.removeItem(at: url)
        drainScrobblesSoon()
    }
}
