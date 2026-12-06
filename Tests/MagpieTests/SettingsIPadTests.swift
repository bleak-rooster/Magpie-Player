import Foundation
import MagpieCore
import Testing
@testable import Magpie

/// Round 32 I2 (owner, 2026-12-06: "identical to the ios version without the carplay features"; plan PD7): an iPad
/// never connects to a car, so Settings has no CarPlay row there and no setting talks about the car (D452). The
/// iPhone keeps both, word for word.
@Suite struct SettingsIPadTests {
    @Test func carPlayRowHiddenOnIPad() {
        #expect(SettingsPage.preferences(on: .pad) == [.playback, .downloads, .homeAndLibrary, .appearance, .about])
        #expect(SettingsPage.preferences(on: .phone) == [.playback, .downloads, .homeAndLibrary, .carPlay, .appearance, .about])
        #expect(!SettingsPage.topLevel(on: .pad).contains(.carPlay))
        #expect(SettingsPage.topLevel(on: .phone).contains(.carPlay))
        // What Settings shows is this device's list.
        #expect(SettingsPage.preferences == SettingsPage.preferences(on: DeviceCopy.current))
        #expect(SettingsPage.topLevel == SettingsPage.topLevel(on: DeviceCopy.current))
    }

    /// The car sentences (Playback's "Never in the car.", Home & Library's "The car's Home uses this order too." and
    /// "…This also applies to Discover and the car.") are left out on an iPad, and unchanged on an iPhone.
    @Test func carSentencesHiddenOnIPad() {
        #expect(PlaybackSettingsView.askBeforeReplacingFooter(on: .pad)
                == "When you tap a song to play while other songs are queued.")
        #expect(PlaybackSettingsView.askBeforeReplacingFooter(on: .phone)
                == "When you tap a song to play while other songs are queued. Never in the car.")
        #expect(HomeFlowsCopy.footer(.lastPlayed, on: .pad) == "Flows you\u{2019}ve played lately come first; the rest follow A to Z.")
        #expect(HomeFlowsCopy.footer(.alphabetical, on: .pad) == nil)
        #expect(HomeFlowsCopy.footer(.random, on: .pad) == "A new order each time Magpie opens, or when you pull down on Home.")
        #expect(HomeFlowsCopy.footer(.alphabetical, on: .phone) == "The car\u{2019}s Home uses this order too.")
        #expect(HomeFlowsCopy.footer(.random, on: .phone)
                == "A new order each time Magpie opens, or when you pull down on Home. The car\u{2019}s Home uses this order too.")
        #expect(HomeFlowsCopy.everyoneFooter(on: .pad) == EveryonesFlowsCopy.footer + " This also applies to Discover.")
        #expect(HomeFlowsCopy.everyoneFooter(on: .phone) == EveryonesFlowsCopy.footer + " This also applies to Discover and the car.")
        for order in HomeFlowsOrder.allCases {
            #expect(!(HomeFlowsCopy.footer(order, on: .pad) ?? "").lowercased().contains("car"))
        }
        // This device's copy is its own variant.
        #expect(HomeFlowsCopy.everyoneFooter == HomeFlowsCopy.everyoneFooter(on: DeviceCopy.current))
        #expect(PlaybackSettingsView.askBeforeReplacingFooter == PlaybackSettingsView.askBeforeReplacingFooter(on: DeviceCopy.current))
    }
}
