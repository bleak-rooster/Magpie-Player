import Foundation
import Testing
@testable import HubKit

/// Round 43 I1 (owner, 2026-12-18; D651, D652): the apps read the Magpie server's answers with bounded decoders that
/// ignore keys they don't know (so the server can add fields), read an unknown service state as not set up, and map
/// every refusal code of §4.4.
@Suite struct HubContractTests {
    static let webOnly: Set<String> = [
        "join-check.json", "me-service-put.json", "me-listenbrainz-put.json", "admin-servers.json",
        "admin-server-put.json", "admin-users.json", "admin-user.json", "admin-invites.json",
        "admin-invite-created.json", "admin-settings.json",
    ]

    @Test func decodesEveryFixture() throws {
        let names = try HubFixtures.names()
        #expect(names.count == 35)
        for name in names {
            let data = try HubFixtures.data(name)
            #expect(data.count < HubContract.maxAnswerBytes, "\(name)")
            if name.hasPrefix("error-") {
                let code = String(name.dropFirst(6).dropLast(5)).replacingOccurrences(of: "-", with: "_")
                #expect(HubContract.errorCode(in: data) == HubErrorCode(rawValue: code), "\(name)")
                continue
            }
            switch name {
            case "info.json":
                let info = try HubContract.decodeInfo(data)
                #expect(info == HubInfo(magpie: "hub", api: 1, state: .ready, directSignIn: true))
            case "me.json":
                try Self.checkMe(HubContract.decodeMe(data))
            case "devices-sign-in.json":
                let answer = try HubContract.decodeSignIn(data)
                #expect(answer.credential.deviceId == "d_0f3a9c1e7b2d4a60")
                #expect(answer.credential.deviceToken.hasPrefix("mgpd_") && answer.credential.deviceToken.count == 48)
                #expect(answer.credential.libraryKey.hasPrefix("mgpl_") && answer.credential.libraryKey.count == 48)
                try Self.checkMe(answer.me)
            case "me-devices.json":
                let rows = try HubContract.decodeDevices(data)
                #expect(rows.map(\.kind) == [.iphone, .browser])
                #expect(rows.map(\.current) == [true, false])
                #expect(rows[0].createdAt == "2026-12-18T09:30:00Z" && rows[1].name == "Firefox on Linux")
            default:
                // The web-only shapes (admin and account pages): plain JSON objects, nothing the apps read.
                #expect(Self.webOnly.contains(name), "\(name) has no reader")
                #expect((try? JSONSerialization.jsonObject(with: data)) is [String: Any], "\(name)")
            }
            // Only the placeholder addresses and names (rules.md: never a real address).
            let text = String(decoding: data, as: UTF8.self)
            for host in text.matches(of: /https?:\/\/([^\/":]+)/).map({ String($0.output.1) }) {
                #expect(["nas.local", "music.example"].contains(host), "\(name): \(host)")
            }
        }
    }

    static func checkMe(_ me: HubMe) throws {
        #expect(me.user == HubUser(id: "u_5d1c0e9a2b7f4c38", username: "jordan", isAdmin: false, mustChangePassword: false))
        #expect(me.service(.navidrome) == HubService(state: .ready, instance: "9f2c41d07a6be583", username: "jordan"))
        #expect(me.service(.aurral) == HubService(state: .needsSignIn, instance: "41aa07c3d9e2b816"))
        #expect(me.service(.audiomuse) == HubService(state: .notSetUp))
        #expect(me.service(.lidarr) == HubService(state: .ready, instance: "c07e2b9a51d4f368"))
        #expect(me.service(.slskd) == HubService(state: .notPermitted, instance: "5b8e0d2f6a9c1374"))
        #expect(me.service(.listenbrainz) == HubService(state: .ready, username: "jordan"))
        #expect(me.device == HubDevice(id: "d_0f3a9c1e7b2d4a60", name: "iPhone", kind: .iphone))
    }

    @Test func refusesOversizeAndOddAnswers() throws {
        let me = try HubFixtures.data("me.json")
        func edited(_ change: (inout [String: Any]) -> Void, _ data: Data) -> Data {
            var o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            change(&o)
            return (try? JSONSerialization.data(withJSONObject: o)) ?? Data()
        }
        // Bigger than an answer may be, though it reads.
        let padded = edited({ $0["padding"] = String(repeating: "x", count: HubContract.maxAnswerBytes) }, me)
        #expect(throws: HubError.badAnswer) { try HubContract.decodeMe(padded) }
        // A name over 256 bytes, a missing user, a wrong type, not JSON, too deep.
        let longName = edited({ o in
            var user = o["user"] as? [String: Any] ?? [:]; user["username"] = String(repeating: "j", count: 257); o["user"] = user
        }, me)
        #expect(throws: HubError.badAnswer) { try HubContract.decodeMe(longName) }
        #expect(throws: HubError.badAnswer) { try HubContract.decodeMe(edited({ $0["user"] = nil }, me)) }
        #expect(throws: HubError.badAnswer) { try HubContract.decodeMe(edited({ $0["user"] = "jordan" }, me)) }
        #expect(throws: HubError.badAnswer) { try HubContract.decodeMe(Data("<html>".utf8)) }
        let deep = Data((String(repeating: "[", count: 200) + String(repeating: "]", count: 200)).utf8)
        #expect(throws: HubError.badAnswer) { try HubContract.decodeMe(deep) }
        // An instance that couldn't be a ledger scope (it becomes part of a placeholder key).
        let badInstance = edited({ o in
            var s = o["services"] as? [String: Any] ?? [:]; s["lidarr"] = ["state": "ready", "instance": "a b\r\n"]; o["services"] = s
        }, me)
        #expect(throws: HubError.badAnswer) { try HubContract.decodeMe(badInstance) }
        // A device token or library key not in Magpie's shape never reaches a header.
        let signIn = try HubFixtures.data("devices-sign-in.json")
        for (key, value) in [("deviceToken", "mgpd_short"), ("deviceToken", "Bearer x"), ("libraryKey", "mgpl_" + String(repeating: "a", count: 42) + "\n"),
                             ("deviceId", ""), ("libraryKey", 7)] as [(String, Any)] {
            #expect(throws: HubError.badAnswer) { try HubContract.decodeSignIn(edited({ $0[key] = value }, signIn)) }
        }
        // Info: a number where the api goes, or none.
        let info = try HubFixtures.data("info.json")
        #expect(throws: HubError.badAnswer) { try HubContract.decodeInfo(edited({ $0["api"] = "1" }, info)) }
        #expect(throws: HubError.badAnswer) { try HubContract.decodeInfo(edited({ $0["magpie"] = nil }, info)) }
    }

    /// Unknown keys are ignored (the server may add some: the controller's 2026-12-18 note); unknown states read as
    /// not set up; unknown services and device kinds don't fail the answer.
    @Test func unknownKeysAndStatesAreTolerated() throws {
        var o = try #require(try JSONSerialization.jsonObject(with: HubFixtures.data("me.json")) as? [String: Any])
        o["future"] = ["anything": [1, 2, 3]]
        var services = try #require(o["services"] as? [String: Any])
        services["navidrome"] = ["state": "sleeping", "instance": "9f2c41d07a6be583", "upstreamUsername": "jordan"]
        services["jellyfin"] = ["state": "ready"]
        services["aurral"] = nil
        o["services"] = services
        o["device"] = ["id": "d_1", "name": "Car", "kind": "car"]
        let me = try HubContract.decodeMe(JSONSerialization.data(withJSONObject: o))
        #expect(me.service(.navidrome) == HubService(state: .notSetUp, instance: "9f2c41d07a6be583"))
        #expect(me.service(.aurral) == HubService(state: .notSetUp))
        #expect(me.device?.kind == .other)
    }

    /// Owner answer 7 (2026-12-18; plan §4.3, D-P24): the navidrome, aurral and audiomuse entries carry the user's saved
    /// upstream username whenever a sign-in is saved (ready, sign_in_refused), at most 256 bytes; I2's move proof reads it.
    @Test func readsUpstreamUsernames() throws {
        var o = try #require(try JSONSerialization.jsonObject(with: HubFixtures.data("me.json")) as? [String: Any])
        o["services"] = [
            "navidrome": ["state": "ready", "instance": "9f2c41d07a6be583", "username": "Jordan"],
            "aurral": ["state": "sign_in_refused", "instance": "41aa07c3d9e2b816", "username": "jordan.k"],
            "audiomuse": ["state": "ready", "instance": "5e6f708192a3b4c5", "username": "jordan"],
            "lidarr": ["state": "ready", "instance": "c07e2b9a51d4f368"],
        ]
        let me = try HubContract.decodeMe(JSONSerialization.data(withJSONObject: o))
        #expect(me.service(.navidrome).username == "Jordan")
        #expect(me.service(.aurral) == HubService(state: .signInRefused, instance: "41aa07c3d9e2b816", username: "jordan.k"))
        #expect(me.service(.audiomuse).username == "jordan")
        #expect(me.service(.lidarr).username == nil)
        // The fixture: navidrome's saved username; aurral (needs a sign-in) has none.
        let fixture = try HubContract.decodeMe(HubFixtures.data("me.json"))
        #expect(fixture.service(.navidrome).username == "jordan")
        #expect(fixture.service(.aurral).username == nil)
        // At most 256 bytes; longer is an odd answer, not a cut name.
        for (length, reads) in [(256, true), (257, false)] {
            o["services"] = ["navidrome": ["state": "ready", "instance": "9f2c41d07a6be583",
                                           "username": String(repeating: "j", count: length)]]
            let data = try JSONSerialization.data(withJSONObject: o)
            if reads { #expect(try HubContract.decodeMe(data).service(.navidrome).username?.count == 256) }
            else { #expect(throws: HubError.badAnswer) { try HubContract.decodeMe(data) } }
        }
    }

    @Test func everyErrorCodeMaps() throws {
        let url = URL(string: "https://music.example/hub/api/me")!
        for code in HubErrorCode.allCases {
            let body = Data("{\"magpieHubError\":\"\(code.rawValue)\"}".utf8)
            let headers = ["X-Magpie-Hub-Error": code.rawValue, "X-Magpie-Refusal": "1", "Retry-After": "12"]
            let error = try #require(HubError.from(hubResponse(url, code.status, headers), body: body), "\(code)")
            switch code {
            case .signedOut: #expect(error == .signedOut)
            case .wrongSignIn: #expect(error == .wrongSignIn)
            case .passwordChangeRequired: #expect(error == .passwordChangeRequired)
            case .busy: #expect(error == .busy(retryAfter: 12))
            case .hubUnavailable: #expect(error == .unavailable)
            default: #expect(error == .refused(code))
            }
            // The header alone, or the body alone, says it too.
            #expect(HubError.from(hubResponse(url, code.status, ["X-Magpie-Hub-Error": code.rawValue]), body: Data()) != nil)
            #expect(HubError.from(hubResponse(url, code.status), body: body) != nil)
        }
        #expect(HubErrorCode.allCases.count == 21)
        // Busy without a readable Retry-After waits a minute; at most 15.
        let busy = Data("{\"magpieHubError\":\"busy\"}".utf8)
        #expect(HubError.from(hubResponse(url, 429), body: busy) == .busy(retryAfter: 60))
        #expect(HubError.from(hubResponse(url, 429, ["Retry-After": "99999"]), body: busy) == .busy(retryAfter: 900))
        // A 421 with the refusal header is a Host the server doesn't answer to.
        #expect(HubError.from(hubResponse(url, 421, ["X-Magpie-Refusal": "1"]), body: Data()) == .misdirected)
        // Not the server's own refusal: nothing to map.
        #expect(HubError.from(hubResponse(url, 500), body: Data("oops".utf8)) == nil)
        #expect(HubError.from(hubResponse(url, 421), body: Data()) == nil)
        // An unknown code is an odd answer, never a guess.
        #expect(HubError.from(hubResponse(url, 401, ["X-Magpie-Hub-Error": "nope"]), body: Data()) == .badAnswer)
    }
}
