import Foundation
import Testing
import LidarrKit
import MagpieCore
@testable import Requests

/// Round 30 E (owner, 2026-11-30, item 9; D420): "Clean up Requests and Finds" runs the per-row paths back to back, one at
/// a time, each from a fresh read: Stop looking (`cancel`), Not for me (`notForMeCheck`, then `notForMe` with the dialog's
/// permanent wording) and Remove (`forget`). The app's sequence is `AppModel.runCleanUp`; here the same calls run against
/// `FakeLidarr`, so every write is seen: each went through `LidarrWriteGate` (its change log has every one), only Magpie's
/// find inside the Finds folder is let go, and nothing of a kept find is touched. No new write shape.
@Suite struct CleanUpSequenceTests {
    /// Each write the server saw, as "METHOD path".
    static func writePaths(_ h: Harness, after before: Int) -> [String] {
        h.server.writes.dropFirst(before).map { "\($0.httpMethod!) \($0.url!.path.replacingOccurrences(of: "/lidarr/api/v1/", with: ""))" }
    }

    /// The app's sequence (D420): stops, let-gos (asked first, permanent only if the dialog said so), then every finished
    /// request forgotten, and (the app's follow-up) each one stopped or let go once its own clean-up has finished, while
    /// the runner's poll runs. Returns how many couldn't be done.
    static func cleanUp(_ h: Harness, permanentSaid: Bool) async -> Int {
        var failed = 0
        for r in await h.runner.requests where !r.state.isTerminal && r.state != .ready {
            await h.runner.cancel(r.id)
        }
        for r in await h.runner.requests where r.state == .ready && r.isFind {
            guard await h.request(r.id)?.state == .ready else { continue }   // let go with its release meanwhile
            do {
                let check = try await h.runner.notForMeCheck(r.id)
                guard !check.permanent || permanentSaid else { failed += 1; continue }
                _ = try await h.runner.notForMe(r.id, permanentConfirmed: check.permanent)
            } catch {
                failed += 1
            }
        }
        for pass in 0..<6 {   // the app's follow-up: its poll every few seconds, for a while
            if pass > 0 { h.clock.advance(600) }
            await h.runner.tick()
            for r in await h.runner.requests where r.canBeRemoved && !r.isLibraryTrial {
                await h.runner.forget(r.id)
            }
        }
        return failed
    }

    @Test func aReadyFindIsLetGoThroughTheGateAndTheListClears() async throws {
        let h = await Harness(setup: Harness.findsSetup)
        let id = try await NotForMeTests.readyFind(h)
        let before = h.server.writes.count
        let logged = await h.gate.changeLog().count

        #expect(await Self.cleanUp(h, permanentSaid: false) == 0)

        let paths = Self.writePaths(h, after: before)
        #expect(paths == ["DELETE trackfile/bulk", "PUT album/monitor", "DELETE artist/42"], "Not for me's own writes: \(paths)")
        let log = await h.gate.changeLog().dropFirst(logged).filter { $0.method != "NOTE" }
        #expect(log.count >= paths.count, "every write is in the gate's change log")
        #expect(h.server.with { $0.deletedArtists } == [42], "only the artist Magpie added into the Finds folder")
        #expect(await h.request(id) == nil, "let go, then forgotten once its clean-up finished")
        #expect(await h.runner.requests.isEmpty)
    }

    /// The dialog didn't say the files go for good, and the recycle bin is unset: nothing is deleted.
    @Test func aPermanentDeleteTheDialogDidntSayIsNotDone() async throws {
        let h = await Harness(setup: Harness.findsSetup)
        let id = try await NotForMeTests.readyFind(h)
        h.server.with { $0.recycleBin = "" }
        let before = h.server.writes.count
        #expect(await Self.cleanUp(h, permanentSaid: false) == 1)
        #expect(Self.writePaths(h, after: before).isEmpty)
        #expect(await h.request(id)?.state == .ready, "still listed")
    }

    @Test func aKeptFindIsNeverTouched() async throws {
        let h = await Harness(setup: Harness.findsSetup)
        let id = try await KeepTests.readyFind(h)
        h.library.state.withLock { $0.mainSongs[recSingleAndAlbum] = KeepTests.mainSong }
        #expect(try await h.runner.keep(id) == .moved)
        await h.runner.tick()
        let before = h.server.writes.count

        _ = await Self.cleanUp(h, permanentSaid: true)

        #expect(!Self.writePaths(h, after: before).contains { $0.hasPrefix("DELETE") }, "nothing of the kept find is deleted")
        #expect(h.server.with { $0.deletedArtists }.isEmpty)
        let r = await h.request(id)
        #expect(r == nil || r?.state == .kept, "kept: at most its row leaves the list")
    }

    @Test func withChangesOffNothingIsWritten() async throws {
        let h = await Harness(setup: Harness.findsSetup)
        let id = try await NotForMeTests.readyFind(h)
        await h.gate.setEnabled(false)
        let before = h.server.writes.count
        #expect(await Self.cleanUp(h, permanentSaid: true) == 1)
        #expect(h.server.writes.count == before)
        #expect(await h.request(id)?.state == .ready, "the find stays")
    }

    /// A request on its way: Stop looking, its own clean-up (Magpie's monitor undone, the artist it added removed), then
    /// forgotten.
    @Test func aRequestOnItsWayIsStoppedThenForgotten() async throws {
        let h = await Harness(setup: Harness.findsSetup)
        let id = try await StoppedFindTests.searchingFind(h)
        h.server.with { s in for i in s.albums.indices where s.albums[i].id != 50 { s.albums[i].monitored = false } }
        let before = h.server.writes.count
        #expect(await Self.cleanUp(h, permanentSaid: false) == 0)
        #expect(Self.writePaths(h, after: before) == ["PUT album/monitor", "DELETE artist/42"])
        #expect(await h.request(id) == nil)
    }
}
