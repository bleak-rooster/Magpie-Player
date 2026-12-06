import Foundation
import MagpieCore
import SwiftUI
import Testing
import UIKit
@testable import Magpie

/// Round 32 I3 (owner, 2026-12-06; iPad design critique M4, D496): in a regular-width window Settings, the Queue and
/// Song info open page-sized (bigger than the default form-sized sheet), so their summaries don't truncate at
/// accessibility sizes; in a compact window (every iPhone) they open exactly as a plain sheet does.
@MainActor @Suite(.serialized) struct TallSheetTests {
    private func makeModel(_ defaults: UserDefaults) -> AppModel {
        AppModel(store: SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)")),
                 matchIndexDirectory: nil, dataDirectory: nil, engine: FakeEngine(), defaults: defaults,
                 systemNowPlaying: false, notifications: false)
    }

    /// The size the sheet `content` opens at over a window of the screen's size.
    private func presentedSize(_ content: some View, model: AppModel) async throws -> CGSize {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.screen.bounds
        let root = UIViewController()
        window.rootViewController = root
        window.isHidden = false
        defer { window.isHidden = true }
        let sheet = UIHostingController(rootView: Color.clear.sheet(isPresented: .constant(true)) { content }
            .environment(model))
        root.addChild(sheet)
        root.view.addSubview(sheet.view)
        sheet.view.frame = root.view.bounds
        sheet.didMove(toParent: root)
        #expect(await eventually { sheet.presentedViewController != nil }, "the sheet opened")
        let presented = try #require(sheet.presentedViewController)
        var size = CGSize.zero
        // Settled: the same size twice in a row.
        _ = await eventually {
            let now = presented.view.frame.size
            defer { size = now }
            return now == size && now.width > 0
        }
        presented.dismiss(animated: false)
        _ = await eventually { sheet.presentedViewController == nil }
        return size
    }

    @Test func tallSheetsArePageSizedInRegularWidth() async throws {
        let name = "tall-sheet-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = makeModel(defaults)
        let plain = try await presentedSize(Text("Plain"), model: model)
        let settings = try await presentedSize(SettingsView(), model: model)
        let regular = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen.bounds.width ?? 0 >= 700
        if regular {
            #expect(settings.width > plain.width || settings.height > plain.height,
                    "page-sized: settings \(settings), plain \(plain)")
            #expect(settings.width >= 600, "wide enough for the summaries: \(settings)")
        } else {
            #expect(settings == plain, "a compact window opens it as always: settings \(settings), plain \(plain)")
        }
        // Each tall sheet's presentation site applies it (Settings in its own body; the Queue and Song info where Now
        // Playing opens them).
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        for (file, needle) in [("App/Screens/Settings/SettingsView.swift", ".tallSheet()"),
                               ("App/Screens/NowPlaying/NowPlayingView.swift", "QueueView().tallSheet()"),
                               ("App/Screens/NowPlaying/NowPlayingMore.swift", "SongInfoSheet(song: song).tallSheet()")] {
            let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            #expect(text.contains(needle), "\(file) applies it")
        }
    }
}
