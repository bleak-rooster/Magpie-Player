import DesignSystem
import Foundation
import MagpieCore
import MagpieTestSupport
import os
import Playback
import SwiftUI
import Testing
import UIKit
@testable import Magpie

/// Round 30 A fix round 1 (review I1; owner item 12, D400): every row of the queue, in Up Next and in the rest, sees the
/// queue's edit state: active while editing, inactive after Done, including after Up Next's head moves up to Now playing
/// mid-edit and after Edit, Done, Edit, Done in quick succession. Each row reports the `editMode` it sees
/// (`QueueEditProbe`); Edit and Done go through the queue's own toggle (a test-only notification).
@MainActor @Suite(.serialized) final class QueueEditAppTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "QueueEditAppTests-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let suite = "QueueEditAppTests.\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suite)!
    let seen = OSAllocatedUnfairLock(initialState: [UUID: (section: String, mode: EditMode)]())
    var window: UIWindow?

    deinit {
        store.clear()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    static func song(_ id: String) -> Song { Song(id: id, title: "Song \(id)", artist: "Low", album: "B", duration: 200) }

    /// A song playing, 3 in Up Next and 5 after them, in the queue sheet on a tall window (every row drawn).
    func queueOnScreen() throws -> AppModel {
        let transport = MockTransport()
        let model = AppModel(store: store, lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(),
                             matchIndexDirectory: nil, dataDirectory: tmp, transport: transport, probeTransport: transport,
                             engine: FakeEngine(), defaults: defaults, systemNowPlaying: false, notifications: false,
                             network: FakeNetwork(.wifi), audioFetcher: FakeFetcher())
        model.player.play((0...5).map { Self.song("r\($0)") }, startAt: 0)
        model.player.playNext((1...3).map { Self.song("u\($0)") })
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 2400)
        let seen = self.seen
        window.rootViewController = UIHostingController(rootView: QueueView()
            .environment(model)
            .magpieTheme(Theme())
            .environment(\.queueEditProbe, QueueEditProbe { id, section, mode in
                seen.withLock { $0[id] = (section, mode) }
            }))
        window.isHidden = false
        self.window = window
        return model
    }

    /// The rows in the queue now (Up Next and the rest), each with the edit state it last reported.
    func rows(_ model: AppModel) -> [(id: UUID, section: String, mode: EditMode?)] {
        let all = seen.withLock { $0 }
        return model.player.queue.upcoming.map { entry in (entry.id, all[entry.id]?.section ?? "-", all[entry.id]?.mode) }
    }

    func describe(_ model: AppModel) -> String {
        rows(model).map { "\($0.section):\($0.mode.map { "\($0)" } ?? "nil")" }.joined(separator: ", ")
    }

    func everyRow(_ model: AppModel, is mode: EditMode) -> Bool {
        let rows = rows(model)
        return !rows.isEmpty && rows.allSatisfy { $0.mode == mode }
    }

    /// Polls every 20 ms for up to 3 s.
    func eventually(_ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(3)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        return condition()
    }

    /// Presses Edit or Done: the queue's own toggle (`toggleEdit`), through its test-only notification. A short turn of
    /// the main actor follows, as between two taps.
    func press(_ label: String) async {
        NotificationCenter.default.post(name: .queueToggleEditForTests, object: nil)
        for _ in 0..<5 { await Task.yield() }
    }

    @Test func editThenDoneEveryRowFollows() async throws {
        let model = try queueOnScreen()
        defer { window?.isHidden = true }
        #expect(await eventually { everyRow(model, is: .inactive) }, "\(describe(model))")
        #expect(rows(model).filter { $0.section == "upNext" }.count == 3)
        await press("Edit")
        #expect(await eventually { everyRow(model, is: .active) }, "editing: \(describe(model))")
        await press("Done")
        #expect(await eventually { everyRow(model, is: .inactive) }, "after Done: \(describe(model))")
    }

    @Test func upNextHeadPromotedMidEdit() async throws {
        let model = try queueOnScreen()
        defer { window?.isHidden = true }
        #expect(await eventually { everyRow(model, is: .inactive) }, "\(describe(model))")
        await press("Edit")
        #expect(await eventually { everyRow(model, is: .active) }, "editing: \(describe(model))")
        model.player.next()   // Up Next's head becomes Now playing; Up Next shrinks
        #expect(model.player.queue.upNext.count == 2)
        #expect(await eventually { everyRow(model, is: .active) }, "after next, editing: \(describe(model))")
        model.player.next()
        model.player.next()   // Up Next empties while editing
        #expect(model.player.queue.upNext.isEmpty)
        #expect(await eventually { everyRow(model, is: .active) }, "Up Next emptied, editing: \(describe(model))")
        await press("Done")
        #expect(await eventually { everyRow(model, is: .inactive) }, "after Done: \(describe(model))")
    }

    @Test func editDoneEditDoneQuickly() async throws {
        let model = try queueOnScreen()
        defer { window?.isHidden = true }
        #expect(await eventually { everyRow(model, is: .inactive) }, "\(describe(model))")
        await press("Edit")
        await press("Done")
        await press("Edit")
        await press("Done")
        #expect(await eventually { everyRow(model, is: .inactive) }, "after the last Done: \(describe(model))")
        // And it stays so: sampled every 20 ms for half a second.
        var stayed = true
        let until = Date().addingTimeInterval(0.5)
        while Date() < until {
            if !everyRow(model, is: .inactive) { stayed = false }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(stayed, "settled: \(describe(model))")
    }
}
