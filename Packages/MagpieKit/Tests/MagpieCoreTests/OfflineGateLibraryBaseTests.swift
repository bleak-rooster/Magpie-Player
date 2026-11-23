import Foundation
import Testing
@testable import MagpieCore

/// Round 29 E1 (owner, 2026-11-23, D381): offline follows the library. In automatic offline the reconnect ping may go
/// only to the active library's addresses; in Aurral only there is no login, and the reconnect's authenticated `ping`
/// and `getUser` (Aurral's connect, `rest/` GETs) may go out on the library's address while that reconnect runs.
@Suite struct OfflineGateLibraryBaseTests {
    let base = URL(string: "http://nas.local:3001")!
    func get(_ s: String) -> URLRequest { URLRequest(url: URL(string: s)!) }

    @Test func gate_pingOnlyToTheActiveLibrary() {
        let gate = OfflineGate()
        gate.setMode(.automatic)
        gate.setLibraryBases([base])
        #expect(gate.admit(get("http://nas.local:3001/rest/ping?v=1.16.1&c=Magpie&f=json"), role: .probe))
        #expect(!gate.admit(get("http://music.example/rest/ping?v=1.16.1&c=Magpie&f=json"), role: .probe),
                "another server's ping isn't the library's reconnect ping")
        #expect(!gate.admit(get("http://nas.local:4533/rest/ping?v=1.16.1&c=Magpie&f=json"), role: .probe), "another port")
        #expect(!gate.admit(get("https://nas.local:3001/rest/ping?v=1.16.1&c=Magpie&f=json"), role: .probe), "another scheme")
    }

    @Test func gate_libraryUnderAPath() {
        let gate = OfflineGate()
        gate.setMode(.automatic)
        gate.setLibraryBases([URL(string: "https://music.example/aurral/")!])
        #expect(gate.admit(get("https://music.example/aurral/rest/ping?v=1.16.1&c=Magpie&f=json"), role: .probe))
        #expect(!gate.admit(get("https://music.example/other/rest/ping?v=1.16.1&c=Magpie&f=json"), role: .probe))
        #expect(!gate.admit(get("https://music.example/aurralx/rest/ping?v=1.16.1&c=Magpie&f=json"), role: .probe))
    }

    @Test func gate_aurralConnectOnlyWhileItsReconnectRuns() {
        let gate = OfflineGate()
        gate.setMode(.automatic)
        gate.setLibraryBases([base])
        let ping = get("http://nas.local:3001/rest/ping?u=jordan&t=abc&s=salt&v=1.16.1&c=Magpie&f=json")
        let user = get("http://nas.local:3001/rest/getUser?u=jordan&t=abc&s=salt&username=jordan&v=1.16.1&c=Magpie&f=json")
        let page = get("http://nas.local:3001/rest/getAlbumList2?u=jordan&t=abc&s=salt&type=newest")
        #expect(!gate.admit(ping, role: .main), "no reconnect: nothing authenticated")
        gate.beginReconnect()
        #expect(!gate.admit(ping, role: .main), "a Navidrome reconnect has a login, not Aurral's connect")
        gate.permitAurralConnect()
        #expect(gate.admit(ping, role: .main) && gate.admit(user, role: .main))
        #expect(!gate.admit(page, role: .main), "only the connect's two calls")
        #expect(!gate.admit(ping, role: .outside) && !gate.admit(user, role: .probe), "only on the library's main transport")
        #expect(!gate.admit(get("http://music.example/rest/getUser?u=jordan&t=abc&s=salt"), role: .main), "another server")
        var posted = user
        posted.httpMethod = "HEAD"
        #expect(!gate.admit(posted, role: .main), "a GET only (a HEAD is refused too)")
        gate.endReconnect()
        #expect(!gate.admit(ping, role: .main) && !gate.admit(user, role: .main), "over with its reconnect")
    }

    @Test func gate_manualStillSendsNothingInAurralOnly() {
        let gate = OfflineGate()
        gate.setMode(.manual)
        gate.setLibraryBases([base])
        gate.beginReconnect()
        gate.permitAurralConnect()
        #expect(!gate.admit(get("http://nas.local:3001/rest/ping?v=1.16.1&c=Magpie&f=json"), role: .probe))
        #expect(!gate.admit(get("http://nas.local:3001/rest/getUser?u=jordan&t=abc&s=salt"), role: .main))
    }

    /// Without a library set (nothing signed in yet, round 28's tests), the ping rule is as before.
    @Test func gate_noLibraryKeepsRound28Rule() {
        let gate = OfflineGate()
        gate.setMode(.automatic)
        #expect(gate.admit(get("http://music.example/rest/ping?v=1.16.1&c=Magpie&f=json"), role: .probe))
        gate.setLibraryBases([base])
        gate.setLibraryBases(nil)
        #expect(gate.admit(get("http://music.example/rest/ping?v=1.16.1&c=Magpie&f=json"), role: .probe))
    }
}
