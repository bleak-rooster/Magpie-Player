import AurralKit
import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import Testing
@testable import Magpie

/// Round 40 A2 fix round 1 (D594): a status that isn't the user's whole list makes nothing (I1); one migration run at a
/// time, each entry taken fresh, sharing D319's one send guard (I2); "Making it live…" only once something went (I3);
/// the owner's answer saved only after the entries (M1).
@MainActor @Suite(.serialized) final class LiveChartMakingTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "LiveChartMakingTests-\(UUID().uuidString)")
    let nav = DiscoverNavidrome()
    let transport: LiveChartRouting
    let device: LiveChartDevice
    let other: LiveChartDevice

    init() {
        transport = LiveChartRouting(dataDirectory: root)
        device = LiveChartDevice(root: root, transport: transport, navidrome: transport.navidrome, nav: nav)
        other = LiveChartDevice(root: root, transport: transport, navidrome: transport.navidrome, nav: nav)
    }

    deinit {
        device.clear()
        other.clear()
        try? FileManager.default.removeItem(at: root)
    }

    var aurral: StubAurral { transport.aurral }
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var writes: [String] { transport.writes.map(\.write) }
    private var deletes: [String] { writes.filter { $0.hasPrefix("DELETE") } }
    private var worldwideAdds: [String] { writes.filter { $0.hasSuffix("/\(StubAurralDiscover.worldwideChart)/library") } }

    private func model(_ on: LiveChartDevice? = nil, v3: Bool = true) async throws -> AppModel {
        if v3 { aurral.useAurral3() } else { aurral.useAurral213() }
        aurral.setSyncedCreationDelay(reads: 0)
        aurral.setDeleteDelay(reads: 0)
        return try await (on ?? device).signedIn(aurral: aurral, now: start)
    }

    private func settle(_ model: AppModel) async {
        for _ in 0..<5 { await model.readStatusAndSettleLiveCharts() }
    }

    /// An old chart flow (the top 10), listed and confirmed, so Refresh now goes for it too.
    private func oldWorldwide(_ model: AppModel) async throws -> String {
        let page = try await model.chartPage(.worldwide)
        let flow = try await model.createChartFlow(page, count: 10)
        await model.readStatusAndSettleLiveCharts()
        _ = await model.checkChartFlow(page)
        #expect(model.chartFlow(for: .worldwide)?.confirmed == true)
        return flow.playlistId
    }

    /// Two charts whose old playlists are gone from the server, their entries left from an hour ago: both want an add.
    private func twoEntries(_ model: AppModel) -> Bool {
        let sent = start.addingTimeInterval(-3600)
        return model.aurralFeeds.setLiveChartBook(LiveChartBook(migration: [
            "a-old": .init(chartKey: "country:AU", oldId: "a-old", sentAt: sent),
            "b-old": .init(chartKey: "worldwide", oldId: "b-old", sentAt: sent)]))
    }

    // MARK: - I1

    @Test func partialStatusMakesNothing() async throws {
        for (on, v3) in [(device, true), (other, false)] {
            let model = try await model(on, v3: v3)
            defer { model.signOut() }
            let page = try await model.chartPage(.worldwide)
            let before = writes
            transport.partialStatus(true)
            await #expect(throws: AurralError.decoding) { _ = try await model.makeLive(page) }
            #expect(writes == before, "nothing sent (Aurral 3: \(v3))")
            #expect(model.aurralFeeds.liveChartBook == LiveChartBook() && model.chartFlow(for: .worldwide) == nil)
            #expect(model.liveChartsMadeHere.isEmpty, "nothing saved")
            #expect(model.liveChartProgress(for: .worldwide) == .failed)
            #expect(!model.discover.needsSignIn, "R40 A3 (m2): a partial status is no server fault (noted as nothing)")
            #expect(model.canMakeLive(.worldwide), "try again")
            transport.partialStatus(false)
            _ = try await model.makeLive(page)
            #expect(writes.count == before.count + 1)
            await settle(model)
            let live = try #require(model.liveChart(for: .worldwide))
            aurral.removeSharedPlaylist(id: live.playlistId)
        }
    }

    @Test func offerNeedsTheWholeLists() async throws {
        let model = try await model()
        defer { model.signOut() }
        _ = try await oldWorldwide(model)
        #expect(model.liveChartMigrationOffer != nil)
        var cut = try #require(model.discover.status)
        cut.listsComplete = false
        model.noteStatus(cut)
        #expect(model.liveChartMigrationOffer == nil)
        await model.acceptLiveChartMigration()
        #expect(model.liveChartConsent == nil && model.aurralFeeds.liveChartBook.migration.isEmpty && deletes.isEmpty)
    }

    // MARK: - I2

    @Test(.timeLimit(.minutes(1))) func overlappingRunsSendOneAdd() async throws {
        let model = try await model()
        defer { model.signOut(); transport.holdWrites(false) }
        let status = try #require(model.discover.status)
        try #require(twoEntries(model))
        transport.holdWrites(true)
        let first = Task { await model.runLiveChartMigrations(status) }
        #expect(await liveEventually { self.transport.heldCount == 1 }, "the first add is on its way")
        let second = Task { await model.runLiveChartMigrations(status) }
        _ = await liveEventually(0.5) { self.transport.heldCount == 2 }
        transport.holdWrites(false)
        await first.value
        await second.value
        #expect(worldwideAdds.count == 1)
        await settle(model)
        #expect(worldwideAdds.count == 1)
        #expect(model.aurralFeeds.liveChartBook.migration["b-old"]?.step == .done, "no older step written back")
    }

    /// Make a live playlist while a status read's run is going: the tap waits its turn and the chart is added once.
    @Test(.timeLimit(.minutes(1))) func tapDuringARunSendsOneAdd() async throws {
        let model = try await model()
        defer { model.signOut(); transport.holdWrites(false) }
        let page = try await model.chartPage(.worldwide)
        let status = try #require(model.discover.status)
        try #require(twoEntries(model))
        transport.holdWrites(true)
        let run = try #require(model.afterLiveChartStatusRead(status))
        #expect(await liveEventually { self.transport.heldCount == 1 })
        let tap = Task { try await model.makeLive(page) }
        _ = await liveEventually(0.5) { self.transport.heldCount == 2 }
        transport.holdWrites(false)
        await run.value
        #expect(try await tap.value == .migrating)
        await settle(model)
        #expect(worldwideAdds.count == 1)
        #expect(model.liveChart(for: .worldwide)?.keeper == .server)
    }

    /// A Refresh now is sending the old flow: it isn't deleted under it, nothing is marked, and the next read migrates it.
    @Test(.timeLimit(.minutes(1))) func aFlowBeingSentWaits() async throws {
        let model = try await model()
        defer { model.signOut(); transport.holdWrites(false) }
        let old = try await oldWorldwide(model)
        let page = try await model.chartPage(.worldwide)
        aurral.setWorldwideChartOffset(3)
        transport.holdWrites(true)
        let refresh = Task { try await model.refreshChartFlow(.worldwide) }
        #expect(await liveEventually { self.transport.heldCount == 1 }, "Refresh now is sending")
        var accepted = false
        let accept = Task { await model.acceptLiveChartMigration(); accepted = true }
        #expect(await liveEventually { accepted || self.transport.heldCount == 2 })
        #expect(deletes.isEmpty, "never deleted while it is being sent")
        try #require(accepted)
        let entry = try #require(model.aurralFeeds.liveChartBook.migration[old])
        #expect(entry.step == .removing && entry.sentAt == nil, "nothing marked")
        #expect(model.liveChartProgress(for: .worldwide) == nil, "only waiting (I3)")
        await #expect(throws: AurralError.runActive, "no step started, so not .migrating (I3)") {
            _ = try await model.makeLive(page)
        }
        // R40 A3 (m1): busy isn't a failure: no "Couldn't make it live just now", the screen says to try again when it's done.
        #expect(model.liveChartProgress(for: .worldwide) == nil && deletes.isEmpty)
        #expect(model.canMakeLive(.worldwide), "try again when it's done")
        transport.holdWrites(false)
        _ = try await refresh.value
        await accept.value
        await settle(model)
        #expect(deletes == ["DELETE /api/playlists/static-playlists/\(old)"] && worldwideAdds.count == 1)
        #expect(model.liveChart(for: .worldwide)?.keeper == .server && model.liveChartProgress(for: .worldwide) == nil)
        #expect(model.chartFlowsSending.isEmpty)
    }

    /// Fix round 1 (M3, D600): when nothing could go and the old flow isn't being sent (here: its step is marked as sent
    /// after this status was read, so it waits for a newer one), that is a failure with the failure's words, not "a
    /// refresh is already under way" (only for a flow really being sent: `aFlowBeingSentWaits`).
    @Test func nothingSentAndNotBusyIsAFailure() async throws {
        let model = try await model()
        defer { model.signOut() }
        let old = try await oldWorldwide(model)
        let page = try await model.chartPage(.worldwide)
        let ahead = start.addingTimeInterval(3600)
        #expect(model.aurralFeeds.setLiveChartBook(LiveChartBook(migration: [
            old: .init(chartKey: "worldwide", oldId: old, sentAt: ahead)])))
        let before = writes
        await #expect(throws: AurralError.aurralChanged) { _ = try await model.makeLive(page) }
        #expect(writes == before && model.chartFlowsSending.isEmpty)
        #expect(model.liveChartProgress(for: .worldwide) == .failed, "a failure, with Make a live playlist to try again")
        #expect(LiveChartWords.makeMessage(for: AurralError.aurralChanged).text == LiveChartCopy.makeFailed)
    }

    /// While its delete is going the old flow is held, so Refresh now is refused; a delete that fails lets it go.
    @Test(.timeLimit(.minutes(1))) func theDeleteHoldsTheFlow() async throws {
        let model = try await model()
        defer { model.signOut(); transport.holdWrites(false) }
        let old = try await oldWorldwide(model)
        transport.fail(["/static-playlists/\(old)"])
        transport.holdWrites(true)
        let accept = Task { await model.acceptLiveChartMigration() }
        #expect(await liveEventually { self.transport.heldCount == 1 }, "the delete is on its way")
        try #require(model.chartFlowsSending.contains(old))
        await #expect(throws: AurralError.runActive) { _ = try await model.refreshChartFlow(.worldwide) }
        transport.holdWrites(false)
        await accept.value
        #expect(model.chartFlowsSending.isEmpty, "let go on a failure too")
    }

    // MARK: - I3

    @Test(.timeLimit(.minutes(1))) func makingOnlyOnceTheAddWasTaken() async throws {
        let model = try await model()
        defer { model.signOut(); transport.holdWrites(false) }
        aurral.setSyncedCreationDelay(reads: 3)
        let page = try await model.chartPage(.worldwide)
        transport.holdWrites(true)
        let tap = Task { try await model.makeLive(page) }
        #expect(await liveEventually { self.transport.heldCount == 1 })
        #expect(model.liveChartProgress(for: .worldwide) == nil, "not taken yet")
        #expect(!model.canMakeLive(.worldwide), "one tap at a time")
        await #expect(throws: AurralError.runActive) { _ = try await model.makeLive(page) }
        #expect(model.liveChartProgress(for: .worldwide) == nil, "the second tap isn't a failure")
        transport.holdWrites(false)
        guard case .adding = try await tap.value else { Issue.record("not added"); return }
        #expect(model.liveChartProgress(for: .worldwide) == .making && !model.canMakeLive(.worldwide))
        await settle(model)
        #expect(model.liveChart(for: .worldwide) != nil && model.liveChartProgress(for: .worldwide) == nil)
        #expect(worldwideAdds.count == 1)
    }

    /// A chart flow taken but not listed yet (2.13 queues it) is being made: a second tap never makes another.
    @Test func secondTapBeforeItIsListedMakesNoSecond() async throws {
        let model = try await model(v3: false)
        defer { model.signOut() }
        aurral.setSyncedCreationDelay(reads: 50)
        let page = try await model.chartPage(.worldwide)
        guard case .created = try await model.makeLive(page) else { Issue.record("not created"); return }
        let sent = writes
        #expect(model.liveChartProgress(for: .worldwide) == .making)
        await #expect(throws: AurralError.runActive) { _ = try await model.makeLive(page) }
        #expect(writes == sent)
        // Never listed: not "Making it live…" for ever.
        model.aurralFeeds.now = { [start] in start.addingTimeInterval(AppModel.addFlowSetUpLimit + 1) }
        #expect(model.liveChartProgress(for: .worldwide) == nil && model.canMakeLive(.worldwide))
    }

    @Test func aWaitingEntryIsNotMaking() async throws {
        let model = try await model()
        defer { model.signOut() }
        var entry = LiveChartMigration.Entry(chartKey: "worldwide", oldId: "b-old")
        #expect(model.aurralFeeds.setLiveChartBook(LiveChartBook(migration: ["b-old": entry])))
        #expect(model.liveChartProgress(for: .worldwide) == nil && model.canMakeLive(.worldwide))
        for step in [LiveChartMigration.Step.removing, .adding] {
            entry.step = step
            entry.sentAt = start
            #expect(model.aurralFeeds.setLiveChartBook(LiveChartBook(migration: ["b-old": entry])))
            #expect(model.liveChartProgress(for: .worldwide) == .making)
        }
        model.aurralFeeds.now = { [start] in start.addingTimeInterval(AppModel.addFlowSetUpLimit + 1) }
        #expect(model.liveChartProgress(for: .worldwide) == nil, "never for ever")
    }

    // MARK: - M1

    /// The entries couldn't be saved: the answer isn't either, so the old playlists are offered again.
    @Test func anAnswerThatCouldntBeSavedIsAskedAgain() async throws {
        let model = try await model()
        defer { model.signOut() }
        let old = try await oldWorldwide(model)
        let walker = FileManager.default.enumerator(at: device.tmp, includingPropertiesForKeys: nil)
        let file = try #require((walker?.allObjects as? [URL] ?? []).first {
            $0.pathExtension == "json" && ((try? Data(contentsOf: $0)).map { LiveChartRouting.book(in: $0) != nil } ?? false)
        })
        let folder = file.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
        await model.acceptLiveChartMigration()
        #expect(model.liveChartConsent == nil)
        #expect(model.liveChartMigrationOffer?.items.map(\.playlistId) == [old], "offered again")
        #expect(deletes.isEmpty && model.aurralFeeds.liveChartBook.migration.isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
        await model.acceptLiveChartMigration()
        #expect(model.liveChartConsent == .accepted && deletes.count == 1)
    }
}
