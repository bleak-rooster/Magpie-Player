import Foundation
import MagpieCore
import SwiftUI
import Testing
import UIKit
@testable import Magpie

/// Round 32 I3 (owner, 2026-12-06; iPad design critique H1, D493): with two iPad windows sharing one model, what a
/// screen asks for shows in one window only, the one the user was in (the key window), and VoiceOver hears each
/// library notice once. A request from outside any window goes to the most recently active one. One window (every
/// iPhone) shows everything, as before.
@MainActor @Suite(.serialized) struct AppWindowsTests {
    private func makeModel(_ defaults: UserDefaults) -> AppModel {
        AppModel(store: SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)")),
                 matchIndexDirectory: nil, dataDirectory: nil, engine: FakeEngine(), defaults: defaults,
                 systemNowPlaying: false, notifications: false)
    }

    @Test func aRequestBelongsToTheActiveWindowAndStaysThere() {
        let windows = AppWindows()
        let a = UUID(), b = UUID()
        // One window: it shows everything.
        windows.opened(a)
        #expect(windows.active == a)
        #expect(windows.shows("sheet", 1, in: a))
        #expect(windows.shows("sheet", nil, in: a) == false, "nothing waiting")

        // A second window appears; it isn't active until it becomes key.
        windows.opened(b)
        #expect(windows.active == a)
        #expect(windows.shows("sheet", 2, in: b) == false)
        #expect(windows.shows("sheet", 2, in: a))
        // The request stays in its window when the other becomes active.
        windows.activated(b)
        #expect(windows.shows("sheet", 2, in: a))
        #expect(windows.shows("sheet", 2, in: b) == false)
        // The next request (another identity) goes to the window now active.
        #expect(windows.shows("sheet", 3, in: b))
        #expect(windows.shows("sheet", 3, in: a) == false)
        // Kinds are apart: a notice now goes to b too, while the sheet stays.
        #expect(windows.shows("notice", 7, in: b))
        #expect(windows.shows("notice", 7, in: a) == false)

        // Cleared, then asked again with the same identity (a Bool, say): fixed afresh to the active window.
        windows.activated(a)
        #expect(windows.shows("sheet", nil, in: b) == false)
        #expect(windows.shows("sheet", 3, in: a))
        #expect(windows.shows("sheet", 3, in: b) == false)

        // Its window closes: the most recently active of the others takes it.
        let revision = windows.revision
        windows.closed(a)
        #expect(windows.revision == revision + 1)
        #expect(windows.active == b)
        #expect(windows.shows("sheet", 3, in: b))

        // A presenter outside any window shows everything (hosted tests, previews).
        #expect(windows.shows("other", 9, in: nil))
    }

    /// Two windows showing the tabs, sharing one model, as on an iPad with two Magpie windows side by side.
    @Test func twoWindowsShowOneSheetAndAnnounceOnce() async throws {
        let name = "app-windows-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = makeModel(defaults)
        var announced: [String] = []
        model.windows.announce = { announced.append($0) }

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKey = scene.keyWindow
        let ids = [UUID(), UUID()]
        var windows: [UIWindow] = []
        var hosts: [UIViewController] = []
        for (index, id) in ids.enumerated() {
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: CGFloat(index) * 500, y: 0, width: 500, height: 900)
            let host = UIHostingController(rootView: MainTabs().libraryEditsPresenter().appWindow(id).environment(model))
            window.rootViewController = host
            window.isHidden = false
            windows.append(window)
            hosts.append(host)
        }
        defer {
            for host in hosts { host.presentedViewController?.dismiss(animated: false) }
            for window in windows { window.isHidden = true }
            previousKey?.makeKey()
        }
        // The first window is the one the user is in.
        windows[1].makeKey()
        windows[0].makeKey()
        #expect(await eventually { model.windows.active == ids[0] }, "the key window is the active one")

        // Add to playlist, asked for from a menu in the first window: its sheet shows there only.
        model.libraryEdits.addToPlaylist = AddToPlaylistRequest(songIds: ["s1"])
        #expect(await eventually { hosts[0].presentedViewController != nil }, "the sheet in the asking window")
        #expect(await eventually(0.5) { hosts[1].presentedViewController != nil } == false, "no second sheet")
        model.libraryEdits.addToPlaylist = nil
        #expect(await eventually { hosts[0].presentedViewController == nil })

        // A library notice: shown and announced once.
        model.libraryEdits.notify("Added to Road trip", symbol: "checkmark.circle")
        #expect(await eventually { announced == ["Added to Road trip"] }, "announced: \(announced)")
        #expect(await eventually(0.5) { announced.count > 1 } == false, "announced once: \(announced)")

        // The user moves to the second window; the next request (In order / Shuffled) shows there only.
        windows[1].makeKey()
        #expect(await eventually { model.windows.active == ids[1] })
        model.queueActions.pendingCollection = .init(collection: .album("al1"), placement: .next)
        #expect(await eventually { hosts[1].presentedViewController != nil }, "the question in the second window")
        #expect(await eventually(0.5) { hosts[0].presentedViewController != nil } == false, "not in the first")
        model.queueActions.pendingCollection = nil
    }
}
