import Foundation
import Playback
import Testing
@testable import Magpie

/// Round 32 I2 (owner, 2026-12-06: "an ipad version that is identical to the ios version without the carplay
/// features"; plan PD7, §6): the copy that names the device says "this iPad" / "your iPad" on an iPad and is unchanged
/// on an iPhone (D450). The words come from `DeviceCopy`; no product file outside the car's own copy, `DeviceCopy`
/// itself and the files other round 32 workstreams own may spell a phone word (D451).
@Suite struct DeviceCopyTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    /// The phone words and what they read on an iPad (plan PD7: "this iPhone"/"this phone"/"your iPhone" read
    /// "this iPad"/"your iPad"; "your phone" reads "your iPad" too, D450).
    static let padWords: [(phone: String, pad: String)] = [
        ("this iPhone", "this iPad"), ("This iPhone", "This iPad"), ("this phone", "this iPad"),
        ("This phone", "This iPad"), ("your iPhone", "your iPad"), ("Your iPhone", "Your iPad"),
        ("your phone", "your iPad"), ("Your phone", "Your iPad"),
    ]

    /// The iPhone text as an iPad shows it.
    static func onIPad(_ phoneText: String) -> String {
        padWords.reduce(phoneText) { $0.replacingOccurrences(of: $1.phone, with: $1.pad) }
    }

    /// Product copy as the app shows it on this device, beside its exact iPhone text (unchanged since round 31).
    @MainActor static func samples() -> [(shown: String, iPhone: String)] {
        let deletion = LibrarySwitchCopy.deletion(from: .navidrome, LibrarySwitchPreview(songs: 2))
        return [
            (PlaylistShow.all.footer(offline: true) ?? "", "Playlists with songs on this phone."),
            (PlaylistShow.all.emptyTitle(offline: true), "No playlists on this phone"),
            (PlaylistShow.yours.emptyTitle(offline: true), "None of your playlists are on this phone"),
            (SlskdCopy.disconnectFooter, "Forgets the address and key on this iPhone. Nothing in slskd changes."),
            (deletion.components(separatedBy: ":").first ?? "", "This deletes the music downloaded from Navidrome on this phone"),
            (LibrarySwitchCopy.signOutEverythingMessage,
             "Your library goes from this phone, with its downloads. Magpie will ask where your music is."),
            (TryCopy.unavailable, "Your requests can't be read right now. Unlock your iPhone and try again."),
            (DownloadsFilterCopy.completeOnlyHint, "Shows albums with every song on this iPhone"),
            (DownloadsFilterCopy.noneCompleteDetail, "Albums show here once every song is on this iPhone."),
            (DiscoverPagesCopy.chartsAutomaticNote, "Your phone\u{2019}s region, when it has a chart"),
            (DiscoverPagesCopy.pinnedNote("Australia"),
             "Trending now opens on Australia wherever you are. Choose Automatic in Settings to follow your phone\u{2019}s region again."),
            (AppearanceCopy.confirmsIcon, "Your iPhone confirms the change."),
            (AppearanceCopy.followsAccessibility, "Magpie follows your iPhone's accessibility settings."),
            (DownloadsSettingsView.removeAllMessage,
             "Downloaded songs leave this phone, and Keep favourites downloaded turns off. They stay on your server."),
            (DownloadsSettingsView.clearCacheMessage, "Pre-downloaded and recently played songs leave this phone. Downloads stay."),
            (DownloadsSettingsView.artworkFooter, "Covers and artist pictures stay on this phone until you clear them."),
            (DownloadsSettingsView.footer(inBackground: true),
             "Without mobile data, downloads wait for Wi-Fi. Upcoming songs are saved ahead on any network. Downloads go on when Magpie is closed or your phone is locked, and pick up where they stopped."),
            (LidarrConnectCopy.disconnectFooter, "Forgets the address and key on this iPhone. Nothing in Lidarr changes."),
            (OfflineModeCopy.manual, "Only music on this phone plays"),
            (OfflineModeCopy.automaticFooter,
             "When your library can’t be reached for 30 seconds, or at once with no connection, Magpie plays what’s on this phone and keeps trying to reconnect. It switches back by itself."),
            (AurralCopy.signOutFooter,
             "Signs out of Aurral and forgets the address, your account and your password on this iPhone. Nothing else in Aurral changes."),
            (AurralCopy.signInFooter,
             "Sign in with your Aurral account: Discover shows your own flows. Your password stays on this iPhone so Magpie can sign in again when Aurral asks. Magpie only reads Aurral, except when you tap Refresh Flow. Use an https:// address for anything outside your home."),
            (GenresCopy.offlineEmpty, "Genres of the songs on this phone show here."),
            (CleanUpCopy.clearsTheListHere, "This clears the list on this iPhone."),
            (GenreAlbumCopy.onPhone, "On this phone"),
            (OfflineNoticeCopy.automatic, "Your library is out of reach. Showing music on this phone."),
            (OfflineNoticeCopy.noConnection, "No connection. Showing music on this phone."),
            (OfflineNoticeCopy.announceOffline, "Offline. Showing music on this phone."),
            (OfflineCopy.notOnPhone, "This isn't on this phone. It'll be here again when you're back online."),
            (OfflineLists.empty(.playlists, phoneEmpty: false).title, "No playlists on this phone"),
            (OfflineLists.empty(.flows, phoneEmpty: false).title, "No flows on this phone"),
            (OfflineLists.empty(.albumArtists, phoneEmpty: false).title,
             "No album artists on this phone. Turn off Album artists only to see everyone."),
            (SongRemovalCopy.title("Gold"), "Remove Gold from this iPhone?"),
            (SongRemovalCopy.title("Call your phone"), "Remove Call your phone from this iPhone?"),
            (OfflinePageCopy.onPhone(1, of: nil) ?? "", "1 song on this phone"),
            (OfflinePageCopy.onPhone(3, of: nil) ?? "", "3 songs on this phone"),
            (OfflinePageCopy.onPhone(3, of: 12) ?? "", "3 of 12 songs on this phone"),
            (OfflinePageCopy.songsOnThisPhone, "Also on this phone"),
            (OfflinePageCopy.notOnThisPhone, "Not on this phone"),
            (OfflinePageCopy.notOnThisPhoneValue, "Not on this phone, skipped while offline"),
            (OfflinePageCopy.phoneCopy, "Couldn\u{2019}t reach your library. Showing what\u{2019}s on this phone."),
            (OfflinePageCopy.downloadFlowHint, "Downloads this flow to this phone"),
            (DownloadActivityCopy.alreadyStay, "Songs already downloaded stay on this phone."),
            (SearchCopy.nothingOffline("Gold"), "Nothing on this phone for \u{201C}Gold\u{201D}"),
            (ConnectDiagnosis.localhostOnDevice.message,
             "localhost means this iPhone itself. Use your server's name or address, like http://homeserver:4533."),
            (ConnectDiagnosis.nameNotFound("nas.local").message,
             "This iPhone can't find nas.local; check the name, or use the server's address instead."),
            (ConnectDiagnosis.timedOut("nas.local:4533").message,
             "nas.local:4533 didn't answer in time; check the server is on and reachable from this iPhone."),
            (ArtistDownloadCopy.action, "Download to this iPhone\u{2026}"),
            (ArtistDownloadCopy.title(count: 143), "Download 143 songs to this iPhone?"),
            (ArtistDownloadCopy.title(count: 1), "Download 1 song to this iPhone?"),
            (MonitoringCopy.keptSaved, "Kept because it\u{2019}s in a playlist or on this iPhone"),
            (NowPlayingBridge.heldArtistLine, "Not on this iPhone \u{00B7} You're offline"),
            // Fix round 1 (review M3): the download notes (AppModel+Downloads.swift).
            (DownloadNoteCopy.alreadyOnPhone(3, of: 12), "3 of 12 songs are already on this phone"),
            (DownloadNoteCopy.partOf("a downloaded album", also: true),
             "It's also part of a downloaded album; removing it here takes it off this phone."),
            (DownloadNoteCopy.partOf("a downloaded playlist", also: false),
             "It's part of a downloaded playlist; removing it here takes it off this phone."),
            (DownloadNoteCopy.partOf("an artist's downloaded songs", also: false),
             "It's part of an artist's downloaded songs; removing it here takes it off this phone."),
        ]
    }

    /// The words themselves, for each device (pure: runs on either simulator).
    @Test func wordsForEachDevice() {
        let phone = DeviceCopy.words(for: .phone), pad = DeviceCopy.words(for: .pad)
        #expect([phone.thisIPhone, phone.thisPhone, phone.yourIPhone, phone.yourPhone]
                == ["this iPhone", "this phone", "your iPhone", "your phone"])
        #expect([pad.thisIPhone, pad.thisPhone, pad.yourIPhone, pad.yourPhone]
                == ["this iPad", "this iPad", "your iPad", "your iPad"])
        #expect(phone.symbol == "iphone" && pad.symbol == "ipad")
        #expect(DeviceCopy.capitalised("this iPad") == "This iPad" && DeviceCopy.capitalised("") == "")
        #expect(DeviceCopy.thisPhone == DeviceCopy.words(for: DeviceCopy.current).thisPhone)
    }

    /// Off the main thread the device comes from the model identifier (the simulator's, or the hardware's).
    @Test func deviceFromModelIdentifier() {
        #expect(DeviceCopy.device(modelIdentifier: "iPad16,3") == .pad)
        #expect(DeviceCopy.device(modelIdentifier: "iPhone18,1") == .phone)
        #expect(DeviceCopy.device(modelIdentifier: "arm64") == .phone)
        #expect(DeviceCopy.device(modelIdentifier: nil) == .phone)
        // Fix round 1 (review M2): "Designed for iPad" on a Mac is the iPad app, whatever `uname` says.
        #expect(DeviceCopy.device(modelIdentifier: "MacBookPro18,3", iOSAppOnMac: true) == .pad)
        #expect(DeviceCopy.device(modelIdentifier: "arm64", iOSAppOnMac: true) == .pad)
        #expect(DeviceCopy.device(modelIdentifier: "MacBookPro18,3", iOSAppOnMac: false) == .phone)
    }

    /// Fix round 1 (review M3): the package's lock-screen line, both ways. `NowPlayingBridge` is iOS-only (MediaPlayer,
    /// UIKit), so `swift test` on macOS can't build it; it is tested here, hosted.
    @Test @MainActor func heldArtistLineForEachDevice() {
        #expect(NowPlayingBridge.heldArtistLine(onPad: false) == "Not on this iPhone \u{00B7} You're offline")
        #expect(NowPlayingBridge.heldArtistLine(onPad: true) == "Not on this iPad \u{00B7} You're offline")
        #expect(NowPlayingBridge.heldArtistLine == NowPlayingBridge.heldArtistLine(onPad: DeviceCopy.current == .pad))
    }

    /// Fix round 1 (review M4): the scan cuts a comment only outside a string literal.
    @Test func codeKeepsSlashesInsideStrings() {
        #expect(Self.code("    // a comment") == "")
        #expect(Self.code("    /// your phone") == "")
        #expect(Self.code("let a = 1 // your phone") == "let a = 1 ")
        #expect(Self.code(#"let u = "on this phone // here""#) == #"let u = "on this phone // here""#)
        #expect(Self.code(#"let u = "a \"//\" b" // note"#) == #"let u = "a \"//\" b" "#)
        #expect(Self.code(#"let u = "http://homeserver:4533" // note"#) == #"let u = "http://homeserver:4533" "#)
    }

    /// PD7 on an iPad: every phone word in the product copy reads "this iPad" / "your iPad", and a song's own title is
    /// never rewritten ("Call your phone" stays as it is).
    @Test(.enabled(if: DeviceCopy.current == .pad)) @MainActor func iPadSaysIPadEverywhere() {
        for (shown, iPhone) in Self.samples() {
            #expect(shown == Self.onIPad(iPhone).replacingOccurrences(of: "Call your iPad", with: "Call your phone"))
        }
        #expect(SongRemovalCopy.title("Call your phone") == "Remove Call your phone from this iPad?")
        #expect(DownloadActivityCopy.keepOpenSymbol == "ipad")
    }

    /// The same copy on an iPhone is exactly what it was.
    @Test(.enabled(if: DeviceCopy.current == .phone)) @MainActor func iPhoneWordsUnchanged() {
        for (shown, iPhone) in Self.samples() { #expect(shown == iPhone) }
        #expect(DownloadActivityCopy.keepOpenSymbol == "iphone")
    }

    /// Files whose copy isn't scanned: the car's own (it only ever shows on an iPhone's car screen) and the files other
    /// round 32 workstreams own, which take `DeviceCopy` after this one merges (plan §9 I2; the controller converts
    /// what's left: Account's sign-out message, R32I2 report; RootView's unlock line took it in R32I1 fix round 3).
    static let excluded: [String] = [
        // The car's own copy (plan PD7: car-only copy unchanged).
        "App/CarPlay/", "Packages/MagpieKit/Sources/CarPlayUI/", "App/Screens/Settings/CarPlaySettingsView.swift",
        // The words themselves.
        "App/Screens/Shared/DeviceCopy.swift",
        // C1 (settings transfer).
        "App/Transfer/", "App/PreferencesStore.swift", "App/AppModel+Appearance.swift", "App/MagpieApp.swift",
        // K1 (shared or separate sign-ins).
        "Packages/MagpieKit/Sources/MagpieCore/Keychain.swift", "App/SessionStore.swift", "App/LidarrConnectionStore.swift",
        "App/AurralConnectionStore.swift", "App/SlskdConnectionStore.swift", "App/Accounts/",
        "App/Screens/Settings/AccountSettingsView.swift", "App/Screens/Connect/ConnectView.swift",
        // I1 (iPad layout; its RootView unlock line now takes `DeviceCopy`, so RootView is scanned).
        "App/Screens/NowPlaying/NowPlayingLayout.swift",
        "App/Screens/NowPlaying/NowPlayingView.swift", "App/Screens/Shared/StackSwipe.swift",
        "App/Screens/Shared/LetterIndexBar.swift", "Packages/MagpieKit/Sources/DesignSystem/Components/AlbumTile.swift",
        "Packages/MagpieKit/Sources/DesignSystem/Components/HomeShelfStyles.swift", "App/Screens/Home/PlaylistTile.swift",
    ]

    /// Every Swift file of product code (the app and the package's sources), relative to the repo.
    static func productFiles() -> [String] {
        var found: [String] = []
        for top in ["App", "Packages/MagpieKit/Sources"] {
            let base = root.appending(path: top)
            guard let walk = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walk where url.pathExtension == "swift" {
                found.append(String(url.path.dropFirst(root.path.count + 1)))
            }
        }
        return found.sorted()
    }

    /// The code on a line, without a comment: everything from the first `//` outside a string literal (fix round 1,
    /// review M4: "http://…" or " // " inside a string stays code). Escaped quotes don't end a literal; an interpolation holding its own quotes is read
    /// as two literals, which still leaves its words as code.
    static func code(_ line: Substring) -> String {
        var inString = false, escaped = false, previous: Character?
        for index in line.indices {
            let character = line[index]
            if inString {
                if escaped { escaped = false } else if character == "\\" { escaped = true } else if character == "\"" { inString = false }
            } else if character == "\"" {
                inString = true
            } else if character == "/", previous == "/" {
                let code = String(line[..<line.index(before: index)])
                return code.trimmingCharacters(in: .whitespaces).isEmpty ? "" : code
            }
            previous = inString ? nil : character
        }
        return String(line)
    }

    /// D451: no product code spells "this iPhone", "this phone", "your iPhone" or "your phone" (any case) outside the
    /// excluded files: those words come from `DeviceCopy`. Comments may still say "this phone".
    @Test func noPhoneWordLeftInProductCopy() throws {
        let files = Self.productFiles()
        #expect(files.count > 100, "the source tree was found")
        let phoneWord = #"\b(this|your) (i)?phone\b"#
        var found: [String] = []
        for file in files where !Self.excluded.contains(where: { file.hasPrefix($0) }) {
            let text = try String(contentsOf: Self.root.appending(path: file), encoding: .utf8)
            for (n, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            where Self.code(line).range(of: phoneWord, options: [.regularExpression, .caseInsensitive]) != nil {
                found.append("\(file):\(n + 1)")
            }
        }
        #expect(found == [], "phone words outside DeviceCopy")
        // The scan sees a phone word where there is one (the excluded car copy has plenty).
        let car = try String(contentsOf: Self.root.appending(path: "Packages/MagpieKit/Sources/CarPlayUI/TemplateModels.swift"),
                             encoding: .utf8)
        #expect(car.split(separator: "\n").contains { Self.code($0).range(of: phoneWord, options: [.regularExpression, .caseInsensitive]) != nil })
    }
}
