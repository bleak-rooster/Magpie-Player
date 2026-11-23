import AurralKit
import Foundation

/// Round 14 A1 fix M3 (D80): what the signed-in Aurral can do and what its user may do, read fresh from Aurral's
/// bootstrap at sign-in, at launch and on each return to the foreground (at most every `aurralCapabilitiesInterval`
/// unless forced). The login saved in the Keychain carries the permissions Aurral gave at that login only, so nothing
/// gates on it: callers gate on `aurralCapabilities`, `aurralCanAddFlow` and `aurralHasDownloader`.
extension AppModel {
    nonisolated static let aurralCapabilitiesInterval: TimeInterval = 5 * 60

    /// Reads the bootstrap again (the user too, from `/api/auth/me`, when the bootstrap doesn't name them). Offline,
    /// without Aurral, or within the interval, nothing is asked; a failure keeps the last answer.
    func refreshAurralCapabilities(force: Bool = false) async {
        guard let client = aurralClient, !isOffline else { return }
        if !force, let at = discover.bootstrapReadAt,
           discover.now().timeIntervalSince(at) < Self.aurralCapabilitiesInterval { return }
        let account = discover.connection?.account
        do {
            let read = try await client.bootstrapWithSources(notingContract: false)   // Round 29 E4 (D392): one read
            var bootstrap = read.0
            if bootstrap.user == nil, bootstrap.capabilities.anyDiscover { bootstrap.user = try? await client.me() }
            guard discover.connection?.account == account else { return }   // another account meanwhile
            // Round 29 A fix round 1 (task M6): the session learns the contract only once the read is known to be this
            // account's, together with the capabilities the screens read, so the two never disagree.
            await client.noteContract(bootstrap.capabilities.contract)
            discover.bootstrap = bootstrap
            discover.bootstrapReadAt = discover.now()
            await noteAurralSourceSignals(read.1)   // Round 29 E4 (D392): a "no" never outlives the next bootstrap
        } catch {
            noteAurralError(error)
        }
    }

    /// Round 29 A fix round 2 (m1, D354): Aurral changed under Magpie (`aurralChanged`): the bootstrap is read again
    /// at once, so the screens' capabilities and words and the session's spelling agree before the owner tries again.
    func noteAurralChanged(_ error: Error) async {
        guard (error as? AurralError) == .aurralChanged else { return }
        await refreshAurralCapabilities(force: true)
    }

    /// What this Aurral can do, as last read (none before the first read, without Aurral, or on 2.10).
    var aurralCapabilities: AurralCapabilities {
        guard aurralSetUp else { return .none }
        return discover.bootstrap?.capabilities ?? .none
    }

    /// Add flow may show: this Aurral has Discover playlists and its user has accessFlow (or is an admin), as last read.
    var aurralCanAddFlow: Bool {
        aurralCapabilities.editorialPlaylists && discover.bootstrap?.user?.canAddFlow == true
    }

    /// Whether Aurral has a download source set up (nil: it hasn't said; Add flow then doesn't warn).
    var aurralHasDownloader: Bool? { aurralSetUp ? discover.bootstrap?.hasDownloader : nil }

    /// Round 29 A (owner, 2026-11-23, D352): which app contract the signed-in Aurral speaks, as last read (`.none`
    /// before the first read, without Aurral, or on an Aurral Magpie can't vouch for). B reads it for its file-path
    /// step, E1 for whether "Aurral only" can be chosen.
    var aurralContract: AurralContract { aurralCapabilities.contract }

    /// Round 29 A (D358): deleting one of the user's Aurral playlists keeps its songs in the library on Aurral 3
    /// (3.0.1's static playlist delete releases the playlist's library songs without deleting their files), so the
    /// chart flow's Remove and Delete playlist confirmations say so there; 2.13 keeps its own words.
    var aurralPlaylistDeleteKeepsSongs: Bool { aurralContract == .v2_3x }

    /// Round 29 A (D358): the chart flow Remove confirmation's message for this Aurral.
    var chartFlowRemoveNote: String {
        aurralPlaylistDeleteKeepsSongs ? AurralDeleteCopy.songsStay : DiscoverPagesCopy.removeFlowNote
    }

    /// Round 29 A fix round 1 (task M4, D358): Edit flow's note for this Aurral.
    var chartFlowEditNote: String {
        aurralPlaylistDeleteKeepsSongs ? DiscoverPagesCopy.editFlowNoteSongsStay : DiscoverPagesCopy.editFlowNote
    }
}
