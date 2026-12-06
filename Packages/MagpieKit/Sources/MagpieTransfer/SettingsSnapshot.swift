import Foundation
import MagpieCore

/// Round 32 C1 (owner, 2026-12-06): "if you have signed up on iphone then you should be able to transfer the settings
/// via icloud. Nothing else there." The settings an iPhone or iPad keeps in iCloud for another device to copy once, on
/// request (plan §7, D429–D431).
///
/// Exactly what's in it (§7.2):
/// - **App-wide**: Playback (Wi-Fi and mobile-data quality, ReplayGain, sleep-timer default, swipe actions, ask before
///   replacing the queue); the look (character, accent); Home and Library (`LayoutPreferences`: section order,
///   visibility and styles, Because you like rows, Charts country, flows order, Library rows, Recently added, album
///   artists only, cover size, artist top songs); genres (groups, members, assignments, hidden, sorts, view mode);
///   scrobbling (via Navidrome, via ListenBrainz — the switch, never the token — and the rule) and Count plays; Automix
///   length and variety; Find lyrics online; Add with my defaults and When you add; Give up on a stuck copy after;
///   CarPlay's choices (applied on iPhones only). Search keeps no saved choices today, so it carries none (D430).
/// - **For your account** (`AccountChoices`): applied only where the receiving device is signed in to the same account.
///
/// Never in it (§7.2, PD19, PD23): passwords, keys, tokens, addresses, usernames, URLs; downloads and their settings;
/// offline mode; Local Network; plain-http consent; any Allow changes switch; Lidarr and Finds set-up; ledgers, requests,
/// change logs; Quick access, flow plays, played finds; the library source; the app icon; what's playing; caches.
/// `SettingsSnapshotTests.carriesExactlyTheListedSettings` and `…neverCarriesSecretsOrAddresses` pin both lists.
///
/// The app-wide part is read from, and applied to, the app's own UserDefaults keys (`Keys`), the same ones the app
/// saves them under; applying **replaces** (PD20): a choice the sender never made is removed here too, so it reads as
/// the default.
public struct SettingsSnapshot: Hashable, Sendable {
    public var playback: PlaybackPreferences
    public var layout: LayoutPreferences
    public var genres: GenrePreferences
    public var scrobbling: ScrobblePreferences
    public var carPlay: CarPlayPreferences
    /// The look's raw values (DesignSystem's `Character` and `AccentChoice`); nil: never chosen (the default).
    public var character: String?
    public var accent: String?
    public var countPlays: Bool?
    /// `Automix.Length`'s raw value (songs) and `Automix.Variety`'s.
    public var automixLength: Int?
    public var automixVariety: String?
    public var findLyricsOnline: Bool?
    public var addWithMyDefaults: Bool?
    /// When you add (`DownloadChoices`) as the app saves it: a small JSON object, read back by its lossy decoder.
    public var whenYouAdd: String?
    /// Give up on a stuck copy after, in seconds (`StallLimit`).
    public var stallLimit: Double?
    public var account: AccountChoices?

    public init(playback: PlaybackPreferences = .defaultValue, layout: LayoutPreferences = .defaultValue,
                genres: GenrePreferences = .defaultValue, scrobbling: ScrobblePreferences = .defaultValue,
                carPlay: CarPlayPreferences = .defaultValue, character: String? = nil, accent: String? = nil,
                countPlays: Bool? = nil, automixLength: Int? = nil, automixVariety: String? = nil,
                findLyricsOnline: Bool? = nil, addWithMyDefaults: Bool? = nil, whenYouAdd: String? = nil,
                stallLimit: Double? = nil, account: AccountChoices? = nil) {
        self.playback = playback.normalised()
        self.layout = layout.normalised()
        self.genres = SnapshotValue.bounded(genres.normalised())
        self.scrobbling = scrobbling.normalised()
        self.carPlay = carPlay.normalised()
        self.character = SnapshotValue.word(character)
        self.accent = SnapshotValue.word(accent)
        self.countPlays = countPlays
        self.automixLength = automixLength.flatMap { Self.automixLengths.contains($0) ? $0 : nil }
        self.automixVariety = SnapshotValue.word(automixVariety)
        self.findLyricsOnline = findLyricsOnline
        self.addWithMyDefaults = addWithMyDefaults
        self.whenYouAdd = SnapshotValue.smallObject(whenYouAdd)
        self.stallLimit = stallLimit.flatMap { Self.stallLimits.contains($0) ? $0 : nil }
        self.account = account
    }

    static let automixLengths = 1...1_000
    static let stallLimits = 1.0...3_600.0

