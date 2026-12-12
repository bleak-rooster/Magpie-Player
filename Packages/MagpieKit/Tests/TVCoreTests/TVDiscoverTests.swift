import AurralKit
import Foundation
import MagpieCore
import Testing
@testable import TVCore

/// Round 33 A1 (owner, 2026-12-08): the Apple TV's Discover, told apart from Playlists by the phone's rules (D181–D185,
/// D189, D202, D271, D272, D366's default "In Discover"; D515–D517). Pure rules over fixtures named as Aurral names its
/// Navidrome playlists; nothing leaves the process.

private func playlist(_ id: String, _ name: String, songs: Int = 10, owner: String? = "jordan") -> Playlist {
    Playlist(id: id, name: name, songCount: songs, duration: TimeInterval(songs * 200), coverArtId: "pl-\(id)", owner: owner)
}

private let jordan = AurralUser(id: 1, username: "jordan", role: "admin")

/// jordan's flow "Weekly Flow", jordan's Aurral playlist "Chill Mix" (published with the owner prefix), jordan's flow
/// "Fresh Finds" (no Navidrome playlist yet), and sam's flow "Late Night" (Aurral shows an admin everyone's).
private func status() -> AurralStatus {
    var status = AurralStatus(flows: [
        AurralFlow(id: "f1", name: "Weekly Flow", ownerUserId: 1, ownerUsername: "jordan"),
        AurralFlow(id: "f2", name: "Fresh Finds", ownerUserId: 1, ownerUsername: "jordan"),
        AurralFlow(id: "f9", name: "Late Night", ownerUserId: 2, ownerUsername: "sam"),
    ], flowStats: ["f2": AurralFlowStats(total: 10, pending: 7, downloading: 0, done: 3)])
    status.sharedPlaylists = [AurralFlow(id: "s1", name: "Chill Mix", ownerUserId: 1, ownerUsername: "jordan")]
    return status.scoped(to: jordan)
}

private let navidrome = [
    playlist("p1", "Weekly Flow"),
    playlist("p2", "jordan - Chill Mix"),
    playlist("p3", "sam - Late Night"),
    playlist("p4", "Road Trip"),
    playlist("p5", "[A] Weekly Flow"),
]

@Suite struct TVDiscoverSplitTests {
    /// The user's flows and Aurral playlists together, each with the Navidrome playlist Aurral made (D181's names, D202's
    /// claims); a flow with no playlist yet is a row of its own (D271). Round 34 D1: another user's shows under All with
    /// its owner, never under Yours.
    @Test func flowsAndPlaylistsTogetherWithTheirNavidromePlaylists() {
        let split = TVDiscoverSplit(status: status(), playlists: navidrome)
        let shown = split.yours.map { "\($0.id)=\($0.playlist?.id ?? "none")" }
        #expect(Set(shown) == ["f1=p1", "s1=p2", "f2=none"])
        #expect(split.items.first { $0.id == "s1" }?.kind == .playlist)
        #expect(split.items.first { $0.id == "f1" }?.kind == .flow)
        #expect(!split.yours.contains { $0.id == "f9" }, "sam's flow isn't under Yours")
        #expect(split.items.first { $0.id == "f9" }?.owner == "sam", "under All, with whose it is")
        // A–Z, flows and playlists mixed (one grid).
        #expect(split.yours.map(\.name) == ["Chill Mix", "Fresh Finds", "Weekly Flow"])
        #expect(split.items.map(\.name) == ["Chill Mix", "Fresh Finds", "Late Night", "Weekly Flow"])
    }

