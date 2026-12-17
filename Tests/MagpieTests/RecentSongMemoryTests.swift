import AudioMuseKit
import Foundation
import Testing
@testable import Magpie

/// Round 41 A4 (plan decision 20; D618): the songs started lately.
@MainActor @Suite(.serialized) struct RecentSongMemoryTests {
    @Test func perAccountAndBounded() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "RecentSongMemoryTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var memory = RecentSongMemory(now: start)
        for n in 0..<250 { memory.note("s\(n)", now: start.addingTimeInterval(Double(n) * 60)) }
        #expect(memory.plays.count == 200 && memory.plays.first?.id == "s50" && memory.plays.last?.id == "s249")
        let store = RecentSongStore(root: root, scope: "one")
        store.save(memory)
        let later = start.addingTimeInterval(250 * 60)
        #expect(store.load(now: later) == memory, "kept over a relaunch")
        #expect(RecentSongStore(root: root, scope: "two").load(now: later).plays.isEmpty, "another account's own")
        // A day after s100 started, it and the ones before are forgotten.
        let next = start.addingTimeInterval(24 * 60 * 60 + 100 * 60 + 1)
        #expect(store.load(now: next).plays.first?.id == "s101")
        try Data("not a list".utf8).write(to: store.url)
        #expect(store.load(now: later).plays.isEmpty)
    }

    @Test func survivesARelaunchAndGoesWithTheAccount() async throws {
        let rig = KeepPlayingRig()
        let model = try await rig.signedIn()
        let scope = try #require(model.navidromeScope)
        model.play(KeepPlayingRig.songs(1...12), startAt: 0)
        rig.sounds()
        await rig.keeper.settle()
        rig.songEnds()
        rig.sounds()
        await rig.keeper.settle()
        rig.songEnds()   // the queue moves to s3, and no sound comes: it hasn't been played
        await rig.keeper.settle()
        let file = RecentSongStore(root: rig.tmp, scope: scope)
        #expect(file.load(now: rig.clock).plays.map(\.id) == ["s1", "s2"])

        // A new launch: what was just heard isn't lined up, however well it fits.
        model.player.play([], startAt: 0)
        let again = rig.launch()
        try await again.signIn(urls: [KeepPlayingRig.home], username: "admin", password: "pw")
        rig.connect()
        #expect(again.keepPlaying.isOn)
        rig.know(["s1", "s2"] + KeepPlayingRig.ids("x", 1...60), of: "s30")
        again.play(KeepPlayingRig.songs(30...30), startAt: 0)
        await rig.keeper.settle()
        #expect(rig.upcoming.count == 10 && !rig.upcoming.contains("s1") && !rig.upcoming.contains("s2"))

        again.signOut()
        await rig.keeper.settle()
        #expect(!FileManager.default.fileExists(atPath: file.url.path))
    }

    @Test func nothingIsKeptWithoutAConnection() async throws {
        let rig = KeepPlayingRig()
        let model = try await rig.signedIn(connected: false)
        model.play(KeepPlayingRig.songs(1...2), startAt: 0)
        await rig.keeper.settle()
        let file = RecentSongStore(root: rig.tmp, scope: try #require(model.navidromeScope))
        #expect(!FileManager.default.fileExists(atPath: file.url.path))
        #expect(rig.asked.isEmpty && rig.keeper.line == nil)
        model.signOut()
    }
}