    /// The choices for the account `scope` (`AppModel.navidromeScope`), only when they are that account's (PD20); nil
    /// signed out. Derives the key again with the record's salt (slow by design: call it off the main actor).
    public func accountChoices(forScope scope: String?) -> AccountChoices? {
        guard let scope, let choices = account, choices.key.matches(accountScope: scope) else { return nil }
        return choices
    }

    // MARK: - The app's keys

    /// The UserDefaults keys the app keeps the app-wide choices under (pinned against the app's own constants by
    /// `TransferAppTests.snapshotKeysAreTheAppsKeys`).
    public enum Keys {
        public static let character = "MagpieCharacter"
        public static let accent = "MagpieAccent"
        public static let countPlays = "magpie.countPlays"
        public static let automixLength = "magpie.automix.length"
        public static let automixVariety = "magpie.automix.variety"
        public static let findLyricsOnline = "magpie.lyrics.findOnline"
        public static let addWithMyDefaults = "magpie.newMusic.addWithMyDefaults"
        public static let whenYouAdd = "magpie.newMusic.whenYouAdd"
        public static let stallLimit = "magpie.requests.stallLimit"

        /// Every key `applyAppWide` may write or remove; nothing else is touched.
        public static let appWide: Set<String> = [
            LayoutPreferences.key, PlaybackPreferences.key, GenrePreferences.key, ScrobblePreferences.key,
            CarPlayPreferences.key, character, accent, countPlays, automixLength, automixVariety, findLyricsOnline,
            addWithMyDefaults, whenYouAdd, stallLimit,
        ]
    }

    // MARK: - Capture and apply

    /// The app-wide choices as `defaults` holds them, with `account`'s.
    public static func capture(from defaults: UserDefaults, account: AccountChoices?) -> SettingsSnapshot {
        SettingsSnapshot(
            playback: .decode(defaults.data(forKey: PlaybackPreferences.key)),
            layout: .decode(defaults.data(forKey: LayoutPreferences.key)),
            genres: .decode(defaults.data(forKey: GenrePreferences.key)),
            scrobbling: .decode(defaults.data(forKey: ScrobblePreferences.key)),
            carPlay: .decode(defaults.data(forKey: CarPlayPreferences.key)),
            character: defaults.string(forKey: Keys.character),
            accent: defaults.string(forKey: Keys.accent),
            countPlays: defaults.object(forKey: Keys.countPlays) as? Bool,
            automixLength: defaults.object(forKey: Keys.automixLength) as? Int,
            automixVariety: defaults.string(forKey: Keys.automixVariety),
            findLyricsOnline: defaults.object(forKey: Keys.findLyricsOnline) as? Bool,
            addWithMyDefaults: defaults.object(forKey: Keys.addWithMyDefaults) as? Bool,
            whenYouAdd: defaults.data(forKey: Keys.whenYouAdd).map { String(decoding: $0, as: UTF8.self) },
            stallLimit: defaults.object(forKey: Keys.stallLimit) as? Double,
            account: account)
    }

