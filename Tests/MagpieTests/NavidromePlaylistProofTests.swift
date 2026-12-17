import AurralKit
import Foundation
import MagpieCore
import Testing
@testable import Magpie

/// Round 41 A3 (owner, 2026-12-16; plan decision 25; D608): a playlist gets suggestions only when it is KNOWN not to be
/// Aurral's. Anything unknown stays off.
@MainActor @Suite(.serialized) struct NavidromePlaylistProofTests {
    typealias Proof = NavidromePlaylistProof

    @Test func unknownStaysOff() async throws {
        // The pure rule: no file read, or the Aurral read not done, is off.
        #expect(!Proof.allowed(id: "p", file: .unknown, aurralIds: [], aurralConnected: false, aurralRead: false))
        #expect(!Proof.allowed(id: "p", file: .none, aurralIds: [], aurralConnected: true, aurralRead: false))
        #expect(Proof.allowed(id: "p", file: .none, aurralIds: [], aurralConnected: true, aurralRead: true))
        #expect(Proof.allowed(id: "p", file: .none, aurralIds: [], aurralConnected: false, aurralRead: false))
        // End to end: Navidrome's list doesn't send the path, or can't be read: off, and no suggestion is asked for.
        let rig = SuggestionsRig()
        let model = try await rig.signedIn()
        rig.playlist("pl1", songs: ["s1", "s2"], path: nil)
        #expect(await model.playlistSuggestionsProven("pl1") == false)
        rig.playlist("pl2", songs: ["s1"], path: "")
        #expect(await model.playlistSuggestionsProven("pl2") == true)
        #expect(await model.playlistSuggestionsProven("not-in-the-list") == false)
        rig.paths.withLock { $0["pl3"] = "/music/mine.m3u" }
        #expect(await model.playlistSuggestionsProven("pl3") == true)
        #expect(rig.am.requests.isEmpty, "proving a playlist asks AudioMuse-AI nothing")
    }

    @Test func aurralPathStaysOffWithoutAurral() async throws {
        for path in ["/music/_playlists/Daily.m3u", "/data/aurral-weekly-flow/x.m3u", #"C:\music\_Playlists\x.m3u"#,
                     "/a/AURRAL-WEEKLY-FLOW/b.m3u"] {
            #expect(Proof.isAurralPath(path), "\(path)")
            #expect(!Proof.allowed(id: "p", file: .at(path), aurralIds: [], aurralConnected: false, aurralRead: false))
        }
        for path in ["/music/playlists/mine.m3u", "/music/my_playlists_backup.m3u", "/x/_playlists_old/a.m3u"] {
            #expect(!Proof.isAurralPath(path), "\(path)")
        }
        // Aurral isn't connected in Magpie at all: the file path alone keeps it off.
        let rig = SuggestionsRig()
        let model = try await rig.signedIn()
        #expect(!model.aurralSetUp)
        rig.playlist("pl1", songs: ["s1"], path: "/music/_playlists/Daily.m3u")
        #expect(await model.playlistSuggestionsProven("pl1") == false)
    }

    @Test func ownAurralPlaylistPlacedInPlaylistsStaysOff() async throws {
        // The user's own Aurral playlist shown in Playlists is Aurral's all the same: the FULL set decides, not the
        // placed one. A file path that looks ordinary doesn't rescue it.
        let rig = SuggestionsRig()
        let model = try await rig.signedIn()
        model.discover.connection = AurralConnection(base: URL(string: "https://aurral.example")!, username: "jordan")
        let scope = try #require(model.navidromeScope)
        rig.playlist("own-flow", songs: ["s1"], path: "")
        rig.playlist("fine", songs: ["s1"], path: "")
        model.appDefaults.set(["own-flow"], forKey: AppModel.discoverPlaylistsKey(scope))   // Aurral's, as last read
        #expect(model.suggestionAurralIds.contains("own-flow"))
        #expect(await model.playlistSuggestionsProven("own-flow") == false)
        #expect(await model.playlistSuggestionsProven("fine") == true, "the saved read counts as read")
        // Others' items and old copies are Aurral's too.
        model.appDefaults.set(["old": "x"], forKey: AppModel.discoverLeftoversKey(scope))
        #expect(model.suggestionAurralIds.contains("old"))
        // Aurral connected and never read for this account: unknown, off.
        model.appDefaults.removeObject(forKey: AppModel.discoverPlaylistsKey(scope))
        #expect(model.aurralPlaylistsRead == false)
        #expect(await model.playlistSuggestionsProven("fine") == false)
    }

    /// Security review M2, M3.
    @Test func statusAloneIsNotARead_andAFilesPlaylistHasNoPlus() async throws {
        let rig = SuggestionsRig()
        let model = try await rig.signedIn()
        model.discover.connection = AurralConnection(base: URL(string: "https://aurral.example")!, username: "jordan")
        rig.playlist("fine", songs: ["s1"], path: "")
        rig.playlist("file", songs: ["s1"], path: "/music/playlists/mine.m3u")
        model.discover.status = AurralStatus(flows: [])
        #expect(!model.aurralPlaylistsRead, "Aurral answered, but nothing is matched yet")
        #expect(await model.playlistSuggestionsProven("fine") == false)
        model.appDefaults.set([String](), forKey: AppModel.discoverPlaylistsKey(try #require(model.navidromeScope)))
        #expect(await model.playlistSuggestionsProven("fine") && !model.suggestionsState.fileSynced.contains("fine"))
        #expect(await model.playlistSuggestionsProven("file") && model.suggestionsState.fileSynced.contains("file"))
    }
}
