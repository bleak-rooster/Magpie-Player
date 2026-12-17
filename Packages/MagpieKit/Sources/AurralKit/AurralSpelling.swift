import Foundation

/// Round 29 A (owner, 2026-11-23): the one table of the paths Aurral 3 renamed (D353). Aurral 3.0.1's app contract 2
/// calls 2.13's shared playlists static playlists (`/api/playlists/static-playlists`, same bodies) and replaced the
/// Discover editorial routes with browse playlists (`/api/discover/playlists`, `/links`, `/:provider/:id`,
/// `/:provider/:id/library`). Every send that names one of these paths builds it here, so 2.13 keeps working (Q8) and
/// each Aurral is sent only its own spelling; `AurralRoute.isAllowed(method:path:contract:)` refuses the other one.
/// `.none` (nothing read yet, or an Aurral Magpie can't vouch for, where none of these features is offered) keeps
/// 2.13's spelling. Community playlists (aurral.org and other people's servers) are never named (D355). Pinned whole by
/// `scripts/check-writes.sh`.
public enum AurralSpelling {
    /// The browse providers Magpie may name on contract 2: Deezer's playlists and Aurral's own mixes and discovery
    /// lists. Never `community`.
    public static let browseProviders = ["deezer", "mix", "discovery"]

    /// The shared (2.13) or static (3.x) playlists' path segment.
    public static func sharedPlaylists(contract: AurralContract) -> String {
        contract == .v2_3x ? "static-playlists" : "shared-playlists"
    }

    /// `api/playlists/<shared|static>-playlists`: the create, and the base of each playlist's own routes.
    public static func playlists(contract: AurralContract) -> String {
        "api/playlists/" + sharedPlaylists(contract: contract)
    }

    /// For you and Browse more's shelves.
    public static func browseShelf(contract: AurralContract) -> String {
        contract == .v2_3x ? "api/discover/playlists" : "api/discover/editorial"
    }

    /// A Deezer song's artist and album MBIDs.
    public static func browseLinks(contract: AurralContract) -> String {
        contract == .v2_3x ? "api/discover/playlists/links" : "api/discover/editorial/links"
    }

    /// One browse playlist's songs: 2.13 has only Deezer's (digits); contract 2 names the provider (Deezer's ids are
    /// digits, Aurral's own plain ids). Nil for any other provider or id: nothing is sent.
    public static func browseDetail(provider: String, id: String, contract: AurralContract) -> String? {
        guard isBrowseId(provider: provider, id: id) else { return nil }
        if contract == .v2_3x { return "api/discover/playlists/" + provider + "/" + id }
        return provider == "deezer" ? "api/discover/editorial/" + id : nil
    }

    /// Add flow: the browse playlist into the user's Aurral playlists. Fix round 1 (security L3): Deezer's only.
    public static func browseAdd(provider: String, id: String, contract: AurralContract) -> String? {
        guard provider == "deezer" else { return nil }
        return browseDetail(provider: provider, id: id, contract: contract).map { $0 + "/library" }
    }

    /// Round 40 A1 (owner, 2026-12-15, Q3; D586): Update now on a live chart Aurral keeps, `…/static-playlists/<id>/sync`:
    /// Aurral 3 only (2.13's live charts are never its imports), a plain id; nil otherwise: nothing is sent.
    public static func staticPlaylistSync(id: String, contract: AurralContract) -> String? {
        guard contract == .v2_3x, AurralRoute.isPlainId(Substring(id)) else { return nil }
        return playlists(contract: contract) + "/" + id + "/sync"
    }

    /// A provider Magpie may name, with an id of its shape.
    static func isBrowseId(provider: String, id: String) -> Bool {
        guard browseProviders.contains(provider) else { return false }
        return provider == "deezer" ? AurralRoute.isDigits(Substring(id), max: 20) : AurralRoute.isPlainId(Substring(id))
    }
}
