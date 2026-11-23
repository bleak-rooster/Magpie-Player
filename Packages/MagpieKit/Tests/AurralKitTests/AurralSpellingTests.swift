import Foundation
import Testing
@testable import AurralKit

/// Round 29 A (owner, 2026-11-23): one spelling table for the paths Aurral 3 renamed (D353). 2.13 (and anything Magpie
/// can't vouch for) keeps its spelling; contract 2 gets Aurral 3.0.1's (`routes/playlists/handlers/staticPlaylists.ts`,
/// `routes/discovery/handlers/playlists.ts`).
@Suite struct AurralSpellingTests {
    @Test func spelling_v1SharedV2Static() {
        #expect(AurralSpelling.sharedPlaylists(contract: .v1_213) == "shared-playlists")
        #expect(AurralSpelling.sharedPlaylists(contract: .none) == "shared-playlists", "unknown keeps today's spelling")
        #expect(AurralSpelling.sharedPlaylists(contract: .v2_3x) == "static-playlists")
        #expect(AurralSpelling.playlists(contract: .v1_213) == "api/playlists/shared-playlists")
        #expect(AurralSpelling.playlists(contract: .v2_3x) == "api/playlists/static-playlists")
    }

    @Test func browsePathsByContract() {
        #expect(AurralSpelling.browseShelf(contract: .v1_213) == "api/discover/editorial")
        #expect(AurralSpelling.browseShelf(contract: .v2_3x) == "api/discover/playlists")
        #expect(AurralSpelling.browseLinks(contract: .v1_213) == "api/discover/editorial/links")
        #expect(AurralSpelling.browseLinks(contract: .v2_3x) == "api/discover/playlists/links")
        #expect(AurralSpelling.browseDetail(provider: "deezer", id: "1313616925", contract: .v1_213)
            == "api/discover/editorial/1313616925")
        #expect(AurralSpelling.browseDetail(provider: "deezer", id: "1313616925", contract: .v2_3x)
            == "api/discover/playlists/deezer/1313616925")
        #expect(AurralSpelling.browseAdd(provider: "deezer", id: "1313616925", contract: .v1_213)
            == "api/discover/editorial/1313616925/library")
        #expect(AurralSpelling.browseAdd(provider: "deezer", id: "1313616925", contract: .v2_3x)
            == "api/discover/playlists/deezer/1313616925/library")
        #expect(AurralSpelling.browseDetail(provider: "mix", id: "listens-3", contract: .v2_3x)
            == "api/discover/playlists/mix/listens-3")
        #expect(AurralSpelling.browseDetail(provider: "discovery", id: "d_1", contract: .v2_3x)
            == "api/discover/playlists/discovery/d_1")
        #expect(AurralSpelling.browseDetail(provider: "mix", id: "listens-3", contract: .v1_213) == nil, "2.13 has only Deezer's")
        #expect(AurralSpelling.browseDetail(provider: "deezer", id: "abc", contract: .v1_213) == nil, "2.13: digits only")
    }

    /// Community playlists (aurral.org, other people's servers) are never asked for, on any contract (D355).
    @Test func spelling_neverCommunity() {
        for contract in [AurralContract.v1_213, .v2_3x, .none] {
            #expect(AurralSpelling.browseDetail(provider: "community", id: "abc", contract: contract) == nil)
            #expect(AurralSpelling.browseAdd(provider: "community", id: "abc", contract: contract) == nil)
        }
        #expect(!AurralSpelling.browseProviders.contains("community"))
        #expect(AurralSpelling.browseProviders == ["deezer", "mix", "discovery"])
    }

    /// Ids are plain: anything that could name another route is refused.
    @Test func twistedIdsAreRefused() {
        for id in ["", "../settings", "a/b", "a b", "a%2Fb", String(repeating: "1", count: 101)] {
            #expect(AurralSpelling.browseDetail(provider: "mix", id: id, contract: .v2_3x) == nil, "\(id)")
        }
        #expect(AurralSpelling.browseDetail(provider: "deezer", id: "links", contract: .v2_3x) == nil, "Deezer's ids are digits")
        #expect(AurralSpelling.browseDetail(provider: "deezer", id: String(repeating: "1", count: 21), contract: .v2_3x) == nil)
        #expect(AurralSpelling.browseDetail(provider: "Deezer", id: "1", contract: .v2_3x) == nil, "exact provider names")
        #expect(AurralSpelling.browseDetail(provider: "deezer/1", id: "1", contract: .v2_3x) == nil)
    }
}
