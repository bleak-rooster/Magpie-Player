import AudioMuseKit
import Foundation
import Testing
@testable import Magpie

/// Round 41 A2 (D605–D607): the page's words and states, as the plan's final copy has them.
@MainActor
struct AudioMuseSettingsTests {
    let url = URL(string: "https://music.example/muse")!

    @Test func everyStateHasWords() {
        #expect(AudioMuseCopy.title == "AudioMuse-AI" && AudioMuseCopy.symbol == "waveform.badge.magnifyingglass")
        #expect(AudioMuseCopy.rowSummary(connected: false, needsSignIn: false) == SettingsSummary("Not connected"))
        #expect(AudioMuseCopy.rowSummary(connected: true, needsSignIn: false) == SettingsSummary("Connected"))
        #expect(AudioMuseCopy.rowSummary(connected: true, needsSignIn: true).text == "Sign in again")
        #expect(AudioMuseCopy.rowSummary(connected: true, needsSignIn: true).symbol != nil, "text and a symbol")
        #expect(AudioMuseCopy.connectedWords(.listening) == "Connected")
        #expect(AudioMuseCopy.connectedWords(.notListenedYet) == "Connected, but it hasn't listened to your music yet. Suggestions appear once it has.")
        #expect(AudioMuseCopy.connectedWords(.unknownSongs) == "Connected, but it doesn't know the songs we tried. It may still be listening, or be set up for another music server.")
        #expect(AudioMuseCopy.message(for: AudioMuseError.needsSignIn, url: url, filledIn: true) == "That username or password didn't work.")
        #expect(AudioMuseCopy.message(for: AudioMuseError.needsSignIn, url: url, filledIn: false) == "Add your username and password.")
        #expect(AudioMuseCopy.message(for: AudioMuseError.notAudioMuse, url: url, filledIn: true) == "AudioMuse-AI isn't there. Check the address.")
        #expect(AudioMuseCopy.message(for: AudioMuseError.notSetUp, url: url, filledIn: true) == "AudioMuse-AI needs its own setup finished first.")
        #expect(AudioMuseCopy.message(for: AudioMuseError.network, url: url, filledIn: true) == "Couldn't reach music.example.")
        #expect(AudioMuseCopy.connectButton == "Test and connect" && AudioMuseCopy.testing == "Testing…" && AudioMuseCopy.disconnect == "Disconnect")
        #expect(!AudioMuseCopy.intro.isEmpty && !AudioMuseCopy.footer.isEmpty && !AudioMuseCopy.offline.isEmpty)
        #expect(SettingsPage.accountsAndServers.last == .audioMuse, "the sixth row")
        #expect(SettingsView.identifier(.audioMuse) == "settings-audiomuse")
        // Every state of the page, in every setup, offline included.
        for aurralOnly in [false, true] {
            for online in [false, true] {
                for connected in [false, true] {
                    for needsSignIn in [false, true] {
                        _ = AudioMuseAccess.page(connected: connected, needsSignIn: needsSignIn, aurralOnly: aurralOnly, online: online)
                    }
                }
            }
        }
        #expect(AudioMuseAccess.page(connected: false, needsSignIn: false, aurralOnly: false, online: true) == .form)
        #expect(AudioMuseAccess.page(connected: true, needsSignIn: false, aurralOnly: false, online: true) == .connected)
        #expect(AudioMuseAccess.page(connected: true, needsSignIn: true, aurralOnly: false, online: true) == .form, "sign in again")
        #expect(AudioMuseAccess.page(connected: true, needsSignIn: false, aurralOnly: false, online: false) == .connected)
        #expect(AudioMuseAccess.page(connected: false, needsSignIn: false, aurralOnly: false, online: false) == .offline, "no dead button offline")
    }

    @Test func aurralOnlyShowsNoForm() {
        #expect(AudioMuseCopy.aurralOnly == "This works with a Navidrome library. You're playing from Aurral.")
        for connected in [false, true] {
            for online in [false, true] {
                #expect(AudioMuseAccess.page(connected: connected, needsSignIn: false, aurralOnly: true, online: online) == .aurralOnly)
            }
        }
    }
}
