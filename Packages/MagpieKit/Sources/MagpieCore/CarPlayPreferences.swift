import Foundation

// Round 13 items 10 and 11: Settings › CarPlay. The car's third tab (it replaced Finds) and the car's own Home, which is
// separate from the phone's and follows it until it is changed.

/// The car's third tab, between Library and Search.
public enum CarPlayTab: String, CaseIterable, Codable, Hashable, Sendable {
    case playlists, artists, albums, songs, genres, favourites, discover, downloads

    public var title: String {
        switch self {
        case .playlists: "Playlists"
        case .artists: "Artists"
        case .albums: "Albums"
        case .songs: "Songs"
        case .genres: "Genres"
        case .favourites: "Favourites"
        case .discover: "Discover"
        case .downloads: "Downloads"
        }
    }

    /// The tab's symbol (the phone's Library row symbol, filled where SF Symbols has one).
    public var symbol: String {
        switch self {
        case .playlists: "music.note.list"
        case .artists: "music.mic"
        case .albums: "square.stack.fill"
        case .songs: "music.note"
        case .genres: "guitars.fill"
        case .favourites: "heart.fill"
        case .discover: "binoculars.fill"
        case .downloads: "arrow.down.circle.fill"
        }
    }

    /// What Settings › CarPlay offers: Discover only while Aurral is set up.
    public static func choices(discoverSetUp: Bool) -> [CarPlayTab] {
        allCases.filter { $0 != .discover || discoverSetUp }
    }
}

/// One shelf the car's Home may show: the plan's nine, then Genres (as the car showed it before round 13).
public enum CarPlayHomeShelf: String, CaseIterable, Codable, Hashable, Sendable {
    case discover, playlists, recentlyAdded, downloaded, mostPlayed, jumpBackIn, favourites, randomAlbums, madeForYou
    /// Review (Z3): the car showed a Genres shelf before round 13; it stays an option.
    case genres

    /// The phone's Home section it reads (same raw value).
    public var section: HomeSection {
        switch self {
        case .discover: .discover
        case .playlists: .playlists
        case .recentlyAdded: .recentlyAdded
        case .downloaded: .downloaded
        case .mostPlayed: .mostPlayed
        case .jumpBackIn: .jumpBackIn
        case .favourites: .favourites
        case .randomAlbums: .randomAlbums
        case .madeForYou: .madeForYou
        case .genres: .genres
        }
    }

    /// The car keeps "Discover" (round 14 changes only the phone's Home, which calls it "Your flows").
    public var title: String { self == .discover ? "Discover" : section.title }

    init?(_ section: HomeSection) { self.init(rawValue: section.rawValue) }
}

public struct CarPlayPreferences: PreferenceArea {
    public static let key = "magpie.prefs.carplay"
    public static let defaultValue = CarPlayPreferences(thirdTab: .playlists, home: nil)
    /// Round 32 C1 fix round 1 (H1): the car's own Home is left out of the default's encoding (nil), so it is named here.
    public static let optionalKeys: Set<String> = ["home"]
    /// The phone's default Home before round 14, which the car keeps following while the phone's is the default.
    static let build13Phone = OrderedVisibility(HomeSection.build13Order.map {
        .init(item: $0, visible: HomeSection.build13Visible.contains($0))
    })
    /// A phone layout's entries for the car's ten shelves, in order.
    static func carShelves(of phone: OrderedVisibility<HomeSection>) -> [OrderedVisibility<HomeSection>.Entry] {
        phone.entries.filter { CarPlayHomeShelf($0.item) != nil }
    }
    /// Shelves missing from a saved list come back hidden.
    static let hiddenShelves = OrderedVisibility(CarPlayHomeShelf.allCases.map { .init(item: $0, visible: false) })

    public var thirdTab: CarPlayTab
    /// The car's own Home; nil while it follows the phone's.
    public var home: OrderedVisibility<CarPlayHomeShelf>?
    /// Round 27 H (owner, 2026-11-14): "a switch in the settings to show aurral playlists/flows and playlists combined"
    /// (D300). On, the car's Playlists list holds the flows Discover shows too, A to Z, and Library › Discover hides;
    /// off (the default) as before (D185, D188).
    public var flowsWithPlaylists: Bool

