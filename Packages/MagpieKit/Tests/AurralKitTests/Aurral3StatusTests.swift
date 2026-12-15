import Foundation
import MagpieCore
import Testing
@testable import AurralKit

/// Round 29 A (owner, 2026-11-23): Aurral 3's playlist status and permissions (D352). Shapes from Aurral 3.0.1's
/// `services/playlists/playlistStatusSnapshot.ts` (`staticPlaylists[]` with `ownerUserId`, `ownerUsername`,
/// `createdAt`, `sourceName`, `importSource`, optional `members`) and `db/helpers/users.ts` (`accessPlaylists`).
@Suite struct Aurral3StatusTests {
    /// Aurral 3 names the user's playlists `staticPlaylists`; Magpie reads them into the same `sharedPlaylists`.
    @Test func status_readsStaticPlaylists() throws {
        let json = #"""
            {"flows":[{"id":"f1","name":"Chill","ownerUserId":1,"ownerUsername":"jordan"}],
             "staticPlaylists":[{"id":"s1","name":"Road Trip","ownerUserId":1,"ownerUsername":"jordan","trackCount":12,
               "createdAt":"2026-11-20T10:00:00.000Z","sourceName":"Charts","sourceFlowId":"f9",
               "importSource":{"provider":"deezer-playlist"},"members":[{"id":2,"username":"sam"},{"id":"x"},{"id":3}]},
              {"id":"s2","name":"Indie Picks","ownerUserId":2,"ownerUsername":"sam","createdAt":1795000000000}]}
            """#
        let status = try AurralStatus.decode(Data(json.utf8))
        #expect(status.flows.map(\.id) == ["f1"])
        try #require(status.sharedPlaylists.map(\.id) == ["s1", "s2"])
        let first = try #require(status.sharedPlaylists.first)
        #expect(first.size == 12 && first.ownerUsername == "jordan")
        #expect(first.createdAt == ISO8601DateFormatter().date(from: "2026-11-20T10:00:00Z"))
        #expect(first.sourceName == "Charts" && first.sourceFlowId == "f9" && first.importProvider == "deezer-playlist")
        #expect(first.memberUserIds == [2, 3], "only numeric member ids")
        #expect(status.sharedPlaylists[1].createdAt == Date(timeIntervalSince1970: 1_795_000_000))
        #expect(status.sharedPlaylists[1].memberUserIds.isEmpty && status.sharedPlaylists[1].sourceFlowId == nil)
        let mine = status.scoped(to: AurralUser(id: 1, username: "jordan", role: "admin"))
        #expect(mine.sharedPlaylists.map(\.id) == ["s1"])
        #expect(mine.othersPlaylists.map(\.id) == ["s2"], "others' Aurral playlists are known again (H3)")
    }

    /// Both keys present (never from one Aurral, but a proxy or a mixed answer must not double an item): a union by
    /// id, `staticPlaylists`'s copy wins; the 2.13 key alone still reads as before.
    @Test func status_bothKeysUnionById() throws {
        let json = #"""
            {"staticPlaylists":[{"id":"a","name":"New A"},{"id":"b","name":"B"}],
             "sharedPlaylists":[{"id":"a","name":"Old A"},{"id":"c","name":"C"}]}
            """#
        let both = try AurralStatus.decode(Data(json.utf8)).sharedPlaylists
        #expect(both.map(\.id) == ["a", "b", "c"])
        #expect(both.first?.name == "New A")
        let old = try AurralStatus.decode(Data(#"{"sharedPlaylists":[{"id":"a","name":"Old A"}]}"#.utf8)).sharedPlaylists
        #expect(old.map(\.name) == ["Old A"])
    }

    /// Dates and members are bounded: a silly date is nil; at most 100 members are kept; text fields are capped.
    @Test func status_newFieldsAreBounded() throws {
        let members = (1...150).map { #"{"id":\#($0)}"# }.joined(separator: ",")
        let long = String(repeating: "x", count: 500)
        let json = #"{"staticPlaylists":[{"id":"a","name":"A","createdAt":1e300,"sourceFlowId":"\#(long)","members":[\#(members)]},{"id":"b","name":"B","createdAt":"yesterday","members":"no"}]}"#
        let lists = try AurralStatus.decode(Data(json.utf8)).sharedPlaylists
        try #require(lists.count == 2)
        #expect(lists[0].createdAt == nil && lists[1].createdAt == nil)
        #expect(lists[0].memberUserIds.count == 100 && lists[0].memberUserIds.first == 1)
        #expect(lists[0].sourceFlowId == nil, "an id longer than 100 characters is not an id")
        #expect(lists[1].memberUserIds.isEmpty)
    }

    /// Aurral 3 calls the flow permission `accessPlaylists`; 2.13's `accessFlow` still reads. Only a JSON `true`.
    @Test func permissions_accessPlaylistsOrAccessFlow() throws {
        func user(_ permissions: String) throws -> AurralUser {
            try AurralUser.decodeMe(Data(#"{"user":{"id":3,"username":"sam","role":"user","permissions":\#(permissions)}}"#.utf8))
        }
        #expect(try user(#"{"accessPlaylists":true,"addArtist":true,"addAlbum":true}"#).canAddFlow)
        #expect(try user(#"{"accessFlow":true}"#).canAddFlow, "2.13 unchanged")
        #expect(try !user(#"{"accessPlaylists":false,"addArtist":true}"#).canAddFlow)
        #expect(try !user(#"{"accessPlaylists":"true"}"#).canAddFlow, "only a JSON true")
        #expect(try !user(#"{"accessPlaylists":1}"#).canAddFlow)
        #expect(try !user(#"{"accessPlaylists":false,"accessFlow":true}"#).canAddFlow, "the v3 key, when sent, decides")
        let login = try AurralLogin.decode(Data(#"""
            {"token":"t","user":{"id":3,"username":"sam","role":"user","permissions":{"accessPlaylists":true}}}
            """#.utf8))
        #expect(login.user.canAddFlow)
    }
    /// Round 40 A1 (owner, 2026-12-15, D584): a synced import names the chart it follows (`importSource.externalId`,
    /// Aurral 3.0.1 `playlistStatusSnapshot.ts`), whether Aurral keeps it in sync (`syncEnabled`, a JSON `true` only)
    /// and when its songs last changed (`updatedAt`, ms or ISO 8601). Anything odd reads as not said.
    @Test func decodesExternalIdAndUpdatedAt() throws {
        let json = #"""
            {"flows":[],"staticPlaylists":[
              {"id":"s1","name":"Top Australia","ownerUserId":1,"updatedAt":"2026-12-14T08:30:00.000Z",
               "importSource":{"provider":"deezer-playlist","externalId":"1313616925","syncEnabled":true,"syncIntervalHours":24}},
              {"id":"s2","name":"Top Worldwide","ownerUserId":1,"updatedAt":1797000000000,
               "importSource":{"provider":"deezer-playlist","externalId":3155776842,"syncEnabled":1}},
              {"id":"s3","name":"Odd","ownerUserId":1,"updatedAt":true,
               "importSource":{"provider":"deezer-playlist","externalId":"12a4","syncEnabled":"true"}},
              {"id":"s4","name":"Long","ownerUserId":1,"updatedAt":"later",
               "importSource":{"provider":"deezer-playlist","externalId":"123456789012345678901","syncEnabled":false}},
              {"id":"s5","name":"Top Rap","ownerUserId":1,"sourceName":"Charts","importSource":null}]}
            """#
        let lists = try AurralStatus.decode(Data(json.utf8)).sharedPlaylists
        try #require(lists.map(\.id) == ["s1", "s2", "s3", "s4", "s5"])
        #expect(lists[0].importExternalId == "1313616925" && lists[0].syncEnabled)
        #expect(lists[0].updatedAt == ISO8601DateFormatter().date(from: "2026-12-14T08:30:00Z"))
        #expect(lists[1].importExternalId == "3155776842", "a whole number reads as its digits")
        #expect(!lists[1].syncEnabled, "only a JSON true")
        #expect(lists[1].updatedAt == Date(timeIntervalSince1970: 1_797_000_000))
        #expect(lists[2].importExternalId == nil && !lists[2].syncEnabled && lists[2].updatedAt == nil)
        #expect(lists[3].importExternalId == nil, "more than 20 digits is no chart")
        #expect(!lists[3].syncEnabled && lists[3].updatedAt == nil)
        #expect(lists[4].importExternalId == nil && !lists[4].syncEnabled && lists[4].importProvider == nil)
    }
}
