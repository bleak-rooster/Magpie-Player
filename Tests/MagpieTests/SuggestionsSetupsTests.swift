import AudioMuseKit
import Foundation
import MagpieCore
import Testing
@testable import Magpie

/// Round 41 A3 (D608): the four setups, each with and without AudioMuse-AI. Without it nothing new shows; Aurral's own
/// playlists and songs never get suggestions or seed any.
@MainActor @Suite(.serialized) struct SuggestionsSetupsTests {
    @Test func allSetups() async throws {
        for withAurral in [false, true] {
            for withLidarr in [false, true] {
                for connected in [false, true] {
                    let rig = SuggestionsRig()
                    let model = try await rig.signedIn(connected: connected)
                    let scope = try #require(model.navidromeScope)
                    if withAurral {
                        model.discover.connection = AurralConnection(base: URL(string: "https://aurral.example")!, username: "jordan")
                        model.appDefaults.set(["flow-1"], forKey: AppModel.discoverPlaylistsKey(scope))
                    }
                    if withLidarr { model.lidarr = LidarrConnection(base: URL(string: "http://127.0.0.1:8686")!, apiKey: "k") }
                    let label = "aurral \(withAurral) lidarr \(withLidarr) muse \(connected)"
                    let own = rig.playlist("own", songs: ["s1", "s2"])
                    rig.playlist("flow-1", songs: ["s1"], path: "")
                    rig.similar(SuggestionsRig.ids(10...60), of: ["s1", "s2"])
                    #expect(model.suggestionsOffered == connected, "\(label)")
                    #expect(model.smartPlaylistAvailable(for: rig.songs(["s1"])[0]) == connected, "\(label)")
                    _ = await model.startSuggestions(for: own, songs: rig.songs(["s1", "s2"]))
                    let entry = model.suggestionEntry(for: "own")
                    await entry.settle()
                    if connected {
                        #expect(entry.phase == .ready && entry.songs.count == 8, "\(label)")
                        if withAurral { #expect(await model.playlistSuggestionsProven("flow-1") == false, "\(label)") }
                    } else {
                        #expect(entry.phase == .idle && rig.am.requests.isEmpty, "\(label): nothing is asked without it")
                    }
                }
            }
        }
        // Aurral only: no Navidrome library, so none of it.
        let rig = SuggestionsRig()
        let model = try await rig.signedIn()
        #expect(model.suggestionsOffered)
    }
}
