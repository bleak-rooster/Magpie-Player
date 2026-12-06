import Foundation
import MagpieCore
import Testing
@testable import TVCore

/// Round 32 T4 (owner, 2026-12-06): "Use settings from your iPhone" on the TV (PD13, PD20, plan §5.3, §7.2; D481).
/// The snapshot's values are built by hand (C1's `SettingsSnapshot` maps onto `TVSnapshotValues` one field each).

private func freshDefaults() -> UserDefaults {
    let name = "tv-mapping-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

private let scope = TVAccountScope.scope(base: URL(string: "https://music.example")!, username: "jordan", source: .navidrome)

@Suite struct TVSettingsMappingTests {
    /// PD13: the TV's one Streaming quality becomes the phone's Wi-Fi quality, never its mobile-data quality.
    @Test func wifiQualityBecomesStreamingQuality() {
        var playback = PlaybackPreferences.defaultValue
        playback.wifi = .aacHigh
        playback.cellular = .mp3Low
        let mapped = TVSettingsMapping.map(TVSnapshotValues(playback: playback), accountScope: scope)
        #expect(mapped.streamingQuality == .aacHigh)

        let defaults = freshDefaults()
        TVSettingsMapping.apply(mapped, to: defaults, accountScope: scope)
        #expect(defaults.string(forKey: TVSettingsKeys.streamingQuality) == StreamQuality.aacHigh.rawValue)
    }

    /// Only the TV's Home shelves (server shelves, plan §5.4) and Library rows (six, §5.6) are kept, in the phone's
    /// order and visibility; nothing the TV can't show (Made for you, Your flows, Downloads, Requests, discovery) and
    /// nothing a TV doesn't have (mobile data, CarPlay, downloads, Automix, lyrics, Lidarr's choices) is applied.
    @Test func keepsOnlyTVSectionsAndRows() throws {
        let home = OrderedVisibility<HomeSection>([
            .init(item: .madeForYou, visible: true), .init(item: .mostPlayed, visible: true),
            .init(item: .discover, visible: true), .init(item: .recentlyAdded, visible: false),
            .init(item: .trending, visible: true), .init(item: .jumpBackIn, visible: true),
            .init(item: .downloaded, visible: true), .init(item: .quickAccess, visible: true),
            .init(item: .playlists, visible: true),
        ])
        let library = OrderedVisibility<LibraryRow>([
            .init(item: .downloads, visible: true), .init(item: .songs, visible: true),
            .init(item: .requests, visible: true), .init(item: .finds, visible: true),
            .init(item: .artists, visible: false), .init(item: .playlists, visible: true),
            .init(item: .trending, visible: true), .init(item: .albums, visible: true),
        ])
        var layout = LayoutPreferences.defaultValue
        layout.home = home
        layout.library = library
        layout.albumArtistsOnly = false
        let mapped = TVSettingsMapping.map(TVSnapshotValues(layout: layout), accountScope: scope)

        #expect(mapped.home.map(\.item).allSatisfy(TVSettingsMapping.homeSections.contains))
        #expect(mapped.library.map(\.item).allSatisfy(TVSettingsMapping.libraryRows.contains))
        // The phone's order for what it listed, then the TV's other shelves and rows in the TV's default order.
        #expect(mapped.home.map(\.item).prefix(4) == [.mostPlayed, .recentlyAdded, .jumpBackIn, .playlists])
        #expect(mapped.home.first { $0.item == .recentlyAdded }?.visible == false)
        #expect(Set(mapped.home.map(\.item)) == TVSettingsMapping.homeSections)
        #expect(mapped.library.map(\.item).prefix(4) == [.songs, .finds, .artists, .albums])
        #expect(mapped.library.first { $0.item == .artists }?.visible == false)
        #expect(Set(mapped.library.map(\.item)) == TVSettingsMapping.libraryRows)
        #expect(TVSettingsMapping.libraryRows.count == 6)
        #expect(mapped.albumArtistsOnly == false)

        // Applied: only the TV's own keys; never the phone's keys for things a TV doesn't have.
        let defaults = freshDefaults()
        TVSettingsMapping.apply(mapped, to: defaults, accountScope: scope)
        let written = Set(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("magpie") || $0.hasPrefix("Magpie") })
        #expect(written.isSubset(of: TVSettingsKeys.all(accountScope: scope)))
        #expect(defaults.object(forKey: PlaybackPreferences.key) == nil)
        #expect(defaults.object(forKey: LayoutPreferences.key) == nil)
        let stored = try #require(TVLayout.read(defaults))
        #expect(stored.home == mapped.home)
        #expect(stored.library == mapped.library)
    }

    /// PD20: the account's choices (Playlists All or Yours, the main and Finds libraries) apply only when the TV is
    /// signed in to the same account; another account's leave the TV's own as they are. A Finds library the TV already
    /// knows is never replaced (D29: a find could be counted otherwise).
    @Test func accountChoicesOnlyOnSameAccount() {
        let defaults = freshDefaults()
        let account = TVAccountValues(matches: { $0 == scope }, playlistShow: "yours", mainLibrary: 1, findsLibrary: 7)
        let values = TVSnapshotValues(account: account)

        let other = TVAccountScope.scope(base: URL(string: "https://music.example")!, username: "sam", source: .navidrome)
        let elsewhere = TVSettingsMapping.map(values, accountScope: other)
        #expect(elsewhere.account == nil)
        TVSettingsMapping.apply(elsewhere, to: defaults, accountScope: other)
        #expect(TVLibraryRoles(defaults: defaults, accountScope: other).findsLibrary == nil)
        #expect(defaults.object(forKey: TVSettingsKeys.playlistShow(other)) == nil)

        let signedOut = TVSettingsMapping.map(values, accountScope: nil)
        #expect(signedOut.account == nil)

        let same = TVSettingsMapping.map(values, accountScope: scope)
        #expect(same.account == TVAccountSettings(playlistShowYours: true, mainLibrary: 1, findsLibrary: 7))
        TVSettingsMapping.apply(same, to: defaults, accountScope: scope)
        let roles = TVLibraryRoles(defaults: defaults, accountScope: scope)
        #expect(roles.findsLibrary == 7)
        #expect(roles.role(of: 1) == .main)
        #expect(defaults.bool(forKey: TVSettingsKeys.playlistShow(scope)))

        // The TV's own Finds choice stays.
        let chosen = freshDefaults()
        var chosenRoles = TVLibraryRoles(defaults: chosen, accountScope: scope)
        chosenRoles.set(.finds, for: 3)
        TVSettingsMapping.apply(same, to: chosen, accountScope: scope)
        #expect(TVLibraryRoles(defaults: chosen, accountScope: scope).findsLibrary == 3)
    }

    /// Count plays follows the phone's Count plays and its "through Navidrome" choice (the only way a TV counts, PD17);
    /// the rule comes too.
    @Test func countPlaysFollowsThePhonesNavidromeChoice() {
        var scrobbling = ScrobblePreferences.defaultValue
        scrobbling.rule = ScrobbleRule(percent: 70, minutes: nil)
        #expect(TVSettingsMapping.map(TVSnapshotValues(scrobbling: scrobbling), accountScope: scope).countPlays == true)
        #expect(TVSettingsMapping.map(TVSnapshotValues(scrobbling: scrobbling), accountScope: scope).scrobbleRule
            == ScrobbleRule(percent: 70, minutes: nil))
        #expect(TVSettingsMapping.map(TVSnapshotValues(scrobbling: scrobbling, countPlays: false), accountScope: scope)
            .countPlays == false)
        scrobbling.viaNavidrome = false
        #expect(TVSettingsMapping.map(TVSnapshotValues(scrobbling: scrobbling), accountScope: scope).countPlays == false)
    }

    /// The TV's account scope is the phone's (`AppModel.libraryScope`): sha256("<first address, lower-case, no
    /// trailing slash>|<username>"), first 12 bytes in hex; Aurral's library adds "aurral-library|" to the username.
    @Test func accountScopeIsThePhones() {
        // printf 'https://music.example|jordan' | shasum -a 256 (first 24 hex digits)
        #expect(scope == "26c7e64d5f9fb2b890f2ca18")
        let trailing = TVAccountScope.scope(base: URL(string: "https://Music.Example/")!, username: "jordan", source: .navidrome)
        #expect(trailing == scope)
        let aurral = TVAccountScope.scope(base: URL(string: "https://music.example")!, username: "Jordan", source: .aurral)
        #expect(aurral == "c3cab3404d48a4e2e450c18c")
    }
}
