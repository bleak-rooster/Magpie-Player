import Foundation
@testable import AurralKit
import Testing

/// Round 37 A (owner, 2026-12-13: "Old and deleted aurral playlists/flows are still visible … It should match aurral for
/// that user", D570): a status read for a known user is Aurral's whole answer for that user, so what it no longer lists
/// is gone. With no user (Z1's fail-closed scoping) it lists nothing and proves nothing.
@Suite struct StatusUserKnownTests {
    private let jordan = AurralUser(id: 1, username: "jordan", role: "user")

    @Test func aStatusScopedToAUserIsThatUsersWholeAnswer() {
        let status = AurralStatus(flows: [AurralFlow(id: "f1", name: "Weekly Flow", ownerUserId: 1)])
        #expect(status.scoped(to: jordan).userKnown, "scoped to jordan: what it doesn't list, jordan doesn't have")
        #expect(AurralStatus(flows: []).scoped(to: jordan).userKnown, "an empty answer for a known user is still an answer")
    }

    /// R37A fix round 1 (I1): a 2xx answer that held no `flows` list (`{}`, `{"error":…}`) proves nothing, even scoped to
    /// a known user; a body with an empty list is an answer.
    @Test func aBodyWithoutAFlowsListProvesNothing() throws {
        for body in [#"{}"#, #"{"error":"Internal"}"#, #"{"flows":"nope"}"#] {
            #expect(!(try AurralStatus.decode(Data(body.utf8))).scoped(to: jordan).userKnown, "\(body)")
        }
        #expect(try AurralStatus.decode(Data(#"{"flows":[]}"#.utf8)).scoped(to: jordan).userKnown)
    }

    /// R37A fix round 1 (M4): a list cut at `aurralListCap` isn't the whole answer: nothing is inferred gone from it.
    @Test func aCappedListProvesNothing() throws {
        let flows = (0..<aurralListCap).map { #"{"id":"f\#($0)","name":"F\#($0)","ownerUserId":1}"# }.joined(separator: ",")
        #expect(!(try AurralStatus.decode(Data(#"{"flows":[\#(flows)]}"#.utf8))).scoped(to: jordan).userKnown)
    }

    @Test func noUserProvesNothing() {
        let status = AurralStatus(flows: [AurralFlow(id: "f1", name: "Weekly Flow", ownerUserId: 1)])
        #expect(!status.scoped(to: nil).userKnown)
        #expect(!status.userKnown, "an unscoped status (decoded, or made by a test) proves nothing")
    }
}
