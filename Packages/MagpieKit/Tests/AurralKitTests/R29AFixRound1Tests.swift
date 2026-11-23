import Foundation
import MagpieCore
import MagpieTestSupport
import Testing
@testable import AurralKit

/// Round 29 A fix round 1 (security L3): Add flow only ever adds a Deezer playlist; Aurral's own mixes and discovery
/// lists may be read, never added.
@Suite struct AurralSpellingAddTests {
    @Test func browseAdd_deezerOnly() {
        #expect(AurralSpelling.browseAdd(provider: "mix", id: "listens-3", contract: .v2_3x) == nil)
        #expect(AurralSpelling.browseAdd(provider: "discovery", id: "d_1", contract: .v2_3x) == nil)
        #expect(AurralSpelling.browseAdd(provider: "deezer", id: "1", contract: .v2_3x) == "api/discover/playlists/deezer/1/library")
        #expect(!AurralRoute.isAllowed(method: "POST", path: "api/discover/playlists/mix/m-1/library"))
        #expect(!AurralRoute.isAllowed(method: "POST", path: "api/discover/playlists/discovery/d-1/library"))
        #expect(AurralRoute.isAllowed(method: "GET", path: "api/discover/playlists/mix/m-1"), "reads keep all three")
    }
}

/// Round 29 A fix round 1 (task M1, M2): the category id fallback is for Aurral 3's `categories` only (2.13's `genres`
/// read exactly as before), and two categories giving one id keep the first.
@Suite struct Aurral3ShelfIdTests {
    @Test func genres213_keepTheirOldReading() throws {
        let shelf = try AurralEditorialShelf.decode(Data(#"""
            {"forYou":[],"genres":[{"id":"genre-5","name":"Odd","playlists":[{"id":"1","name":"A"}]},
                                   {"id":132,"name":"Pop","playlists":[{"id":"2","name":"B"}]}]}
            """#.utf8))
        #expect(shelf.genres.map(\.id) == [132], "a 2.13 genre without a number id is dropped, as before")
    }

    @Test func categories_duplicateIdsKeepTheFirst() throws {
        let shelf = try AurralEditorialShelf.decode(Data(#"""
            {"forYou":[],"categories":[{"id":"genre-132","name":"Pop","playlists":[{"id":"1","name":"A"}]},
                                       {"id":"genre-132","name":"Pop again","playlists":[{"id":"2","name":"B"}]},
                                       {"id":132,"name":"Number","playlists":[{"id":"3","name":"C"}]},
                                       {"id":"mood-x","name":"Mood","playlists":[{"id":"4","name":"D"}]}]}
            """#.utf8))
        #expect(shelf.genres.map(\.name) == ["Pop", "Mood"])
        #expect(Set(shelf.genres.map(\.id)).count == shelf.genres.count)
    }
}

/// Round 29 A fix round 1 (task M6): the app reads the bootstrap without noting its contract, and notes it only after
/// checking the account didn't change meanwhile.
@Suite struct AurralBootstrapNotingTests {
    @Test func bootstrapCanLeaveTheContractToTheCaller() async throws {
        let stub = StubAurral()
        stub.useAurral3()
        let session = AurralSession(username: StubAurral.defaultUsername, password: StubAurral.defaultPassword,
                                    login: AurralLogin(token: stub.issueToken(), expiresAt: nil, user: StubAurral.defaultUser))
        let client = AurralClient(base: stub.base, session: session, transport: stub)
        let b = try await client.bootstrap(notingContract: false)
        let noted = await session.contract
        #expect(b.capabilities.contract == .v2_3x && noted == .none)
        await client.noteContract(b.capabilities.contract)
        #expect(await session.contract == .v2_3x)
    }
}