    /// Writes the app-wide choices into `defaults`, replacing this device's (PD20): an unset choice is removed. CarPlay's
    /// only with `includingCarPlay` (iPhones, §7.2). The account's choices are the app's to apply (per-account keys).
    public func applyAppWide(to defaults: UserDefaults, includingCarPlay: Bool) {
        func area<A: PreferenceArea>(_ value: A) {
            guard let data = value.encoded() else { return }   // logged by `encoded()`; this device's value stays
            defaults.set(data, forKey: A.key)
        }
        func put(_ value: Any?, _ key: String) {
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        area(playback)
        area(layout)
        area(genres)
        area(scrobbling)
        if includingCarPlay { area(carPlay) }
        put(character, Keys.character)
        put(accent, Keys.accent)
        put(countPlays, Keys.countPlays)
        put(automixLength, Keys.automixLength)
        put(automixVariety, Keys.automixVariety)
        put(findLyricsOnline, Keys.findLyricsOnline)
        put(addWithMyDefaults, Keys.addWithMyDefaults)
        put(whenYouAdd.map { Data($0.utf8) }, Keys.whenYouAdd)
        put(stallLimit, Keys.stallLimit)
    }

    // MARK: - JSON

    private enum Field: String, CaseIterable {
        case playback, layout, genres, scrobbling, carPlay, character, accent, countPlays, automixLength,
             automixVariety, findLyricsOnline, addWithMyDefaults, whenYouAdd, stallLimit, account
    }

    /// The body as a JSON object (every area as the app encodes it, without its `version`).
    func jsonObject() -> [String: Any]? {
        var object: [String: Any] = [:]
        func area<A: PreferenceArea>(_ value: A, _ field: Field) -> Bool {
            guard let data = try? JSONEncoder().encode(value),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
            object[field.rawValue] = json
            return true
        }
        guard area(playback, .playback), area(layout, .layout), area(genres, .genres), area(scrobbling, .scrobbling),
              area(carPlay, .carPlay) else { return nil }
        if let bounded = try? JSONEncoder().encode(SnapshotValue.bounded(genres)),
           let json = try? JSONSerialization.jsonObject(with: bounded) { object[Field.genres.rawValue] = json }   // L1
        object[Field.character.rawValue] = character
        object[Field.accent.rawValue] = accent
        object[Field.countPlays.rawValue] = countPlays
        object[Field.automixLength.rawValue] = automixLength
        object[Field.automixVariety.rawValue] = automixVariety
        object[Field.findLyricsOnline.rawValue] = findLyricsOnline
        object[Field.addWithMyDefaults.rawValue] = addWithMyDefaults
        object[Field.whenYouAdd.rawValue] = whenYouAdd
        object[Field.stallLimit.rawValue] = stallLimit
        object[Field.account.rawValue] = account?.jsonObject()
        return object
    }

    /// Reads a body field by field: an area through its own lossy `decode` (one bad field can't reset the others), a
    /// value of the wrong type or past its bound dropped on its own, unknown fields ignored.
    init(jsonObject object: [String: Any]) {
        func area<A: PreferenceArea>(_ field: Field) -> A {
            // Fix round 1 (security H1): an area with more keys than any area has is refused; the rest keep only the
            // area's own keys before the lossy decode.
            guard let sub = object[field.rawValue] as? [String: Any], sub.count <= SnapshotValue.maxAreaKeys,
                  JSONSerialization.isValidJSONObject(sub),
                  let data = try? JSONSerialization.data(withJSONObject: sub) else { return A.defaultValue }
            return A.decode(data)
        }
        self.init(playback: area(.playback), layout: area(.layout), genres: area(.genres), scrobbling: area(.scrobbling),
                  carPlay: area(.carPlay),
                  character: object[Field.character.rawValue] as? String,
                  accent: object[Field.accent.rawValue] as? String,
                  countPlays: SnapshotValue.bool(object[Field.countPlays.rawValue]),
                  automixLength: SnapshotValue.int(object[Field.automixLength.rawValue]),
                  automixVariety: object[Field.automixVariety.rawValue] as? String,
                  findLyricsOnline: SnapshotValue.bool(object[Field.findLyricsOnline.rawValue]),
                  addWithMyDefaults: SnapshotValue.bool(object[Field.addWithMyDefaults.rawValue]),
                  whenYouAdd: object[Field.whenYouAdd.rawValue] as? String,
                  stallLimit: SnapshotValue.double(object[Field.stallLimit.rawValue]),
                  account: (object[Field.account.rawValue] as? [String: Any]).flatMap(AccountChoices.init(jsonObject:)))
    }
}

/// Round 32 C1 (owner, 2026-12-06): the choices for your account (plan §7.2, D431): Library › Playlists All or Yours,
/// Show everyone's flows, where Aurral playlists show, the playlists Discover never lists (as last worked out from a read,
/// D273, D362: so a new device hides them before its own first read), and the library roles (the main and
/// Finds libraries, by id). Applied only where the receiving device is signed in to the same account (`key`).
public struct AccountChoices: Hashable, Sendable {
    public var key: SnapshotAccountKey
    /// `PlaylistShow`'s raw value.
    public var playlistShow: String?
    public var everyonesFlows: Bool?
    /// `AurralPlaylistPlacement`'s raw value.
    public var aurralPlaylists: String?
    public var hiddenDiscoverPlaylists: [String]?
    public var mainLibrary: Int?
    public var findsLibrary: Int?

    /// At most this many hidden playlist ids, each at most `maxIdLength` characters and `SnapshotValue.maxTextBytes` bytes.
    public static let maxHidden = 500
    public static let maxIdLength = 100

    public init(key: SnapshotAccountKey, playlistShow: String? = nil, everyonesFlows: Bool? = nil,
                aurralPlaylists: String? = nil, hiddenDiscoverPlaylists: [String]? = nil, mainLibrary: Int? = nil,
                findsLibrary: Int? = nil) {
        self.key = key
        self.playlistShow = SnapshotValue.word(playlistShow)
        self.everyonesFlows = everyonesFlows
        self.aurralPlaylists = SnapshotValue.word(aurralPlaylists)
        self.hiddenDiscoverPlaylists = hiddenDiscoverPlaylists.map(Self.boundedIds)
        self.mainLibrary = mainLibrary.flatMap(Self.libraryId)
        self.findsLibrary = findsLibrary.flatMap(Self.libraryId)
    }

