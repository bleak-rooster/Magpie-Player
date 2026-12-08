import AurralKit
import Foundation
import MagpieCore
import Testing
@testable import TVCore

/// Round 34 D1 (owner, 2026-12-08): "On the tvOS version when I login with aurral, only some of the playlists (ie the
/// last flow I created) comes up. I want you to ensure all of the flows and playlists that are part of Aurral are
/// included in the discover section and are not shown in the playlists section … there should be no double up of
/// playlists and flows based on who the playlists/flow is named under. In Discover, it should only show one version,
/// and there should be a setting to only show your own playlists/flows." Pure rules over fixtures named as Aurral 3
/// names its files; nothing leaves the process.

private let jordan = AurralUser(id: 1, username: "jordan", role: "admin")

private func playlist(_ id: String, _ name: String, songs: Int = 10, owner: String? = "admin") -> Playlist {
    Playlist(id: id, name: name, songCount: songs, duration: TimeInterval(songs * 200), coverArtId: "pl-\(id)", owner: owner)
}

private func item(_ id: String, _ name: String, owner: Int, _ username: String, day: Int) -> AurralFlow {
    var flow = AurralFlow(id: id, name: name, ownerUserId: owner, ownerUsername: username)
    flow.createdAt = Date(timeIntervalSince1970: TimeInterval(day) * 86_400)
    return flow
}

/// The owner's server (admin jordan, Aurral 3): four of jordan's flows share their names with other users' (Aurral's
/// default flows and the same chart), made first by jordan so jordan's files keep the bare names; one flow jordan just
/// made ("Fresh Finds Today"); sam's own "Late Night"; and jordan's own playlist "Road Trip" (no file).
enum OwnersServer {
    static func status() -> AurralStatus {
        AurralStatus(flows: [
            item("f1", "Weekly Flow", owner: 1, "jordan", day: 1),
            item("f2", "Daily Mix", owner: 1, "jordan", day: 2),
            item("f3", "Chill", owner: 1, "jordan", day: 3),
            item("f4", "Top 40", owner: 1, "jordan", day: 4),
            item("f5", "Fresh Finds Today", owner: 1, "jordan", day: 40),
            item("o1", "Weekly Flow", owner: 2, "sam", day: 10),
            item("o2", "Daily Mix", owner: 2, "sam", day: 11),
            item("o3", "Chill", owner: 3, "alex", day: 12),
            item("o4", "Top 40", owner: 3, "alex", day: 13),
            item("o5", "Late Night", owner: 2, "sam", day: 14),
        ]).scoped(to: jordan)
    }

    static let playlists = [
        playlist("p1", "Weekly Flow"), playlist("p2", "sam - Weekly Flow"),
        playlist("p3", "Daily Mix"), playlist("p4", "sam - Daily Mix"),
        playlist("p5", "Chill"), playlist("p6", "alex - Chill"),
        playlist("p7", "Top 40"), playlist("p8", "alex - Top 40"),
        playlist("p9", "Fresh Finds Today"), playlist("p11", "Late Night"),
        playlist("p10", "Road Trip", owner: "jordan"),
    ]

    /// Navidrome's native list: each Aurral copy at Aurral 3's `_playlists/<file>.m3u`; Road Trip has no file.
    static let paths: [String: String] = {
        var paths = ["p10": ""]
        for list in playlists where list.id != "p10" { paths[list.id] = "/music/_playlists/\(list.name).m3u" }
        return paths
    }()
}

@Suite struct TVDiscoverOwnersBugTests {
    /// The owner's bug: a flow whose name another user's flow shares never reached Discover (D203 claims nothing on a
    /// shared bare name, D272 then withheld the flow's tile, R-M4 left the playlist in Playlists). Every Aurral item is
    /// now in Discover under All, one tile per name, and none of their playlists stays in Playlists.
    @Test func everyAurralItemReachesDiscoverOncePerName() {
        let split = TVDiscoverSplit(status: OwnersServer.status(), playlists: OwnersServer.playlists)
        let names = split.items.map { DiscoverRules.normalised($0.name) }
        #expect(Set(names) == ["weekly flow", "daily mix", "chill", "top 40", "fresh finds today", "late night"])
        #expect(names.count == Set(names).count, "one tile per name")
        #expect(split.playlistsShown(OwnersServer.playlists).map(\.id) == ["p10"], "only jordan's own playlist stays")
    }
}