    /// Round 34 D1 (supersedes fix round 1's R-M4 for the TV): every playlist named as any Aurral item leaves Playlists,
    /// sam's ("sam - Late Night") and an older form no item claims ("[A] Weekly Flow") too; only the owner's own stays.
    /// Under All, Discover reaches each name: the older form is one more version of "Weekly Flow", whose tile is jordan's.
    @Test func everythingAurralsLeavesPlaylists() {
        let split = TVDiscoverSplit(status: status(), playlists: navidrome)
        #expect(split.aurralPlaylistIds == ["p1", "p2", "p3", "p5"])
        #expect(split.playlistsShown(navidrome).map(\.id) == ["p4"])
        let names = Set(split.items.map { DiscoverRules.versionKey($0.name) })
        for id in split.aurralPlaylistIds {
            let list = navidrome.first { $0.id == id }
            #expect(list.map { names.contains(DiscoverRules.versionKey($0.name.replacingOccurrences(of: "sam - ", with: "")
                .replacingOccurrences(of: "jordan - ", with: ""))) } == true, "\(id)'s name is in Discover")
        }
    }

    /// Fix round 1 (M3, D75): a playlist an earlier read left out stays out while the server still lists it; one gone
    /// from the server, or now another user's, is let go. Round 37 A (D570): it is a Discover tile under its own name
    /// only while a saved claim ties it to an item Aurral still lists (f1, renamed); "Chill Mix" (s1) is no longer
    /// listed, so its playlist is no tile, though it stays out of Playlists.
    @Test func whatWasLeftOutStaysOutWhileItIsThere() {
        let renamed = AurralStatus(flows: [AurralFlow(id: "f1", name: "Monday Flow", ownerUserId: 1, ownerUsername: "jordan"),
                                           AurralFlow(id: "f9", name: "Road Trip", ownerUserId: 2, ownerUsername: "sam")])
            .scoped(to: jordan)
        let split = TVDiscoverSplit(status: renamed, playlists: navidrome, keeping: ["p1", "p2", "p4", "gone"],
                                    evidence: TVDiscoverEvidence(savedClaims: ["f1": "p1", "s1": "p2"]))
        #expect(split.aurralPlaylistIds == ["p1", "p2", "p4"], "p4 is now named as sam's item; 'gone' isn't on the server")
        #expect(split.items.first { $0.playlist?.id == "p4" }?.owner == "sam", "Round 34 D1: sam's, under All")
        let kept = split.items.filter { $0.id.hasPrefix(TVDiscoverSplit.keptPrefix) }
        #expect(Set(kept.map { $0.playlist?.id }) == ["p1"])
        #expect(!split.items.contains { $0.playlist?.id == "p2" }, "Round 37 A: s1 is gone from Aurral")
    }

    /// Fix round 1 (S-L5): at most `itemCap` of each list is read.
    @Test func statusListsAreCapped() {
        let many = (0..<(TVDiscoverSplit.itemCap + 50)).map {
            AurralFlow(id: "f\($0)", name: "Flow \($0)", ownerUserId: 1, ownerUsername: "jordan")
        }
        let split = TVDiscoverSplit(status: AurralStatus(flows: many).scoped(to: jordan), playlists: [])
        #expect(split.items.count == TVDiscoverSplit.itemCap)
    }

    /// Fix round 1 (M6): VoiceOver hears the kind first.
    @Test func accessibilityLabelsStartWithTheKind() {
        let split = TVDiscoverSplit(status: status(), playlists: navidrome)
        #expect(split.items.first { $0.id == "f1" }?.accessibilityLabel == "Flow, Weekly Flow, 10 songs")
        #expect(split.items.first { $0.id == "f2" }?.accessibilityLabel == "Flow, Fresh Finds, Getting songs: 3 of 10")
        #expect(split.items.first { $0.id == "s1" }?.accessibilityLabel == "Playlist, Chill Mix, 10 songs")
    }

    /// A flow still being made says how far its songs have got, else "Not ready yet" (D271's words); one with a
    /// playlist says its kind and songs.
    @Test func linesSayWhatEachItemIs() {
        let split = TVDiscoverSplit(status: status(), playlists: navidrome)
        let fresh = split.items.first { $0.id == "f2" }
        #expect(fresh?.line == "Getting songs: 3 of 10")
        #expect(fresh?.symbol == "clock")
        #expect(split.items.first { $0.id == "f1" }?.line == "Flow \u{00B7} 10 songs")
        #expect(split.items.first { $0.id == "s1" }?.line == "Playlist \u{00B7} 10 songs")
        var quiet = status()
        quiet.flowStats = [:]
        #expect(TVDiscoverSplit(status: quiet, playlists: navidrome).items.first { $0.id == "f2" }?.line
                == "Not ready yet. Check back later.")
    }

    /// D202/D272: a name two users' items share, without the owner prefix, is claimed by neither: the item gets no row of
    /// its own. Round 34 D1: the playlist is Discover's tile for the name under All (no
    /// owner guessed) and leaves Playlists; fix round 1 (F1): it carries jordan's own item's name, so it is under Yours too.
    @Test func aSharedNameClaimsNothing() {
        var status = AurralStatus(flows: [
            AurralFlow(id: "f1", name: "Chill", ownerUserId: 1, ownerUsername: "jordan"),
            AurralFlow(id: "f9", name: "Chill", ownerUserId: 2, ownerUsername: "sam"),
        ])
        status = status.scoped(to: jordan)
        let lists = [playlist("p1", "Chill"), playlist("p4", "Road Trip")]
        let split = TVDiscoverSplit(status: status, playlists: lists)
        #expect(split.yours.map(\.id) == [TVDiscoverSplit.playlistPrefix + "p1"])
        #expect(split.items.map(\.id) == [TVDiscoverSplit.playlistPrefix + "p1"])
        #expect(split.items.first?.owner == nil)
        #expect(split.aurralPlaylistIds == ["p1"])
    }

    /// Aurral's copy number (" (2)") and the file-name form still name the item (D181).
    @Test func copyNumbersAndFileNamesMatch() {
        let status = AurralStatus(flows: [AurralFlow(id: "f1", name: "Rock/Pop", ownerUserId: 1, ownerUsername: "jordan")])
            .scoped(to: jordan)
        let lists = [playlist("p1", "Rock_Pop (2)")]
        let split = TVDiscoverSplit(status: status, playlists: lists)
        #expect(split.items.map { $0.playlist?.id } == ["p1"])
        #expect(split.aurralPlaylistIds == ["p1"])
    }

    /// Before a read (or with Aurral signed out) nothing is told apart: Playlists is unchanged.
    @Test func nothingReadLeavesPlaylistsAlone() {
        let split = TVDiscoverSplit.none
        #expect(split.items.isEmpty)
        #expect(split.playlistsShown(navidrome) == navidrome)
        // Saved ids from the last read keep them out before Aurral answers (D185).
        let saved = TVDiscoverSplit(savedAurralPlaylistIds: ["p1", "p2"])
        #expect(saved.playlistsShown(navidrome).map(\.id) == ["p3", "p4", "p5"])
    }

    /// A blank name matches nothing; a status with no user (Z1's fail-closed scoping) lists no items.
    @Test func failsClosed() {
        let blank = AurralStatus(flows: [AurralFlow(id: "f1", name: "  ", ownerUserId: 1)]).scoped(to: jordan)
        #expect(TVDiscoverSplit(status: blank, playlists: [playlist("p1", "")]).aurralPlaylistIds.isEmpty)
        let noUser = status().scoped(to: nil)
        #expect(TVDiscoverSplit(status: noUser, playlists: navidrome).items.isEmpty)
    }
}

