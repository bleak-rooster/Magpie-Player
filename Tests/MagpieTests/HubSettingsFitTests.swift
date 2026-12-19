import DesignSystem
import Foundation
import HubKit
import MagpieTestSupport
import SwiftUI
import Testing
import UIKit
@testable import Magpie

/// Round 43 I3 (plan §5 I3; D668; amends D216, D607): Accounts & Servers in Magpie server mode, Magpie server and the six
/// services (seven rows), on the smallest phone (375 × 667), at the default text size, inside a real page sheet as the
/// app presents Settings.
@MainActor @Suite(.serialized) struct AccountsAndServersFitTests {
    @Test func sevenRowsFitASmallPhoneInHubMode() async throws {
        let rig = HubRig()
        rig.setNavidrome()
        for kind in [HubServiceKind.lidarr, .aurral, .slskd, .audiomuse] {
            rig.hub.setUpstream(kind, base: URL(string: "http://nas.local:9000")!, transport: MockTransport(), signIn: nil)
        }
        rig.hub.setListenBrainz(token: "lb-not-real")
        let model = try await rig.signedInToHub()
        #expect(HubSettings.rows(hub: model.hubMode) == [.magpieServer, .account, .lidarr, .aurral, .listenBrainz, .slskd, .audioMuse])

        let (window, sheet) = try await Self.host(model)
        defer { window.isHidden = true }
        let list = try #require(Self.scrollView(in: sheet.view), "the top level is a list")
        #expect(list.numberOfItems(inSection: 0) == 1, "Offline mode, alone at the top")
        #expect(list.numberOfItems(inSection: 1) == 7, "Magpie server and the six services")
        // D216's rule: the block fits the first screen, or the list scrolls with the next block's first row showing.
        let bottom = list.contentOffset.y + list.bounds.height - list.adjustedContentInset.bottom
        let last = try #require(list.layoutAttributesForItem(at: IndexPath(item: 6, section: 1)))
        let visible = list.bounds.height - list.adjustedContentInset.top - list.adjustedContentInset.bottom
        if last.frame.maxY > bottom {
            Issue.record("the seventh row is below the first screen: content \(list.contentSize.height) pt in \(visible) pt")
        }
        if list.contentSize.height > visible {
            let next = try #require(list.layoutAttributesForItem(at: IndexPath(item: 0, section: 2)))
            #expect(next.frame.minY < bottom, "the list scrolls, and the next row shows where it goes on")
        }
        for item in 0..<7 {   // 44 pt rows (D15)
            let row = try #require(list.layoutAttributesForItem(at: IndexPath(item: item, section: 1)))
            #expect(row.frame.height >= 44)
        }
    }

    private static func host(_ model: AppModel) async throws -> (UIWindow, UIViewController) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 375, height: 667)
        let root = UIViewController()
        root.view.backgroundColor = .systemBackground
        window.rootViewController = root
        window.isHidden = false
        let sheet = UIHostingController(rootView: SettingsView().environment(model).magpieTheme(model.theme))
        sheet.modalPresentationStyle = .pageSheet
        root.present(sheet, animated: false)
        for _ in 0..<10 {
            try await Task.sleep(for: .milliseconds(100))
            sheet.view.layoutIfNeeded()
        }
        return (window, sheet)
    }

    private static func scrollView(in view: UIView) -> UICollectionView? {
        if let list = view as? UICollectionView { return list }
        for sub in view.subviews { if let found = scrollView(in: sub) { return found } }
        return nil
    }
}
