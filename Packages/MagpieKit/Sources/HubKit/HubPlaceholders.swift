import Foundation
import MagpieCore

/// Round 43 I1 (owner, 2026-12-18; D654): the values the apps give their unchanged clients in Magpie server mode (plan
/// §4.5). The server strips every one of them and injects the real sign-in, so none is a secret; the same constants
/// are in the web repo.
public enum HubPlaceholders {
    /// The session every emulated sign-in answers with (three base64url parts, so AudioMuse-AI's token check passes).
    public static let session = "magpie.hub.session"
    /// ListenBrainz's token, Aurral's password and AudioMuse-AI's password.
    public static let listenBrainzToken = "magpie-hub"
    public static let aurralPassword = "magpie-hub"
    public static let audioMusePassword = "magpie-hub"

    /// Lidarr's key, one per Lidarr instance: a new Lidarr behind the same server is a new ledger scope (D-P15).
    public static func lidarrKey(instance: String) -> String { "magpie-hub-\(instance)" }
    /// slskd's key, one per slskd instance, for the same reason.
    public static func slskdKey(instance: String) -> String { "magpie-hub-\(instance)" }

    /// Where a service's client points in Magpie server mode: `<hub>/hub/<kind>` (its path kept). Nil for ListenBrainz,
    /// which is one of the fixed outside services (`ListenBrainzClient(hubBase:)`).
    public static func base(_ kind: HubServiceKind, hub: URL) -> URL? {
        guard kind != .listenbrainz else { return nil }
        return ServerEndpoint(bases: [hub]).url(hub, path: "hub/\(kind.rawValue)")
    }
}
