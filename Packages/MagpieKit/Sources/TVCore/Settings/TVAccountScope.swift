import CryptoKit
import Foundation

/// Round 32 T4 (owner, 2026-12-06): the signed-in account's scope, exactly as the phone works it out
/// (`AppModel.libraryScope`, D379): a hash of the first address and the username (Aurral's library adds its own prefix),
/// never either in clear. The TV keys its per-account choices (library roles, Playlists All or Yours, waiting plays) by
/// it, and a copied snapshot's account choices apply only when its account key matches it (PD20; D481).
public enum TVAccountScope {
    public static func scope(base: URL, username: String, source: TVLibrarySource) -> String {
        var text = base.absoluteString.lowercased()
        while text.hasSuffix("/") { text.removeLast() }
        let name = switch source {
        case .navidrome: username
        case .aurral: "aurral-library|" + username.lowercased()
        }
        let digest = SHA256.hash(data: Data("\(text)|\(name)".utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    public static func scope(_ session: TVSavedSession) -> String? {
        if let carried = session.accountScopeOverride { return carried }   // Round 43 I4 (D678): carried by the move
        guard let base = session.endpoint.bases.first else { return nil }
        return scope(base: base, username: session.credentials.username, source: session.source)
    }
}
