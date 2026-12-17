import AurralKit
import Foundation
import Testing
@testable import Magpie

/// Round 40 A3 (plan §4 copy; D596): the live chart screens' words. No service names; every state is text beside a
/// symbol; British spelling; busy is not a failure.
struct LiveChartWordsTests {
    private static let serviceNames = ["lidarr", "navidrome", "soulseek", "slskd", "aurral", "deezer", "apple", "tubifarry",
                                       "musicbrainz", "listenbrainz", "spotify", "last.fm"]

    @Test func noServiceNames() {
        let words = LiveChartWords.everyWord
        #expect(words.count > 35, "every word is listed, not a few")
        for word in words {
            let lower = word.lowercased()
            for name in Self.serviceNames { #expect(!lower.contains(name), "\"\(word)\" names \(name)") }
            for american in ["color", "favorite", "organize"] { #expect(!lower.contains(american), "\"\(word)\"") }
        }
        // The words each thing that can go wrong says.
        let errors: [Error] = [AurralError.runActive, AurralError.notPermitted, AurralError.notFound, AurralError.decoding,
                               AurralError.signInNeeded, AurralError.rateLimited, URLError(.notConnectedToInternet),
                               AurralDeleteRefusal.changed]
        for error in errors {
            let said = [LiveChartWords.makeMessage(for: error).text, LiveChartWords.updateMessage(for: error).text,
                        LiveChartWords.deleteMessage(for: error)]
            for text in said {
                #expect(!text.isEmpty)
                for name in Self.serviceNames { #expect(!text.lowercased().contains(name), "\"\(text)\"") }
            }
            #expect(!LiveChartWords.makeMessage(for: error).symbol.isEmpty && !LiveChartWords.updateMessage(for: error).symbol.isEmpty)
        }
    }

    @Test func badgeIsTextAndSymbol() {
        #expect(LiveChartWords.badge.text == "Live" && LiveChartWords.badge.text == LiveChartCopy.live)
        #expect(LiveChartWords.badge.symbol == "dot.radiowaves.left.and.right")
        #expect(LiveChartWords.badge.spoken.lowercased().hasSuffix("live chart"))
        #expect(LiveChartWords.spokenName("Top Australia") == "Top Australia, live chart")
        // Every state line the screens show carries a symbol with its text.
        for state in [LiveChartWords.busy, LiveChartWords.failed, LiveChartWords.notPermitted, LiveChartWords.gone,
                      LiveChartWords.updated, LiveChartWords.upToDate, LiveChartCopy.making, LiveChartCopy.makeFailed] {
            #expect(!state.isEmpty)
        }
        for symbol in [LiveChartWords.busySymbol, LiveChartWords.failedSymbol, LiveChartWords.doneSymbol, LiveChartWords.makingSymbol] {
            #expect(!symbol.isEmpty)
        }
    }

    /// Carried over from A2's review: every error has plain words and a way to try again; busy isn't a failure (m1).
    @Test func busyIsNotAFailure() {
        let busy = LiveChartWords.makeMessage(for: AurralError.runActive)
        #expect(busy.text == "A refresh is already under way. Try again when it\u{2019}s done." && busy.symbol == "clock")
        #expect(busy.text != LiveChartCopy.makeFailed)
        #expect(LiveChartWords.makeMessage(for: AurralError.decoding).text == LiveChartCopy.makeFailed)
        #expect(LiveChartWords.updateMessage(for: AurralError.runActive).text == LiveChartWords.busy)
        #expect(LiveChartWords.updateMessage(for: AurralError.notFound).text == LiveChartWords.gone)
        #expect(LiveChartWords.bigChangeMessage(leaving: 30, of: 50) == "30 of its 50 songs have left the chart and will leave this playlist.")
    }

    @Test func rowSubtitleIsTheLastChange() {
        var live = LiveChart(chart: .worldwide, playlistId: "p", name: "Top Worldwide", keeper: .server, updatedAt: nil,
                             stateLine: LiveChartCopy.serverKept, lastChange: "Changed today", busy: false, failure: nil)
        #expect(LiveChartWords.rowSubtitle(live) == "Changed today")
        live.lastChange = nil
        #expect(LiveChartWords.rowSubtitle(live) == nil, "hidden when Aurral didn't say")
    }
}