    public init(thirdTab: CarPlayTab, home: OrderedVisibility<CarPlayHomeShelf>?, flowsWithPlaylists: Bool = false) {
        self.thirdTab = thirdTab
        self.home = home
        self.flowsWithPlaylists = flowsWithPlaylists
    }

    public func normalised() -> CarPlayPreferences {
        CarPlayPreferences(thirdTab: thirdTab, home: home?.normalised(against: Self.hiddenShelves),
                           flowsWithPlaylists: flowsWithPlaylists)
    }

    /// The tab shown: a saved Discover shows Playlists while Aurral isn't set up.
    public func tab(discoverSetUp: Bool) -> CarPlayTab {
        thirdTab == .discover && !discoverSetUp ? .playlists : thirdTab
    }

    /// Round 14 fix round 1 (I1, D109): the car's own list, taken from the phone's layout as saved before round 14,
    /// when that layout is about to be migrated (D106 may reorder it) and the car still follows the phone. nil when
    /// there is nothing to keep: no saved layout, a layout that needs no migration, or a car with its own list. The
    /// app saves the result once, so the car's Home stays as it was.
    public func keepingRound13Home(storedLayout: Data?) -> CarPlayPreferences? {
        guard home == nil, let stored = LayoutPreferences.storedHome(storedLayout),
              HomeSection.defaultOrder.contains(where: { section in !stored.entries.contains { $0.item == section } })
        else { return nil }
        var kept = self
        kept.home = homeList(following: stored)
        return kept
    }

    /// The car's Home list: its own, else a copy of the phone's order and switches (without Genres).
    public func homeList(following phone: OrderedVisibility<HomeSection>) -> OrderedVisibility<CarPlayHomeShelf> {
        if let home { return home }
        // Round 14 (plan decision 10, D109): the car's Home doesn't change this round. While the phone's car shelves (their
        // order and switches; the phone-only sections don't count) are as in the new Spotify-style default, the car
        // follows the default it had (build 13's order and switches).
        let phone = Self.carShelves(of: phone) == Self.carShelves(of: HomeSection.defaultHome) ? Self.build13Phone : phone
        let copied = phone.entries.compactMap { entry in
            CarPlayHomeShelf(entry.item).map { OrderedVisibility<CarPlayHomeShelf>.Entry(item: $0, visible: entry.visible) }
        }
        return OrderedVisibility(copied).normalised(against: Self.hiddenShelves)
    }

    /// The sections the car's Home shows, in order: as the phone's rule (`visibleHomeSections`), over the car's list.
    /// Round 28 O4 (owner, 2026-11-15; D347, amends Task 23's "offline, Downloaded"): offline, the shelves the phone
    /// can fill from what's on it, in the car's order: Downloaded (always, as before), and Discover (the flows on the
    /// phone, with Aurral set up) and Playlists as the owner switched them (fix round 1, design M5). An empty one isn't
    /// shown.
    public func visibleHomeSections(phone: LayoutPreferences, offline: Bool, hasListenBrainzToken: Bool,
                                    discoverSetUp: Bool) -> [HomeSection] {
        if offline {
            let onPhone: Set<CarPlayHomeShelf> = discoverSetUp ? [.discover, .playlists] : [.playlists]
            let entries = homeList(following: phone.home).entries
            let shown: [CarPlayHomeShelf] = entries.filter { $0.item == .downloaded || ($0.visible && onPhone.contains($0.item)) }
                .map(\.item)
            return shown.map(\.section)
        }
        // Round 47 C2 (Q3; D740, amends D69): Jump back in first while it is switched on.
        return homeList(following: phone.home).jumpBackInFirst.visibleItems.map(\.section)
            .filter { ($0 != .madeForYou || hasListenBrainzToken) && ($0 != .discover || discoverSetUp) }
    }
}

extension OrderedVisibility where Item == CarPlayHomeShelf {
    /// Round 47 C2 (owner item 4, Q3; D740): the car's list with Jump back in first, its switch kept; the others in
    /// their order. What the car's Home and Settings › CarPlay › Home use.
    public var jumpBackInFirst: OrderedVisibility<CarPlayHomeShelf> {
        OrderedVisibility(entries.filter { $0.item == .jumpBackIn } + entries.filter { $0.item != .jumpBackIn })
    }
}
