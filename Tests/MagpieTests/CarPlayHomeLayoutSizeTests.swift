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
        // The scene on screen, waited for (round 47 A2 fix round 1; R1: just after a boot it may not be active yet).
        let scene = try await hostedScene()
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        let root = NavigationStack { CarPlayHomeLayoutView() }
            .environment(\.dynamicTypeSize, size)
            .environment(model)
        window.rootViewController = UIHostingController(rootView: root)
        window.isHidden = false
        defer { window.isHidden = true }

        // Round 47 R1: poll, with a deadline, until the list has its four sections and the measured band and content
        // size have read the same for 150 ms (it was a fixed 5 × 30 ms wait, which a slow or freshly booted simulator
        // could outrun).
        var list: UICollectionView?
        var bar: UINavigationBar?
        var last: Measure?
        var steadySince = ContinuousClock.now
        let settled = await eventually(5) {
            window.layoutIfNeeded()
            list = Self.first(UICollectionView.self, in: window)
            bar = Self.first(UINavigationBar.self, in: window)
            guard let list, let bar, list.numberOfSections >= 4 else { last = nil; return false }
            let now = Measure(band: Self.band(list, under: bar, in: window), contentSize: list.contentSize)
            if now != last { last = now; steadySince = .now }
            return ContinuousClock.now - steadySince >= .milliseconds(150)
        }
        let collection = try #require(list, "the editor's list")
        let navigationBar = try #require(bar)
        #expect(settled, "the list never settled: last \(String(describing: last))")

        // The list's first section is Jump back in's one row, then the shelves, "Same as iPhone" and Reset.
        #expect(collection.numberOfSections == 4, "sections: \(collection.numberOfSections)")
        #expect(collection.numberOfItems(inSection: 0) == 1)
        #expect(collection.numberOfItems(inSection: 1) == CarPlayHomeShelf.allCases.count - 1)
        // Nothing fixed sits between the navigation bar and the list's visible top.
        let band = Self.band(collection, under: navigationBar, in: window)
        #expect(band <= 1, "a fixed band of \(band) pt over the editor at \(size)")
    }

    /// What the settle poll compares from one look to the next (round 47 R1).
    struct Measure: Equatable {
        var band: CGFloat
        var contentSize: CGSize
    }

    /// The gap between the navigation bar's bottom and the list's visible top: a fixed band would show here.
    static func band(_ list: UICollectionView, under bar: UINavigationBar, in window: UIWindow) -> CGFloat {
        let barBottom = bar.convert(bar.bounds, to: window).maxY
        return list.convert(list.bounds, to: window).minY + list.adjustedContentInset.top - barBottom
    }

    static func first<V: UIView>(_ type: V.Type, in view: UIView) -> V? {
        if let match = view as? V { return match }
        for sub in view.subviews { if let found = first(type, in: sub) { return found } }
        return nil
    }
}
