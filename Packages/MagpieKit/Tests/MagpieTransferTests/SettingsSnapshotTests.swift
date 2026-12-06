import Foundation
import MagpieCore
import MagpieTestSupport
import Testing
@testable import MagpieTransfer

/// Round 32 C1 (owner, 2026-12-06): "if you have signed up on iphone then you should be able to transfer the settings
/// via icloud. Nothing else there." The snapshot's exact contents (plan §7.2), its bounds and version (§7.1), and that it
/// never carries a secret, address or username (§7.3, PD19) (D429–D431).
@Suite struct SettingsSnapshotTests {
    static func freshDefaults() -> UserDefaults {
        let name = "settings-snapshot-tests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    /// A snapshot with every field set away from its default.
    static func full(account: Bool = true) -> SettingsSnapshot {
        var layout = LayoutPreferences.defaultValue
        layout.showsRecentlyAdded = false
        layout.albumArtistsOnly = false
        layout.becauseYouLikeRows = 1
        layout.albumCovers = .small
        layout.homeFlowsOrder = .alphabetical
        var playback = PlaybackPreferences.defaultValue
        playback.wifi = .aacHigh
        playback.cellular = .opusLow
        playback.askBeforeReplacingQueue = true
        var genres = GenrePreferences.defaultValue
        genres.mode = .all
        genres.customGroups = ["g1"]
        genres.groupNames = ["g1": "Late night"]
        genres.customMembers = ["g1": ["ambient", "dub"]]
        genres.hidden = ["polka"]
        genres.assignments = ["shoegaze": "rock"]
        var scrobbling = ScrobblePreferences.defaultValue
        scrobbling.viaListenBrainz = true
        scrobbling.rule = ScrobbleRule(percent: 70, minutes: nil)
        var carPlay = CarPlayPreferences.defaultValue
        carPlay.flowsWithPlaylists = true
        return SettingsSnapshot(
            playback: playback, layout: layout, genres: genres.normalised(), scrobbling: scrobbling.normalised(),
            carPlay: carPlay, character: "immersive", accent: "tangerine", countPlays: false, automixLength: 100,
            automixVariety: "adventurous", findLyricsOnline: true, addWithMyDefaults: false,
            whenYouAdd: #"{"follow":true,"quality":"smaller","what":"thisAlbum"}"#, stallLimit: 300,
            account: account ? AccountChoices(key: SnapshotAccountKey(accountScope: "scope-jordan"), playlistShow: "yours",
                                              everyonesFlows: true, aurralPlaylists: "inBoth",
                                              hiddenDiscoverPlaylists: ["pl-1", "pl-2"], mainLibrary: 1,
                                              findsLibrary: 3) : nil)
    }

    static func object(_ data: Data?) throws -> [String: Any] {
        let data = try #require(data)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: - Review focus

    /// §7.2 exactly: the app-wide choices, CarPlay's (applied on iPhones only) and, for the account, the playlist
    /// display choices and the library roles. Nothing else at any depth: no download, offline or connection field.
    @Test func carriesExactlyTheListedSettings() throws {
        let record = SnapshotRecord(at: Date(timeIntervalSince1970: 1_765_000_000), device: .iPhone, body: Self.full())
        let top = try Self.object(record.encoded())
        #expect(Set(top.keys) == ["v", "at", "device", "body"])
        #expect(top["v"] as? Int == 1)
        #expect(top["device"] as? String == "iPhone")
        let body = try #require(top["body"] as? [String: Any])
        #expect(Set(body.keys) == ["playback", "layout", "genres", "scrobbling", "carPlay", "character", "accent",
                                   "countPlays", "automixLength", "automixVariety", "findLyricsOnline",
                                   "addWithMyDefaults", "whenYouAdd", "stallLimit", "account"])
        let account = try #require(body["account"] as? [String: Any])
        #expect(Set(account.keys) == ["key", "playlistShow", "everyonesFlows", "aurralPlaylists",
                                      "hiddenDiscoverPlaylists", "mainLibrary", "findsLibrary", "salt"])
        // Each area carries its own fields, as the app saves them.
        let playback = try #require(body["playback"] as? [String: Any])
        #expect(Set(playback.keys) == ["wifi", "cellular", "replayGain", "sleepTimer", "swipeRight", "swipeLeft",
                                       "askBeforeReplacingQueue"])
        let layout = try #require(body["layout"] as? [String: Any])
        #expect(Set(layout.keys) == ["home", "library", "showsRecentlyAdded", "albumArtistsOnly", "homeStyles",
                                     "becauseYouLikeRows", "chartsCountry", "artistTopSongs", "albumCovers",
                                     "homeFlowsOrder"])
        let scrobbling = try #require(body["scrobbling"] as? [String: Any])
        #expect(Set(scrobbling.keys) == ["viaNavidrome", "viaListenBrainz", "rule"])
        // Never in it (§7.2): downloads and their settings, offline mode, the library source, consent, Allow changes.
        let text = String(decoding: try #require(record.encoded()), as: UTF8.self)
        for never in ["offlineMode", "downloadsLimit", "cacheLimit", "overMobileData", "keepFavourites", "preDownload",
                      "downloadInBackground", "keepScreenOn", "librarySource", "plainHTTPConsent", "enabled",
                      "endpoint", "credentials", "token", "password", "username", "findsRoot", "mapping"] {
            #expect(!text.contains("\"\(never)\""), "\(never) is never in the snapshot")
        }
    }

    /// §7.3: a snapshot captured from a store that also holds a sign-in, a key, a token and consent carries none of
    /// them: no `://`, no `@`, no password, key, token or username.
    @Test func neverCarriesSecretsOrAddresses() throws {
        let defaults = Self.freshDefaults()
        // What the app keeps beside the settings (fakes, in the shapes the app writes them).
        defaults.set(Data(#"{"bases":["https://music.example","http://nas.local:4533"]}"#.utf8), forKey: "navidrome.endpoint")
        defaults.set(Data(#"{"username":"jordan","password":"test-password"}"#.utf8), forKey: "navidrome.credentials")
        defaults.set(Data(#"{"base":"http://nas.local:8686","apiKey":"test-key"}"#.utf8), forKey: "lidarr.connection")
        defaults.set("test-token", forKey: "listenbrainz.token")
        defaults.set(["http://100.64.0.7:4533"], forKey: "magpie.plainHTTPConsent")
        defaults.set(Data(#"{"base":"https://aurral.music.example","username":"jordan"}"#.utf8), forKey: "aurral.connection")
        defaults.set("aurral", forKey: "magpie.librarySource.abc")
        // And every setting in the snapshot, set.
        Self.full(account: false).applyAppWide(to: defaults, includingCarPlay: true)
        let account = AccountChoices(key: SnapshotAccountKey(accountScope: "https://music.example|jordan"),
                                     playlistShow: "all", everyonesFlows: false, aurralPlaylists: "inDiscover",
                                     hiddenDiscoverPlaylists: ["pl-9"], mainLibrary: 2, findsLibrary: 4)
        let snapshot = SettingsSnapshot.capture(from: defaults, account: account)
        let data = try #require(SnapshotRecord(at: Date(), device: .iPad, body: snapshot).encoded())
        let text = String(decoding: data, as: UTF8.self)
        for secret in ["://", "@", "test-password", "test-key", "test-token", "jordan", "music.example", "nas.local",
                       "100.64.0.7", "aurral\""] {
            #expect(!text.contains(secret), "\(secret) leaked into the snapshot")
        }
        #expect(snapshot.countPlays == false && snapshot.character == "immersive")   // the settings did come along
    }

    /// §7.1: a record from a newer Magpie is refused with the plan's words, and still names its device and time.
    @Test func newerVersionRefusedWithCopy() throws {
        var top = try Self.object(SnapshotRecord(at: Date(timeIntervalSince1970: 1_765_000_000),
                                                 device: .iPad, body: Self.full()).encoded())
        top["v"] = 2
        let data = try JSONSerialization.data(withJSONObject: top)
        guard case .newer(let device, let at) = SnapshotRecord.read(data) else {
            Issue.record("a v2 record wasn't refused as newer: \(SnapshotRecord.read(data))")
            return
        }
        #expect(device == .iPad)
        #expect(at == Date(timeIntervalSince1970: 1_765_000_000))
        #expect(SnapshotCopy.newerVersion == "These settings come from a newer Magpie. Update Magpie here first.")
        top["v"] = 1
        #expect(SnapshotRecord.read(try JSONSerialization.data(withJSONObject: top)).record != nil)
    }

    /// ≤ 256 KB per snapshot: a bigger record is refused unread, and one that would encode bigger is never written.
    @Test func oversizeRefused() throws {
        let ok = try #require(SnapshotRecord(at: Date(), device: .iPhone, body: Self.full()).encoded())
        #expect(SnapshotRecord.maxBytes == 256 * 1024)
        var padded = try Self.object(ok)
        padded["padding"] = String(repeating: "x", count: SnapshotRecord.maxBytes)
        let big = try JSONSerialization.data(withJSONObject: padded)
        #expect(big.count > SnapshotRecord.maxBytes)
        #expect(SnapshotRecord.read(big) == .refused(.oversize))
        // Fix round 1 (review M3): a record over the cap is never written (the cap lowered to reach it).
        #expect(SnapshotRecord(at: Date(), device: .iPhone, body: Self.full()).encoded(maxBytes: ok.count - 1) == nil)
        #expect(SnapshotRecord(at: Date(), device: .iPhone, body: Self.full()).encoded(maxBytes: ok.count) != nil)
        // A time that isn't one (not finite, or past any Int64 of milliseconds) writes 0, never traps (review M2).
        for at in [Date(timeIntervalSince1970: .infinity), Date(timeIntervalSince1970: .nan), Date(timeIntervalSince1970: 1e300)] {
            let data = try #require(SnapshotRecord(at: at, device: .iPhone, body: Self.full()).encoded())
            #expect(try Self.object(data)["at"] as? Int == 0)
        }
        // Nesting past the limit is unreadable, never a crash.
        let deep = Data((String(repeating: "[", count: 5_000) + String(repeating: "]", count: 5_000)).utf8)
        #expect(SnapshotRecord.read(deep) == .refused(.unreadable))
    }

    // MARK: - Codec

    @Test func roundTripsEveryField() throws {
        let record = SnapshotRecord(at: Date(timeIntervalSince1970: 1_765_000_123.456), device: .iPad, body: Self.full())
        let data = try #require(record.encoded())
        let back = try #require(SnapshotRecord.read(data).record)
        #expect(back.body == record.body)
        #expect(back.device == .iPad)
        #expect(abs(back.at.timeIntervalSince(record.at)) < 0.001)   // milliseconds
    }

    /// Unknown fields are ignored; a bad field is dropped on its own; text past its bound is dropped.
    @Test func partlyBadBodyKeepsTheRest() throws {
        let record = SnapshotRecord(at: Date(), device: .iPhone, body: Self.full())
        var top = try Self.object(record.encoded())
        var body = try #require(top["body"] as? [String: Any])
        body["somethingNew"] = ["a": 1]
        body["countPlays"] = "yes"   // wrong type
        body["character"] = String(repeating: "z", count: 500)   // past its bound
        body["automixLength"] = 1.5   // not a whole number
        var playback = try #require(body["playback"] as? [String: Any])
        playback["wifi"] = "warp"   // unknown quality: that field gets its default, the rest stay
        body["playback"] = playback
        top["body"] = body
        top["extra"] = true
        let back = try #require(SnapshotRecord.read(try JSONSerialization.data(withJSONObject: top)).record)
        #expect(back.body.countPlays == nil)
        #expect(back.body.character == nil)
        #expect(back.body.automixLength == nil)
        #expect(back.body.accent == "tangerine")
        #expect(back.body.playback.wifi == PlaybackPreferences.defaultValue.wifi)
        #expect(back.body.playback.cellular == .opusLow)
        #expect(back.body.layout == record.body.layout)
        #expect(back.body.account == record.body.account)
    }

    @Test func unreadableEnvelopesAreRefused() throws {
        #expect(SnapshotRecord.read(Data("not json".utf8)) == .refused(.unreadable))
        #expect(SnapshotRecord.read(Data("[1,2]".utf8)) == .refused(.unreadable))
        #expect(SnapshotRecord.read(Data(#"{"v":1,"at":1,"device":"Toaster","body":{}}"#.utf8)) == .refused(.unreadable))
        #expect(SnapshotRecord.read(Data(#"{"v":1,"at":-5,"device":"iPhone","body":{}}"#.utf8)) == .refused(.unreadable))
        #expect(SnapshotRecord.read(Data(#"{"v":1,"at":1e300,"device":"iPhone","body":{}}"#.utf8)) == .refused(.unreadable))
        #expect(SnapshotRecord.read(Data(#"{"v":"1","at":1,"device":"iPhone","body":{}}"#.utf8)) == .refused(.unreadable))
        #expect(SnapshotRecord.read(Data(#"{"v":1,"at":1,"device":"iPhone","body":[]}"#.utf8)) == .refused(.unreadable))
        // An empty body reads: every area at its default, nothing else carried.
        let empty = try #require(SnapshotRecord.read(Data(#"{"v":1,"at":1,"device":"iPhone","body":{}}"#.utf8)).record)
        #expect(empty.body.layout == .defaultValue && empty.body.account == nil && empty.body.countPlays == nil)
    }

    // MARK: - Capture and apply (PD20: applying replaces; PD23: per-device choices untouched)

    @Test func captureThenApplyReplacesTheListedSettings() throws {
        let from = Self.freshDefaults(), to = Self.freshDefaults()
        Self.full(account: false).applyAppWide(to: from, includingCarPlay: true)
        let snapshot = SettingsSnapshot.capture(from: from, account: nil)
        #expect(snapshot == Self.full(account: false))
        // The receiving device had its own choices: replaced, including one the sender left at its default.
        to.set(Data(#"{"follow":false}"#.utf8), forKey: SettingsSnapshot.Keys.whenYouAdd)
        to.set("classic", forKey: SettingsSnapshot.Keys.character)
        var sender = snapshot
        sender.character = nil   // the sender never chose a look
        sender.applyAppWide(to: to, includingCarPlay: true)
        #expect(to.object(forKey: SettingsSnapshot.Keys.character) == nil, "replaced: back to the default look")
        #expect(SettingsSnapshot.capture(from: to, account: nil) == sender)
    }

    @Test func applyWritesOnlyTheListedKeys() throws {
        let defaults = Self.freshDefaults()
        var downloads = DownloadPreferences.defaultValue
        downloads.offlineMode = .on
        downloads.downloadsLimit = .gb10
        defaults.set(downloads.encoded(), forKey: DownloadPreferences.key)
        defaults.set(["http://nas.local"], forKey: "magpie.plainHTTPConsent")
        defaults.set(true, forKey: "magpie.offline.automaticChoice")
        defaults.set("aurral", forKey: "magpie.librarySource.abc")
        let before = defaults.dictionaryRepresentation()
        Self.full().applyAppWide(to: defaults, includingCarPlay: true)
        let after = defaults.dictionaryRepresentation()
        func same(_ a: Any?, _ b: Any?) -> Bool {
            switch (a, b) {
            case (nil, nil): true
            case let (a?, b?): (a as AnyObject).isEqual(b)
            default: false
            }
        }
        let changed = Set(after.keys).union(before.keys).filter { !same(after[$0], before[$0]) }
        #expect(changed.isSubset(of: SettingsSnapshot.Keys.appWide), "touched \(changed.subtracting(SettingsSnapshot.Keys.appWide))")
        #expect(DownloadPreferences.decode(defaults.data(forKey: DownloadPreferences.key)) == downloads)
        #expect(defaults.stringArray(forKey: "magpie.plainHTTPConsent") == ["http://nas.local"])
    }

    /// CarPlay choices apply on iPhones only (§7.2).
    @Test func carPlayAppliedOnlyWhenAsked() {
        let defaults = Self.freshDefaults()
        Self.full().applyAppWide(to: defaults, includingCarPlay: false)
        #expect(defaults.data(forKey: CarPlayPreferences.key) == nil)
        #expect(SettingsSnapshot.capture(from: defaults, account: nil).playback == Self.full().playback)
        Self.full().applyAppWide(to: defaults, includingCarPlay: true)
        #expect(CarPlayPreferences.decode(defaults.data(forKey: CarPlayPreferences.key)).flowsWithPlaylists)
    }

    // MARK: - Fix round 1

    /// Security H1: thousands of unknown keys in an area (under the 256 KB cap) read at once, not in quadratic time; the
    /// area reads as its default.
    @Test func hostileUnknownKeysReadFast() throws {
        var top = try Self.object(SnapshotRecord(at: Date(), device: .iPhone, body: Self.full()).encoded())
        var body = try #require(top["body"] as? [String: Any])
        var layout = try #require(body["layout"] as? [String: Any])
        for i in 0..<20_000 { layout["u\(i)"] = 0 }
        body["layout"] = layout
        top["body"] = body
        let data = try JSONSerialization.data(withJSONObject: top)
        #expect(data.count <= SnapshotRecord.maxBytes)
        let clock = ContinuousClock()
        var reading: SnapshotReading?
        let took = clock.measure { reading = SnapshotRecord.read(data) }
        #expect(took < .milliseconds(500), "took \(took)")
        let record = try #require(reading?.record)
        #expect(record.body.layout == .defaultValue, "an area with more keys than any area has is refused")
        #expect(record.body.playback == Self.full().playback, "the other areas still read")
    }

    /// Security H1, the local path too: `PreferenceArea.decode` reads only the area's own keys.
    @Test func preferenceAreaDecodeIgnoresUnknownKeysFast() throws {
        var object: [String: Any] = ["showsRecentlyAdded": false, "albumCovers": "small"]
        for i in 0..<20_000 { object["u\(i)"] = 0 }
        let data = try JSONSerialization.data(withJSONObject: object)
        let clock = ContinuousClock()
        var layout = LayoutPreferences.defaultValue
        let took = clock.measure { layout = LayoutPreferences.decode(data) }
        #expect(took < .milliseconds(500), "took \(took)")
        #expect(!layout.showsRecentlyAdded && layout.albumCovers == .small, "the area's own keys still read")
        // An optional field the default leaves out (the car's own Home) still reads.
        var car = CarPlayPreferences.defaultValue
        car.home = OrderedVisibility(CarPlayHomeShelf.allCases.map { .init(item: $0, visible: true) })
        let back = CarPlayPreferences.decode(car.encoded())
        #expect(back.home != nil)
    }

    /// Security L1: text is bounded in bytes, not characters: a one-character 50 KB genre name is dropped.
    @Test func overlongTextIsDropped() throws {
        let huge = "e" + String(repeating: "\u{0301}", count: 25_000)
        #expect(huge.count == 1 && huge.utf8.count > 50_000)
        var genres = GenrePreferences.defaultValue
        genres.groupNames = ["g": huge, "h": "Late night"]
        genres.customGroups = [huge, "g"]
        genres.hidden = [huge, "polka"]
        genres.assignments = [huge: "rock", "dub": "reggae"]
        genres.customMembers = ["g": [huge, "ambient"]]
        var snapshot = Self.full()
        snapshot.genres = genres
        snapshot.account?.hiddenDiscoverPlaylists = [huge, "pl-1"]
        let data = try #require(SnapshotRecord(at: Date(), device: .iPhone, body: snapshot).encoded())
        let back = try #require(SnapshotRecord.read(data).record)
        let g = back.body.genres
        let text = [g.groupNames.keys.joined(), g.groupNames.values.joined(), g.customGroups.joined(), g.hidden.joined(),
                    g.assignments.keys.joined(), g.customMembers.values.flatMap { $0 }.joined(),
                    (back.body.account?.hiddenDiscoverPlaylists ?? []).joined()].joined()
        #expect(!text.contains(huge))
        #expect(g.groupNames["h"] == "Late night" && g.hidden.contains("polka"))
        #expect(back.body.account?.hiddenDiscoverPlaylists == ["pl-1"])
        #expect(data.count < 20_000, "never written either")
    }
}