    /// Unique, non-empty ids no longer than `maxIdLength`, the first `maxHidden` of them in order.
    static func boundedIds(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return Array(ids.filter { !$0.isEmpty && $0.count <= maxIdLength && $0.utf8.count <= SnapshotValue.maxTextBytes && seen.insert($0).inserted }.prefix(maxHidden))
    }

    static func libraryId(_ id: Int) -> Int? { (0...Int(Int32.max)).contains(id) ? id : nil }

    private enum Field: String {
        case key, salt, playlistShow, everyonesFlows, aurralPlaylists, hiddenDiscoverPlaylists, mainLibrary, findsLibrary
    }

    func jsonObject() -> [String: Any] {
        var object: [String: Any] = [Field.key.rawValue: key.hash, Field.salt.rawValue: key.salt]
        object[Field.playlistShow.rawValue] = playlistShow
        object[Field.everyonesFlows.rawValue] = everyonesFlows
        object[Field.aurralPlaylists.rawValue] = aurralPlaylists
        object[Field.hiddenDiscoverPlaylists.rawValue] = hiddenDiscoverPlaylists.map(Self.boundedIds)
        object[Field.mainLibrary.rawValue] = mainLibrary
        object[Field.findsLibrary.rawValue] = findsLibrary
        return object
    }

    /// nil without a well-formed key and salt: choices that belong to no one are never applied.
    init?(jsonObject object: [String: Any]) {
        guard let hash = object[Field.key.rawValue] as? String, let salt = object[Field.salt.rawValue] as? String,
              let key = SnapshotAccountKey(hash: hash, salt: salt) else { return nil }
        let hidden = (object[Field.hiddenDiscoverPlaylists.rawValue] as? [Any])?.prefix(Self.maxHidden * 4)
            .compactMap { $0 as? String }
        self.init(key: key, playlistShow: object[Field.playlistShow.rawValue] as? String,
                  everyonesFlows: SnapshotValue.bool(object[Field.everyonesFlows.rawValue]),
                  aurralPlaylists: object[Field.aurralPlaylists.rawValue] as? String,
                  hiddenDiscoverPlaylists: hidden,
                  mainLibrary: SnapshotValue.int(object[Field.mainLibrary.rawValue]),
                  findsLibrary: SnapshotValue.int(object[Field.findsLibrary.rawValue]))
    }
}

/// Bounded readers for one JSON value (D430): never a trap, never a value past its bound.
enum SnapshotValue {
    /// Fix round 1 (security H1): no area has more than a dozen or so fields; one with more than this is refused.
    static let maxAreaKeys = 64
    /// Fix round 1 (security L1): text (ids, genre names, groups, members) is bounded in bytes, not only characters (one
    /// character can be thousands of bytes of combining marks).
    static let maxTextBytes = 400

    static func isBool(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }

    /// The genre choices with every name over `maxTextBytes` dropped (and the groups and members that named it).
    static func bounded(_ genres: GenrePreferences) -> GenrePreferences {
        func fits(_ text: String) -> Bool { text.utf8.count <= maxTextBytes }
        var g = genres
        g.assignments = g.assignments.filter { fits($0.key) && fits($0.value) }
        g.groupNames = g.groupNames.filter { fits($0.key) && fits($0.value) }
        g.hidden = g.hidden.filter(fits)
        g.customGroups = g.customGroups.filter(fits)
        g.customMembers = g.customMembers.filter { fits($0.key) && g.customGroups.contains($0.key) }
            .mapValues { $0.filter(fits) }.filter { !$0.value.isEmpty }
        return g
    }

    /// A JSON true or false (not a number).
    static func bool(_ value: Any?) -> Bool? {
        guard let n = value as? NSNumber, isBool(n) else { return nil }
        return n.boolValue
    }

    /// A whole number that fits an Int (not a boolean, not 1.5, not 1e300).
    static func int(_ value: Any?) -> Int? {
        guard let n = value as? NSNumber, !isBool(n) else { return nil }
        let d = n.doubleValue
        guard d.isFinite, d.rounded() == d, abs(d) < 9.0e15 else { return nil }
        return Int(exactly: d)
    }

    /// A finite number (not a boolean).
    static func double(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, !isBool(n), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }

    /// An enum's raw value: 1 to 32 ASCII letters and digits.
    static func word(_ value: String?) -> String? {
        guard let value, (1...32).contains(value.utf8.count),
              value.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) })
        else { return nil }
        return value
    }

    /// A small JSON object of choices (at most 1 KB, shallow), never anything that looks like an address.
    static func smallObject(_ value: String?) -> String? {
        guard let value, value.utf8.count <= 1_024, !value.contains("://"), !value.contains("@"),
              JSONNesting.object(with: Data(value.utf8)) is [String: Any] else { return nil }
        return value
    }
}
