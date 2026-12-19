// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "MagpieKit",
    // Round 32 T0 (owner, 2026-12-06): the Apple TV app builds on the same core (PD9, PD11; D454).
    platforms: [.iOS(.v26), .macOS(.v27), .tvOS(.v26)],
    products: [
        .library(name: "MagpieCore", targets: ["MagpieCore"]),
        // Round 32 C1 (owner, 2026-12-06): the settings transfer; the app and its hosted tests link it (D429).
        .library(name: "MagpieTransfer", targets: ["MagpieTransfer"]),
        .library(name: "NavidromeKit", targets: ["NavidromeKit"]),
        .library(name: "ListenBrainzKit", targets: ["ListenBrainzKit"]),
        .library(name: "LidarrKit", targets: ["LidarrKit"]),
        .library(name: "AurralKit", targets: ["AurralKit"]),
        .library(name: "SlskdKit", targets: ["SlskdKit"]),
        .library(name: "AudioMuseKit", targets: ["AudioMuseKit"]),
        .library(name: "MatchIndex", targets: ["MatchIndex"]),
        .library(name: "Search", targets: ["Search"]),
        .library(name: "Requests", targets: ["Requests"]),
        .library(name: "Playback", targets: ["Playback"]),
        .library(name: "DesignSystem", targets: ["DesignSystem"]),
        .library(name: "CarPlayUI", targets: ["CarPlayUI"]),
        .library(name: "MagpieTestSupport", targets: ["MagpieTestSupport"]),
        // Round 32 T0 (D455, D456): browse rules shared by the phone and the TV; the TV's own pure rules.
        .library(name: "Browse", targets: ["Browse"]),
        .library(name: "TVCore", targets: ["TVCore"]),
        // Round 43 I1 (owner, 2026-12-18; D650): signing in to a Magpie server and running every request through it.
        .library(name: "HubKit", targets: ["HubKit"]),
    ],
    targets: [
        // Round 43 I1 (D650): the outside-art host table I2 reads in Magpie server mode (D-P22), a copy of the web's.
        .target(name: "MagpieCore", resources: [.copy("Resources/outsideArtHosts.json")]),
        // Round 43 I1 (owner, 2026-12-18; D650): the Magpie server's contract, its sign-in client and the transport that
        // sends everything through it. MagpieCore only, so the TV can link it (PD10: it sends only its own sign-in
        // and sign-out).
        .target(name: "HubKit", dependencies: ["MagpieCore"]),
        .target(name: "NavidromeKit", dependencies: ["MagpieCore"]),
        .target(name: "ListenBrainzKit", dependencies: ["MagpieCore"]),
        .target(name: "LidarrKit", dependencies: ["MagpieCore"]),
        // Round 12 Y6: Aurral (Discover). Its own module: an allow-listed client, and the pure Discover rules.
        .target(name: "AurralKit", dependencies: ["MagpieCore"]),
        // Round 23 (D192): the optional slskd connection: an allow-listed client and its write gate (a removed
        // artist's leftover downloads).
        .target(name: "SlskdKit", dependencies: ["MagpieCore"]),
        // Round 41 A1 (owner, 2026-12-16; D600): the optional AudioMuse-AI connection: an allow-list of two calls, and the
        // pure rules over similar songs. MagpieCore only, so the TV can link it.
        .target(name: "AudioMuseKit", dependencies: ["MagpieCore"]),
        .target(name: "MatchIndex", dependencies: ["MagpieCore", "NavidromeKit"]),
        // Round 32 T0 (D455): Search re-exports Browse (A–Z index, genre groups) so the TV can link the browse rules
        // without Search's Lidarr, Aurral and ListenBrainz weight (PD10). The library pager stays in Search.
        .target(name: "Browse", dependencies: ["MagpieCore"]),
        .target(name: "Search", dependencies: ["MagpieCore", "Browse", "MatchIndex", "ListenBrainzKit", "LidarrKit", "AurralKit"]),
        .target(name: "Requests", dependencies: ["MagpieCore", "LidarrKit", "ListenBrainzKit", "NavidromeKit", "MatchIndex", "SlskdKit"]),
        // Round 14 A7: the preview engine plays the bytes Aurral sent (AurralKit's `PreviewResolver` fetches them).
        .target(name: "Playback", dependencies: ["MagpieCore"]),
        .target(name: "DesignSystem", dependencies: ["MagpieCore"]),
        .target(name: "CarPlayUI", dependencies: ["MagpieCore", "Playback", "DesignSystem", "Search"]),
        // Round 32 C1 (owner, 2026-12-06): the settings transfer (a versioned, bounded snapshot of choices kept in iCloud's
        // key-value store). MagpieCore only: the TV links it and never a write-capable module (D429).
        .target(name: "MagpieTransfer", dependencies: ["MagpieCore"]),
        .target(name: "MagpieTestSupport", dependencies: ["MagpieCore", "AurralKit", "MagpieTransfer", "HubKit"]),
        // Round 32 T0 (D456): the TV's pure rules (sign-in, and what later TV workstreams add). Never a writer:
        // no Lidarr, slskd, ListenBrainz, Requests, MatchIndex or Search (PD10, scripts/check-writes.sh).
        // Round 33 A1 (owner, 2026-12-08; D514): AurralKit for its pure Discover rules (D181 names, D202 identity) and
        // the saved Aurral sign-in; read only: nothing in TVCore constructs or calls `AurralClient` (check-writes.sh).
        .target(name: "TVCore", dependencies: ["MagpieCore", "NavidromeKit", "Browse", "AurralKit", "HubKit"]),   // R43 I4 (D675)
        .testTarget(name: "MagpieCoreTests", dependencies: ["MagpieCore", "MagpieTestSupport"]),
        .testTarget(name: "MagpieTransferTests", dependencies: ["MagpieTransfer", "MagpieCore", "MagpieTestSupport"]),
        .testTarget(name: "NavidromeKitTests",
                    dependencies: ["NavidromeKit", "MagpieCore", "MagpieTestSupport"],
                    resources: [.copy("../Fixtures/navidrome")]),
        .testTarget(name: "LidarrKitTests",
                    dependencies: ["LidarrKit", "MagpieCore", "MagpieTestSupport"],
                    resources: [.copy("../Fixtures/lidarr")]),
        .testTarget(name: "ListenBrainzKitTests",
                    dependencies: ["ListenBrainzKit", "MagpieCore", "MagpieTestSupport"],
                    resources: [.copy("../Fixtures/listenbrainz"), .copy("../Fixtures/musicbrainz")]),
        .testTarget(name: "AurralKitTests", dependencies: ["AurralKit", "MagpieCore", "MagpieTestSupport"]),
        .testTarget(name: "SlskdKitTests", dependencies: ["SlskdKit", "MagpieCore", "MagpieTestSupport"]),
        .testTarget(name: "AudioMuseKitTests", dependencies: ["AudioMuseKit", "MagpieCore", "MagpieTestSupport"],
                    resources: [.copy("Tables")]),
        .testTarget(name: "PlaybackTests", dependencies: ["Playback", "MagpieCore", "MagpieTestSupport"]),
        .testTarget(name: "MatchIndexTests", dependencies: ["MatchIndex", "MagpieCore", "NavidromeKit", "MagpieTestSupport"]),
        .testTarget(name: "RequestsTests",
                    dependencies: ["Requests", "MagpieCore", "LidarrKit", "ListenBrainzKit", "NavidromeKit", "Search", "MagpieTestSupport",
                                   "SlskdKit"]),
        // Crash hunt 4: seeded fuzzing of every client's decoding, and the decoded models through the UI and car builders.
        .testTarget(name: "HostileDataTests",
                    dependencies: ["NavidromeKit", "LidarrKit", "ListenBrainzKit", "MatchIndex", "Search", "CarPlayUI",
                                   "Playback", "Requests", "MagpieCore", "MagpieTestSupport"],
                    resources: [.copy("../Fixtures/navidrome"), .copy("../Fixtures/lidarr"),
                                .copy("../Fixtures/listenbrainz"), .copy("../Fixtures/musicbrainz")]),
        // Y2: the car's A–Z lists (pure models; run on macOS like the other package suites).
        .testTarget(name: "CarPlayUITests", dependencies: ["CarPlayUI", "MagpieCore", "Search"]),
        .testTarget(name: "SearchTests",
                    dependencies: ["Search", "MatchIndex", "MagpieCore", "LidarrKit", "ListenBrainzKit", "AurralKit", "Requests",
                                   "MagpieTestSupport"]),
        // Round 32 T0 (D455, D456).
        .testTarget(name: "BrowseTests", dependencies: ["Browse", "MagpieCore"]),
        // Round 43 I1 (D650–D657): the contract's fixtures (byte for byte the web's), the client, the transport, and the
        // unchanged clients through `StubHub`.
        .testTarget(name: "HubKitTests",
                    dependencies: ["HubKit", "MagpieCore", "MagpieTestSupport", "NavidromeKit", "AurralKit", "AudioMuseKit",
                                   "LidarrKit", "SlskdKit", "ListenBrainzKit"],
                    resources: [.copy("Fixtures"), .copy("Calls")]),
        .testTarget(name: "TVCoreTests", dependencies: ["TVCore", "NavidromeKit", "MagpieCore", "MagpieTestSupport", "AurralKit",
                                                        "HubKit"]),
    ],
    swiftLanguageModes: [.v6]
)
