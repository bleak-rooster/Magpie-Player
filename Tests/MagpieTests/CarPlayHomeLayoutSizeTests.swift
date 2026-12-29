import Foundation
import MagpieCore
import SwiftUI
import Testing
import UIKit
@testable import Magpie

/// Round 47 A4 (C2 re-review m1, D740): Settings › CarPlay › Home's Jump back in row scrolls with the list. As a fixed
/// band above it (`.safeAreaInset`), at the accessibility text sizes its switch and two-line hint took a large share of
/// the screen and left the editor little room; as the list's first section it never covers the editor. The hint still
/// shows only while it is on (`CarPlayJumpBackInTests`).
@MainActor @Suite(.serialized) struct CarPlayHomeLayoutSizeTests {
    @Test(arguments: [DynamicTypeSize.large, .accessibility5])
    func jumpBackInScrollsWithTheList_noFixedBandOverTheEditor(_ size: DynamicTypeSize) async throws {
        let name = "CarPlayHomeLayoutSizeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = AppModel(store: SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)")),
                             matchIndexDirectory: nil, dataDirectory: nil, engine: FakeEngine(), defaults: defaults,
                             systemNowPlaying: false, notifications: false)
        // The scene on screen (round 47 A2 fix round 1: another test may leave a second scene in the background).
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = try #require(scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let root = NavigationStack { CarPlayHomeLayoutView() }
            .environment(\.dynamicTypeSize, size)
            .environment(model)
        window.rootViewController = UIHostingController(rootView: root)
        window.isHidden = false
        defer { window.isHidden = true }

        var list: UICollectionView?
        var bar: UINavigationBar?
        let deadline = ContinuousClock.now + .seconds(5)
        repeat {
            try await Task.sleep(for: .milliseconds(30))
            window.layoutIfNeeded()
            list = Self.first(UICollectionView.self, in: window)
            bar = Self.first(UINavigationBar.self, in: window)
        } while ContinuousClock.now < deadline && (list?.numberOfSections ?? 0) < 4
        let collection = try #require(list, "the editor's list")
        let navigationBar = try #require(bar)
        for _ in 0..<5 { try await Task.sleep(for: .milliseconds(30)); window.layoutIfNeeded() }

        // The list's first section is Jump back in's one row, then the shelves, "Same as iPhone" and Reset.
        #expect(collection.numberOfSections == 4, "sections: \(collection.numberOfSections)")
        #expect(collection.numberOfItems(inSection: 0) == 1)
        #expect(collection.numberOfItems(inSection: 1) == CarPlayHomeShelf.allCases.count - 1)
        // Nothing fixed sits between the navigation bar and the list's visible top.
        let barBottom = navigationBar.convert(navigationBar.bounds, to: window).maxY
        let band = collection.convert(collection.bounds, to: window).minY + collection.adjustedContentInset.top - barBottom
        #expect(band <= 1, "a fixed band of \(band) pt over the editor at \(size)")
    }

    static func first<V: UIView>(_ type: V.Type, in view: UIView) -> V? {
        if let match = view as? V { return match }
        for sub in view.subviews { if let found = first(type, in: sub) { return found } }
        return nil
    }
}
