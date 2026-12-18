import Foundation
import HubKit

/// Round 43 I2 (owner answer 7, 2026-12-18: "I should be able to transition from a traditional login to a Magpie webapp
/// login without losing my settings and my downloaded content"; plan §4.9, D-P23, D-P25; D690): what a proven move
/// adopts from the direct sign-in. Nothing is copied or deleted: in Magpie server mode the computed keys return these, so
/// downloads, the offline catalogue, Home, played lately, Finds, the scrobble queue, artwork and Discover are found where
/// they already are, and a return to the same direct sign-in finds them under the same keys.
struct HubCarried: Codable, Equatable, Sendable {
    /// `navidromeScope` of the direct library account (Navidrome's, or Aurral's library's).
    var libraryScope: String
    /// `artworkScope` of the direct library account ("first address|username").
    var artworkScope: String
    /// The Magpie server's library `instance` (Navidrome's, or Aurral's for the Aurral library) the proof read: the
    /// carried keys apply only while the library is that instance (D-P15: another one is another library).
    var libraryInstance: String
    /// The Discover feeds' disk scope, only when the Magpie server's Aurral is proven the same Aurral user (D-P24).
    var aurralFeedScope: String?
    /// The Aurral account key (saved library choice, own requests), on the same proof.
    var aurralAccountKey: String?
    /// The Magpie server's Aurral `instance` the Aurral keys were proven against.
    var aurralInstance: String?
    /// The direct Lidarr's ledger scope, only on D-P25's proof, bound to the Lidarr instance it was proven against.
    var lidarr: CarriedLidarr?
    /// D-P27: ListenBrainz plays queued for the direct token's user wait for it (the Magpie server's ListenBrainz is
    /// another user, or none): nothing goes to ListenBrainz through the Magpie server while this holds.
    var listenBrainzHeld: Bool
    /// The direct library account the data came from (D-P28: "Sign in directly instead" goes back only to it).
    var directBase: URL
    var directUsername: String
    var provedAt: Date

    struct CarriedLidarr: Codable, Equatable, Sendable {
        /// The direct Lidarr's `instanceScope` (24 lowercase hex).
        var instanceScope: String
        /// The Magpie server's Lidarr `instance` it was proven against (D-P15: another instance drops the override).
        var instance: String
    }

    var isWellFormed: Bool {
        let scopes = [libraryScope, artworkScope] + [aurralFeedScope, aurralAccountKey].compactMap { $0 }
        guard scopes.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 1024 }), HubTokens.isInstance(libraryInstance),
              aurralInstance.map(HubTokens.isInstance) ?? true,
              !directUsername.isEmpty, directUsername.utf8.count <= HubContract.maxNameBytes else { return false }
        if let lidarr {
            guard Self.isScope(lidarr.instanceScope), HubTokens.isInstance(lidarr.instance) else { return false }
        }
        return true
    }

    /// Today's `instanceScope` shape: 24 lowercase hex.
    static func isScope(_ s: String) -> Bool {
        s.count == 24 && s.unicodeScalars.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    /// The carried Aurral keys, only while the Magpie server's Aurral is the instance they were proven against.
    func aurralKeys(forInstance instance: String?) -> (feedScope: String, accountKey: String)? {
        guard let aurralInstance, let instance, aurralInstance == instance, let aurralFeedScope, let aurralAccountKey else {
            return nil
        }
        return (aurralFeedScope, aurralAccountKey)
    }

    /// The carried Lidarr scope, only while the Magpie server's Lidarr is the instance it was proven against
    /// (D-P25, D-P15): any other instance, or none, and the client uses its own (placeholder-key) scope.
    func lidarrScope(forInstance instance: String?) -> String? {
        guard let lidarr, let instance, lidarr.instance == instance else { return nil }
        return lidarr.instanceScope
    }
}
