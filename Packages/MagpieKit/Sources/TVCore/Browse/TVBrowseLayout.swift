import Foundation
import MagpieCore

/// Round 32 T2 (owner, 2026-12-06): a Home shelf on the TV (plan §5.4, PD14; D465). Only shelves the music server
/// fills: no discovery (Your flows, Recommended, Trending, Made for you…) and no Recently downloaded (PD12). New finds
/// is the TV's own (the Finds library's songs, PD16).
public enum TVHomeShelf: String, CaseIterable, Hashable, Sendable {
    case recentlyPlayed, recentlyAdded, newFinds, mostPlayed, favourites, randomAlbums, playlists, genres

    public var title: String {
        switch self {
        case .recentlyPlayed: "Recently played"
        case .recentlyAdded: "Recently added"
        case .newFinds: "New finds"
        case .mostPlayed: "Most played"
        case .favourites: "Favourites"
        case .randomAlbums: "Random albums"
        case .playlists: "Playlists"
        case .genres: "Genres"
        }
    }

    /// The phone's Home section it mirrors (Jump back in reads as the server's recently played albums); nil for New
    /// finds, which the phone shows in Library.
    public var homeSection: HomeSection? {
        switch self {
        case .recentlyPlayed: .jumpBackIn
        case .recentlyAdded: .recentlyAdded
        case .newFinds: nil
        case .mostPlayed: .mostPlayed
        case .favourites: .favourites
        case .randomAlbums: .randomAlbums
        case .playlists: .playlists
        case .genres: .genres
        }
    }

    init?(_ section: HomeSection) {
        guard let shelf = Self.allCases.first(where: { $0.homeSection == section }) else { return nil }
        self = shelf
    }
}

/// Round 32 T2 (owner, 2026-12-06): what the TV takes from the phone's settings for browsing (plan §5.4–§5.6; D465,
/// D466, D467). Each part is nil until a transfer gives it (Round 32 T4 feeds it from C1's snapshot); nil means the
/// phone's default. One value, so a settings copy changes Home, Library and Playlists together.
public struct TVBrowseLayout: Equatable, Sendable {
    /// The phone's Home layout (order and switches).
    public var home: OrderedVisibility<HomeSection>?
    /// The phone's Library layout (only its order counts on the TV: every one of the six rows stays reachable).
    public var library: OrderedVisibility<LibraryRow>?
    /// Playlists' All / Yours.
    public var playlistShow: TVPlaylistShow
    /// The phone's genre groups (nil: the built-in grouping).
    public var genres: GenrePreferences?

    public init(home: OrderedVisibility<HomeSection>? = nil, library: OrderedVisibility<LibraryRow>? = nil,
                playlistShow: TVPlaylistShow = .all, genres: GenrePreferences? = nil) {
        self.home = home; self.library = library; self.playlistShow = playlistShow; self.genres = genres
    }

    /// Home's shelves, in the layout's order with its switches, filtered to the server's shelves. New finds follows
    /// Recently added (at the top when Recently added is off), only with a Finds library.
    public func homeShelves(hasFinds: Bool) -> [TVHomeShelf] {
        let layout = home ?? HomeSection.defaultHome
        var seen = Set<TVHomeShelf>()
        var shelves = layout.visibleItems.compactMap(TVHomeShelf.init).filter { seen.insert($0).inserted }
        if hasFinds {
            let at = shelves.firstIndex(of: .recentlyAdded).map { $0 + 1 } ?? 0
            shelves.insert(.newFinds, at: at)
        }
        return shelves
    }

    /// The six rows Library can hold on the TV (Playlists has its own tab), in the phone's default order.
    public static let tvLibraryRows: [LibraryRow] = [.artists, .albums, .songs, .genres, .favourites, .finds]

    /// Library's rows: the six, in the layout's order (the ones it lacks follow in the default order); Finds only
    /// with a Finds library (D470).
    public func libraryRows(hasFinds: Bool) -> [LibraryRow] {
        var seen = Set<LibraryRow>()
        let ordered = (library?.entries.map(\.item) ?? []).filter { Self.tvLibraryRows.contains($0) }
            + Self.tvLibraryRows
        return ordered.filter { seen.insert($0).inserted && ($0 != .finds || hasFinds) }
    }
}