@Suite struct TVDiscoverCopyTests {
    /// A page with no songs in the library says so plainly, per kind (no Download, no Refresh).
    @Test func emptyPagesSaySoPlainly() {
        #expect(TVDiscoverCopy.emptyTitle(.flow) == "No songs in this flow yet")
        #expect(TVDiscoverCopy.emptyTitle(.playlist) == "No songs in this playlist yet")
        #expect(TVDiscoverCopy.emptyLine == "Songs show here once they\u{2019}re in your library. Check back later.")
        #expect(TVDiscoverCopy.noneTitle == "Nothing in Discover yet")
    }

    /// The phone's Aurral sign-in words (AurralCopy), for the errors a TV can meet.
    @Test func signInErrorsUseThePhonesWords() {
        #expect(TVDiscoverCopy.message(for: AurralError.badLogin) == "That username or password didn\u{2019}t work.")
        #expect(TVDiscoverCopy.message(for: AurralError.rateLimited) == "Too many tries. Wait a few minutes, then try again.")
        #expect(TVDiscoverCopy.message(for: AurralError.notFound) == "That address answered, but it doesn\u{2019}t look like Aurral.")
        #expect(TVDiscoverCopy.message(for: TVSignInError.noAddress) == "Add the address of your Aurral server.")
        #expect(TVDiscoverCopy.message(for: TVSignInError.credentialsInAddress) == TVSignInCopy.credentialsInAddress)
    }
}

@Suite struct TVSavedAurralTests {
    /// What the TV keeps for Aurral round-trips, and never prints the password or the session token.
    @Test func codableAndQuiet() throws {
        let login = AurralLogin(token: "test-token-not-real", expiresAt: nil, user: jordan)
        let saved = TVSavedAurral(base: URL(string: "https://music.example/aurral")!, username: "jordan",
                                  password: "test-password-not-real", login: login)
        let back = try JSONDecoder().decode(TVSavedAurral.self, from: JSONEncoder().encode(saved))
        #expect(back == saved)
        for text in [String(describing: saved), String(reflecting: saved), "\(Mirror(reflecting: saved).children.map(\.value))"] {
            #expect(!text.contains("test-password-not-real"))
            #expect(!text.contains("test-token-not-real"))
        }
    }

    /// The music server's address rules, asked for the Aurral password (D460, D514): nothing to send without them.
    @Test func formChecksBeforeAnythingIsSent() throws {
        let rules = TVAddressRules(
            check: { text in
                if text.contains("@") { return .containsCredentials }
                guard let url = URL(string: text.contains("://") ? text : "https://" + text), url.host != nil else { return .invalid }
                return .url(url)
            },
            needsConsent: { url, source in url.scheme == "http" && url.host != "nas.local" && source == .aurral })
        #expect(throws: TVSignInError.noAddress) { try TVAurralForm.check(address: " ", username: "jordan", password: "x", rules: rules) }
        #expect(throws: TVSignInError.credentialsInAddress) {
            try TVAurralForm.check(address: "https://jordan:x@music.example", username: "jordan", password: "x", rules: rules)
        }
        #expect(throws: TVSignInError.missingCredentials) {
            try TVAurralForm.check(address: "music.example", username: " ", password: "x", rules: rules)
        }
        #expect(throws: TVSignInError.consentRequired([URL(string: "http://music.example")!])) {
            try TVAurralForm.check(address: "http://music.example", username: "jordan", password: "x", rules: rules)
        }
        let home = try TVAurralForm.check(address: "http://nas.local:3001", username: " jordan ", password: "x", rules: rules)
        #expect(home.base.absoluteString == "http://nas.local:3001")
        #expect(home.username == "jordan")
    }

    /// An in-memory store (tests, and a TV store that isn't the Keychain) saves, loads and clears.
    @Test func memoryStore() throws {
        let store = TVMemoryAurralStore()
        #expect(store.loadAurral() == nil)
        let saved = TVSavedAurral(base: URL(string: "https://music.example")!, username: "jordan", password: nil, login: nil)
        try store.saveAurral(saved)
        #expect(store.loadAurral() == saved)
        try store.clearAurral()
        #expect(store.loadAurral() == nil)
    }
}
