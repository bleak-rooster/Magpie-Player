import AurralKit
import Foundation
import MagpieCore

/// Round 33 A1 (owner, 2026-12-08): one tile of the TV's Discover: one of the signed-in user's Aurral flows or Aurral
/// playlists, with the Navidrome playlist Aurral made for it when there is one (D515). Flows and playlists sit together
/// in one grid ("Aurral playlists and flows are combined together"), each saying which it is in words.
public struct TVDiscoverItem: Sendable, Equatable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable { case flow, playlist }

    /// Aurral's id for the flow or playlist (unique among the user's items).
    public var id: String
    public var name: String
    public var kind: Kind
    /// The Navidrome playlist Aurral made for it (D181's names, D202's claims); nil while it is still being made (D271).
    public var playlist: Playlist?
    /// How far a run has got, while one is under way and Aurral counts it.
    public var progress: AurralProgress?

    public init(id: String, name: String, kind: Kind, playlist: Playlist?, progress: AurralProgress? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.playlist = playlist; self.progress = progress
    }

    /// A page's route: by Aurral's id and the playlist (consistent with `==`; `AurralProgress` isn't hashable).
    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(playlist?.id)
    }

    /// Under the tile: "Flow · 25 songs", "Playlist · 12 songs"; still being made: "Getting songs: 3 of 10", else
    /// "Not ready yet. Check back later." (the phone's D271 words; never "Downloading": the TV starts nothing).
    public var line: String {
        if let playlist { return TVDiscoverCopy.itemLine(kind, songs: playlist.songCount) }
        if let progress { return TVDiscoverCopy.progress(progress) }
        return TVDiscoverCopy.notReady
    }

    /// The line's symbol (state is text plus a symbol, never a shape alone).
    public var symbol: String {
        if playlist != nil { return kind == .flow ? "sparkles" : "music.note.list" }
        return progress != nil ? "clock" : "hourglass"
    }
}

/// Round 33 A1 (owner, 2026-12-08, R4): which Navidrome playlists are Aurral's, and the user's Discover, by the phone's
/// rules with what a read-only TV reads (Aurral's status and Navidrome's playlist list; D515–D517):
/// - **Aurral's** (left out of Playlists, D185): every playlist named as any Aurral item, the user's or another user's
///   (D181's names: the name, "<owner> - <name>", the older "[A]"/"Aurral" forms, the file-name form, a copy number;
///   D184). D182: named as Aurral's is Aurral's; the TV never reads Aurral's copies or jobs, so it never proves one the
///   owner's own (the phone's "can't tell" answer, which keeps it Aurral's).
/// - **Discover** (D189, D366's default "In Discover"; the TV has no placement setting): the signed-in user's own flows
///   and Aurral playlists. Each item's playlist is the one `DiscoverIdentity` claims for it (D202: the owner's prefix,
///   then a name no other item carries; never a name two users' items share). An item no playlist is known to be is a
///   tile of its own that says it isn't ready (D271), unless an unclaimed playlist with songs carries one of its names
///   (D272: that playlist may be it, so the item gets no tile of its own; nobody's playlist is never shown).
/// - Another user's items never show (no "Show everyone's flows" on the TV) and their playlists never enter Playlists.
public struct TVDiscoverSplit: Sendable, Equatable {
    /// The user's Discover, A–Z (flows and playlists mixed: one grid).
    public private(set) var items: [TVDiscoverItem] = []
    /// Every Navidrome playlist that is Aurral's: Playlists leaves these out while Aurral is signed in.
    public private(set) var aurralPlaylistIds: Set<String> = []

    /// Nothing told apart (Aurral signed out, or not read yet and nothing saved): Playlists is unchanged.
    public static let none = TVDiscoverSplit()

    init() {}

    /// D185: before Aurral answers (launch, Aurral down), the ids the last read found keep them out of Playlists.
    public init(savedAurralPlaylistIds: Set<String>) {
        aurralPlaylistIds = savedAurralPlaylistIds
    }

    /// `status`: Aurral's `/api/playlists/status`, already scoped to the signed-in user (`AurralStatus.scoped(to:)`,
    /// which `AurralClient.status()` does: no user, no items). `playlists`: every Navidrome playlist the account sees.
    public init(status: AurralStatus, playlists: [Playlist]) {
        var seen = Set<String>()
        let mine: [(flow: AurralFlow, kind: TVDiscoverItem.Kind)] =
            (status.flows.map { ($0, .flow) } + status.sharedPlaylists.map { ($0, .playlist) })
            .filter { !$0.0.id.isEmpty && seen.insert($0.0.id).inserted }
        let others = status.othersPlaylists.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
        let every = mine.map(\.flow) + others
        // D181, D184: named as anyone's item (in the playlists' order; a blank name matches nothing).
        let named = DiscoverRules.flowPlaylists(flows: every, playlists: playlists).map(\.playlist)
        aurralPlaylistIds = Set(named.map(\.id))
        // D202: one item, one playlist, by evidence the TV has (no songs, jobs or saved claims: steps 1 and 4).
        let claims = DiscoverIdentity.resolve(aurralItems: every, playlists: named, jobs: [], saved: [:], entries: [:]).claims
        let byId = Dictionary(named.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let claimed = Set(claims.values)
        // D272: an unclaimed playlist with songs may be any item whose name it carries: those items get no tile.
        let index = DiscoverRules.SameNameIndex(items: every)
        let withheld = Set(named.filter { !claimed.contains($0.id) && $0.songCount > 0 }
            .flatMap { index.itemIds(named: $0.name) })
        items = mine.compactMap { flow, kind in
            if let id = claims[flow.id], let playlist = byId[id] {
                return TVDiscoverItem(id: flow.id, name: flow.name, kind: kind, playlist: playlist)
            }
            guard !withheld.contains(flow.id) else { return nil }
            return TVDiscoverItem(id: flow.id, name: flow.name, kind: kind, playlist: nil,
                                  progress: status.progress(flowId: flow.id))
        }
        .sorted { a, b in
            let order = a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id < b.id : order == .orderedAscending
        }
    }

    /// Playlists without Aurral's (the phone's rule, D185, D189).
    public func playlistsShown(_ playlists: [Playlist]) -> [Playlist] {
        aurralPlaylistIds.isEmpty ? playlists : playlists.filter { !aurralPlaylistIds.contains($0.id) }
    }
}
