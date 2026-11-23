import AurralKit
import Foundation

public extension StubAurral {
    /// The default user (an admin), as Aurral's login names them.
    static let defaultUser = AurralUser(id: 1, username: StubAurral.defaultUsername, role: "admin")

    /// A session already signed in as the default user (a live token, no request sent), with the password saved so
    /// it can log in again. Round 29 A fix round 1: seeded with the contract the stub serves now, as if its bootstrap
    /// had been read (a session with no contract refuses every renamed route).
    func signedInSession(password: String? = StubAurral.defaultPassword) -> AurralSession {
        AurralSession(username: Self.defaultUsername, password: password,
                      login: AurralLogin(token: issueToken(), expiresAt: nil, user: Self.defaultUser),
                      contract: servedContract)
    }
}
