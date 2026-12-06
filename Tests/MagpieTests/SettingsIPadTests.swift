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
        // Round 32 I3 (iPad design critique M1, D494): Settings › Aurral › Aurral playlists leaves the car's Playlists
        // out on an iPad.
        for placement in AurralPlaylistPlacement.allCases {
            for old in [0, 2] {
                let pad = AurralSettingsView.placementFooter(placement, oldCopies: old, on: .pad)
                #expect(!pad.lowercased().contains("car"), "\(placement): \(pad)")
                #expect(AurralSettingsView.placementFooter(placement, oldCopies: old, on: .phone)
                        == AurralPlaylistPlacementCopy.footer(placement, oldCopies: old))
            }
        }
        #expect(AurralSettingsView.placementFooter(.inBoth, oldCopies: 0, on: .phone).contains("the car\u{2019}s Playlists"))
        // This device's copy is its own variant.
        #expect(HomeFlowsCopy.everyoneFooter == HomeFlowsCopy.everyoneFooter(on: DeviceCopy.current))
        #expect(PlaybackSettingsView.askBeforeReplacingFooter == PlaybackSettingsView.askBeforeReplacingFooter(on: DeviceCopy.current))
        #expect(AurralSettingsView.placementFooter(.inBoth, oldCopies: 0)
                == AurralSettingsView.placementFooter(.inBoth, oldCopies: 0, on: DeviceCopy.current))
    }

    /// Round 32 I3 (iPad design critique M1, D494): every Settings sentence that mentions the car is one of the known
    /// iPhone-only variants above (or the CarPlay row's symbol, a row an iPad never shows). A new one fails here until it
    /// gets an iPad variant and joins this list. Comments are ignored; CarPlay's own page is hidden on an iPad.
    @Test func noOtherCarWordsInSettingsCopy() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let settings = root.appendingPathComponent("App/Screens/Settings")
        var files = try FileManager.default.contentsOfDirectory(at: settings, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != "CarPlaySettingsView.swift" }
        files.append(root.appendingPathComponent("Packages/MagpieKit/Sources/MagpieCore/AurralPlaylistPlacement.swift"))
        #expect(files.count > 10, "the Settings sources were found")
        // The iPhone-only words, each reached only through a device check (pinned by `carSentencesHiddenOnIPad`).
        let known = [
            "\" This also applies to Discover and the car.\"",   // HomeFlowsCopy.everyoneFooter(on: .phone)
            "\"The car\\u{2019}s Home uses this order too.\"",   // HomeFlowsCopy.carFollows (phone footers only)
            "\" Never in the car.\"",   // PlaybackSettingsView.askBeforeReplacingFooter(on: .phone)
            "symbol: \"car\"",   // the CarPlay row (SettingsPage.preferences(on: .pad) has none)
            "the car\\u{2019}s Playlists. They can",   // AurralPlaylistPlacement's with-car footers
            "Library \\u{203A} Playlists and the car\\u{2019}s Playlists.",
        ]
        let car = try Regex(#""[^"]*(\b[Cc]ar\b|[Cc]ar\\u\{2019\}s|[Cc]ar’s)[^"]*""#)
        var unknown: [String] = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                let code = line.trimmingCharacters(in: .whitespaces)
                if code.hasPrefix("//") { continue }
                guard line.contains(car) else { continue }
                if !known.contains(where: { line.contains($0) }) {
                    unknown.append("\(file.lastPathComponent): \(code)")
                }
            }
        }
        #expect(unknown.isEmpty, "car words without an iPad variant: \(unknown)")
    }
}
