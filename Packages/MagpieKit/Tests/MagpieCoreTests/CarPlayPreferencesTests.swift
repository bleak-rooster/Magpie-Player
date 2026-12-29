import Foundation
import Testing
@testable import MagpieCore

/// Round 13 items 10 and 11: Settings › CarPlay. The car's third tab (Finds is gone) and the car's own Home, which
/// follows the phone's Home until it is changed.
@Suite struct CarPlayPreferencesTests {
    @Test func defaultsArePlaylistsAndThePhonesHome() {
        let car = Preferences.standard.carPlay
        #expect(car.thirdTab == .playlists)
        #expect(car.home == nil, "follows the phone's Home until changed")
        #expect(CarPlayTab.allCases == [.playlists, .artists, .albums, .songs, .genres, .favourites, .discover, .downloads])
        #expect(CarPlayTab.allCases.map(\.title) == ["Playlists", "Artists", "Albums", "Songs", "Genres", "Favourites",
                                                     "Discover", "Downloads"])
    }

    /// The plan's nine shelves, in its order, and (review) Genres as the car showed it before: an optional tenth.
    @Test func theCarsHomeOffersTenShelves() {
        #expect(CarPlayHomeShelf.allCases.map(\.title) == ["Discover", "Playlists", "Recently added", "Recently downloaded",
                                                           "Most played", "Jump back in", "Favourites", "Random albums",
                                                           "Made for you", "Genres"])
        #expect(CarPlayHomeShelf.allCases.map(\.section) == [.discover, .playlists, .recentlyAdded, .downloaded, .mostPlayed,
                                                             .jumpBackIn, .favourites, .randomAlbums, .madeForYou, .genres])
    }

    /// Round 14 (D109): the car's Home doesn't change this round: while the phone's Home is the new default, the car
    /// follows build 13's default, and the provided sections never reach it.
    @Test func theCarKeepsItsHomeThisRound() {
        let car = CarPlayPreferences.defaultValue
        let list = car.homeList(following: LayoutPreferences.defaultValue.home)
        #expect(list.entries.map(\.item) == [.jumpBackIn, .madeForYou, .recentlyAdded, .mostPlayed, .favourites,
                                             .randomAlbums, .playlists, .genres, .downloaded, .discover])
        #expect(car.visibleHomeSections(phone: .defaultValue, offline: false, hasListenBrainzToken: true, discoverSetUp: true)
                == [.jumpBackIn, .madeForYou, .recentlyAdded, .mostPlayed, .discover])
        #expect(CarPlayHomeShelf.allCases.allSatisfy { !$0.section.isProvided && !$0.section.isChrome })
    }

    static let build13Car: [CarPlayHomeShelf] = [.jumpBackIn, .madeForYou, .recentlyAdded, .mostPlayed, .favourites,
                                                 .randomAlbums, .playlists, .genres, .downloaded, .discover]

    /// Fix round 1 (I1): a phone-only change (the greeting, the chips, the quick grid, a provided section) never moves
    /// the car: only the car's own ten shelves are compared with the default.
    @Test func phoneOnlyChangesLeaveTheCarAlone() {
        var phone = LayoutPreferences.defaultValue
        phone.home.set(.greeting, visible: false, keepingOneOf: [])
        phone.home.set(.trending, visible: false, keepingOneOf: [])
        phone.home.moveDown(.filterChips)
        let car = CarPlayPreferences.defaultValue
        #expect(car.homeList(following: phone.home).entries.map(\.item) == Self.build13Car)
        #expect(car.visibleHomeSections(phone: phone, offline: false, hasListenBrainzToken: true, discoverSetUp: true)
                == [.jumpBackIn, .madeForYou, .recentlyAdded, .mostPlayed, .discover])
    }

    /// Fix round 1 (I1): a build-13 layout migrated to the new order (switches changed, D106) leaves the car on its
    /// build-13 list: the car's list is kept from the layout as it was saved, before the migration.
    @Test func aMigratedPhoneLayoutKeepsTheCarsList() throws {
        let on: Set<HomeSection> = [.madeForYou, .recentlyAdded, .favourites, .discover]   // Jump back in off, Favourites on
        let old: [HomeSection] = [.jumpBackIn, .madeForYou, .recentlyAdded, .mostPlayed, .favourites, .randomAlbums,
                                  .playlists, .genres, .downloaded, .discover]
        let json = #"{"version":1,"home":["# + old.map { #"{"id":"\#($0.rawValue)","visible":\#(on.contains($0))}"# }
            .joined(separator: ",") + "]}"
        let stored = Data(json.utf8)
        let phone = LayoutPreferences.decode(stored)
        #expect(phone.home.entries.first?.item == .greeting, "the phone takes the new order (D106)")
        let car = try #require(CarPlayPreferences.defaultValue.keepingRound13Home(storedLayout: stored))
        #expect(car.home?.entries.map(\.item) == Self.build13Car)
        #expect(car.visibleHomeSections(phone: phone, offline: false, hasListenBrainzToken: true, discoverSetUp: true)
                == [.madeForYou, .recentlyAdded, .favourites, .discover], "the owner's build-13 switches, in build 13's order")
        // Nothing to keep: no saved layout, a round-14 layout, or a car with its own list.
        #expect(CarPlayPreferences.defaultValue.keepingRound13Home(storedLayout: nil) == nil)
        #expect(CarPlayPreferences.defaultValue.keepingRound13Home(storedLayout: LayoutPreferences.defaultValue.encoded()) == nil)
        #expect(car.keepingRound13Home(storedLayout: stored) == nil)
    }

    /// The default copies the phone's layout: its order and switches, Genres included.
    @Test func followingThePhoneCopiesItsOrderAndSwitches() {
        var phone = LayoutPreferences.defaultValue
        // Round 14: the phone's default is the Spotify-style order; the car takes only its ten shelves from it.
        phone.home.moveUp(.mostPlayed)   // … recentlyAdded, mostPlayed, favourites …
        phone.home.set(.genres, visible: false, keepingOneOf: [])
        phone.home.set(.randomAlbums, visible: true, keepingOneOf: [])
        let car = CarPlayPreferences.defaultValue
        let list = car.homeList(following: phone.home)
        #expect(list.entries.map(\.item) == [.discover, .jumpBackIn, .recentlyAdded, .mostPlayed, .favourites,
                                             .downloaded, .randomAlbums, .madeForYou, .playlists, .genres])
        #expect(car.visibleHomeSections(phone: phone, offline: false, hasListenBrainzToken: true, discoverSetUp: true)
                == [.jumpBackIn, .discover, .recentlyAdded, .mostPlayed, .favourites, .randomAlbums, .madeForYou, .playlists],
                "round 47 C2 (D740): Jump back in first while it's on")
    }

    /// Once changed, the car keeps its own list: the phone's changes don't move it.
    @Test func aChangedHomeIsTheCarsOwn() {
        var car = CarPlayPreferences.defaultValue
        var list = car.homeList(following: LayoutPreferences.defaultValue.home)
        list.moveUp(.playlists)
        list.set(.playlists, visible: true, keepingOneOf: [])
        list.set(.jumpBackIn, visible: false, keepingOneOf: [])
        car.home = list
        var phone = LayoutPreferences.defaultValue
        phone.home.set(.randomAlbums, visible: true, keepingOneOf: [])
        let shown = car.visibleHomeSections(phone: phone, offline: false, hasListenBrainzToken: false, discoverSetUp: false)
        #expect(shown == [.recentlyAdded, .mostPlayed, .playlists], "no token: no Made for you; no Aurral: no Discover")
        #expect(!shown.contains(.randomAlbums))
        // Round 28 O4 (D347): offline, the shelves the phone fills from what's on it, in the car's order.
        // Fix round 1 (design M5): only the shelves switched on, Downloaded always.
        let entries = car.homeList(following: phone.home).entries
        let order = entries.filter { $0.visible || $0.item == .downloaded }.map(\.item.section)
        #expect(car.visibleHomeSections(phone: phone, offline: true, hasListenBrainzToken: true, discoverSetUp: true)
                == order.filter { [.downloaded, .discover, .playlists].contains($0) },
                "offline the car shows what's on the phone, as the phone does")
    }

    @Test func savedAndReadBack() throws {
        var car = CarPlayPreferences.defaultValue
        car.thirdTab = .artists
        var list = car.homeList(following: LayoutPreferences.defaultValue.home)
        list.moveDown(.discover)
        car.home = list
        let data = try #require(car.encoded())
        #expect(CarPlayPreferences.decode(data) == car)
        #expect(CarPlayPreferences.decode(Data(#"{"thirdTab":"finds"}"#.utf8)) == .defaultValue, "an unknown tab: the default")
        let partial = CarPlayPreferences.decode(Data(#"{"home":[{"id":"playlists","visible":true},{"id":"nope","visible":true}]}"#.utf8))
        #expect(partial.home?.entries.first == .init(item: .playlists, visible: true))
        #expect(partial.home?.entries.count == CarPlayHomeShelf.allCases.count, "an unknown shelf is dropped; missing shelves come back, hidden")
        #expect(partial.home?.entries.dropFirst().allSatisfy { !$0.visible } == true)
    }

    /// Round 47 C2 (owner item 4, Q3; D740): Jump back in always comes first on the car's Home while it is switched on,
    /// whatever its place in the car's list or the phone's; the rest keep their order. Switched off, it isn't there;
    /// offline it never is (D347). Settings shows it first too (`jumpBackInFirst`).
    @Test func jumpBackInAlwaysFirstWhenOn() {
        var car = CarPlayPreferences.defaultValue
        var list = car.homeList(following: LayoutPreferences.defaultValue.home)
        list.moveDown(.jumpBackIn)
        list.moveDown(.jumpBackIn)
        list.moveDown(.jumpBackIn)
        car.home = list
        #expect(car.home?.entries.first?.item != .jumpBackIn)
        #expect(car.visibleHomeSections(phone: .defaultValue, offline: false, hasListenBrainzToken: true, discoverSetUp: true)
                == [.jumpBackIn, .madeForYou, .recentlyAdded, .mostPlayed, .discover])
        #expect(list.jumpBackInFirst.entries.map(\.item) == [.jumpBackIn] + list.entries.map(\.item).filter { $0 != .jumpBackIn })
        #expect(list.jumpBackInFirst.jumpBackInFirst == list.jumpBackInFirst)
        // Following the phone, with the phone's Jump back in further down.
        var phone = LayoutPreferences.defaultValue
        phone.home.moveDown(.jumpBackIn)
        phone.home.moveDown(.jumpBackIn)
        phone.home.moveDown(.jumpBackIn)
        let following = CarPlayPreferences.defaultValue
        #expect(following.visibleHomeSections(phone: phone, offline: false, hasListenBrainzToken: true, discoverSetUp: true)
                    .first == .jumpBackIn)
        // Off: not there.
        list.set(.jumpBackIn, visible: false, keepingOneOf: [])
        car.home = list
        #expect(!car.visibleHomeSections(phone: .defaultValue, offline: false, hasListenBrainzToken: true, discoverSetUp: true)
                    .contains(.jumpBackIn))
        // Offline: not there either.
        list.set(.jumpBackIn, visible: true, keepingOneOf: [])
        car.home = list
        #expect(!car.visibleHomeSections(phone: .defaultValue, offline: true, hasListenBrainzToken: true, discoverSetUp: true)
                    .contains(.jumpBackIn))
    }

    /// Discover is a choice only while Aurral is set up; a saved Discover without it shows Playlists.
    @Test func discoverFallsBackToPlaylistsWithoutAurral() {
        var car = CarPlayPreferences.defaultValue
        car.thirdTab = .discover
        #expect(car.tab(discoverSetUp: true) == .discover)
        #expect(car.tab(discoverSetUp: false) == .playlists)
        #expect(CarPlayTab.choices(discoverSetUp: false) == [.playlists, .artists, .albums, .songs, .genres, .favourites,
                                                             .downloads])
        #expect(CarPlayTab.choices(discoverSetUp: true).contains(.discover))
    }
}
