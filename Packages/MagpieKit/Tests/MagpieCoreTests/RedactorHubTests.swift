import Foundation
import Testing
@testable import MagpieCore

/// Round 43 I1 (owner, 2026-12-18; D655): the Magpie server's device tokens, browser sessions, library keys and invite
/// codes (`mgp[dsli]_` and 43 base64url characters) are masked wherever a log could carry them.
@Suite struct RedactorHubTests {
    static let device = "mgpd_" + String(repeating: "A", count: 21) + String(repeating: "z", count: 20) + "_-"
    static let library = "mgpl_" + String(repeating: "0", count: 43)
    static let session = "mgps_" + String(repeating: "b", count: 43)
    static let invite = "mgpi_" + String(repeating: "Q", count: 42) + "-"

    @Test func masksMagpieTokens() throws {
        // In a URL: any query name, the path, a fragment.
        let url = try #require(URL(string: "https://music.example/hub/x/\(Self.library)?code=\(Self.invite)&id=7#\(Self.session)"))
        let out = Redactor.sanitize(url)
        for secret in [Self.library, Self.invite, Self.session] { #expect(!out.contains(secret), "\(out)") }
        #expect(out.contains("id=7") && out.hasPrefix("https://music.example/hub/x/"))
        // In headers, whatever their names.
        let headers = Redactor.sanitize(headers: ["X-Debug": "seen \(Self.device) here", "Accept": "application/json"])
        #expect(headers["X-Debug"] == "seen \(Redactor.mask) here")
        #expect(headers["Accept"] == "application/json")
        // In text.
        let text = Redactor.sanitize(text: "join at https://music.example/join#\(Self.invite) with \(Self.device), \(Self.library).")
        #expect(text == "join at https://music.example/join#\(Redactor.mask) with \(Redactor.mask), \(Redactor.mask).")
        // A request's log line.
        var request = URLRequest(url: URL(string: "https://music.example/hub/api/me")!)
        request.setValue("Bearer \(Self.device)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.session, forHTTPHeaderField: "X-Other")
        let line = Log.describe(request)
        #expect(!line.contains(Self.device) && !line.contains(Self.session))
        // Not a token: other prefixes, shorter or longer runs, are left alone.
        for kept in ["mgpx_" + String(repeating: "a", count: 43), "mgpd_" + String(repeating: "a", count: 42),
                     "magpie.hub.session", "magpie-hub-c07e2b9a51d4f368"] {
            #expect(Redactor.sanitize(text: kept) == kept, "\(kept)")
        }
        #expect(Redactor.sanitize(text: "mgpd_" + String(repeating: "a", count: 44)) == "mgpd_" + String(repeating: "a", count: 44))
    }
}
