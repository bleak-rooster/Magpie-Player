import Foundation
import MagpieCore

/// A signed-in AudioMuse-AI (Round 41 A1, D601), shaped like `AurralSession`. The session token is held in this actor's
/// memory only: AudioMuse-AI gives it 8 hours and no way to renew it, so the first use signs in and a 401 signs in again
/// with the password the Keychain keeps. One sign-in at a time, shared by every call waiting on it; a refused password
/// is never tried again (`needsSignIn`); after any other failure, none for 30 seconds.
actor AudioMuseSession: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// Sends one sign-in: the token, or nil when the server says it has no sign-in. Throws `AudioMuseError`.
    typealias SignIn = @Sendable (_ username: String, _ password: String) async throws -> String?

    private let username: String
    private let password: String
    private let signIn: SignIn
    private let onRefused: @Sendable () -> Void
    private let now: @Sendable () -> Date
    private var token: String?
    /// The server said it has no sign-in: reads go without a token until one is refused.
    private var isOpen = false
    private var renewing: Task<String?, any Error>?
    private var backoff: (until: Date, error: any Error)?
    /// The password was refused, or there is none and the server wants one: nothing more is asked until the user signs in
    /// again in Settings.
    private(set) var needsSignIn = false

    static let failureBackoff: TimeInterval = 30

    init(username: String, password: String, signIn: @escaping SignIn, onRefused: @escaping @Sendable () -> Void,
         now: @escaping @Sendable () -> Date) {
        self.username = username; self.password = password
        self.signIn = signIn; self.onRefused = onRefused; self.now = now
    }

    /// The token without signing in: the probe asks first, so only AudioMuse-AI is ever sent the password.
    func held() throws -> String? {
        if needsSignIn { throw AudioMuseError.needsSignIn }
        return token
    }

    /// What to send: the token, signing in first when there is a password and no token yet; nil for none.
    func current() async throws -> String? {
        if let token = try held() { return token }
        return isOpen || !hasPassword ? nil : try await renew(after: nil, afterRefusal: false)
    }

    /// The server refused `stale`: a new token, unless another call already got one (then that one).
    func renew(after stale: String?) async throws -> String? {
        try await renew(after: stale, afterRefusal: true)
    }

    /// The server refused a token it had just given: it is dropped, and nothing signs in again for a while.
    func refusedAgain(_ fresh: String?) -> AudioMuseError {
        if token == fresh {
            token = nil
            waitAfter(AudioMuseError.needsSignIn)
        }
        return .needsSignIn
    }

    private var hasPassword: Bool { !username.isEmpty && !password.isEmpty }

    private func waitAfter(_ error: any Error) { backoff = (now().addingTimeInterval(Self.failureBackoff), error) }

    private func renew(after stale: String?, afterRefusal: Bool) async throws -> String? {
        if let token, token != stale { return token }
        if let renewing { return try await renewing.value }
        guard !needsSignIn, hasPassword else {
            needsSignIn = true
            throw AudioMuseError.needsSignIn
        }
        if let backoff, now() < backoff.until { throw backoff.error }
        // A task of its own: a caller that leaves doesn't end the sign-in the others wait for. It settles this actor's
        // state before anyone waiting is told.
        let task = Task { try await self.performSignIn(afterRefusal: afterRefusal) }
        renewing = task
        return try await task.value
    }

    private func performSignIn(afterRefusal: Bool) async throws -> String? {
        defer { renewing = nil }
        do {
            let fresh = try await signIn(username, password)
            // No sign-in there, yet the read wants one: whatever it is, it isn't AudioMuse-AI.
            if fresh == nil, afterRefusal { throw AudioMuseError.notAudioMuse }
            token = fresh
            isOpen = fresh == nil
            backoff = nil
            return fresh
        } catch {
            token = nil
            if error as? AudioMuseError == .needsSignIn {
                needsSignIn = true
                onRefused()
            } else {
                waitAfter(error)
            }
            throw error
        }
    }

    // MARK: - The token on the wire

    static let cookieName = "audiomuse_jwt"

    /// The token as the one cookie AudioMuse-AI reads.
    static func cookie(_ token: String) -> String { "\(cookieName)=\(token)" }

    /// The token in a sign-in's `Set-Cookie`: the value of the one cookie named exactly `audiomuse_jwt`. Nil when there is
    /// none, more than one, or it doesn't look like a token: when in doubt, it isn't AudioMuse-AI. URLSession joins
    /// several `Set-Cookie` headers with commas, and a date inside one holds a comma too, so each part is read by name.
    static func token(fromSetCookie header: String?) -> String? {
        let values = (header ?? "").split(separator: ",").compactMap { part -> String? in
            let pair = part.prefix { $0 != ";" }.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2, pair[0].trimmingCharacters(in: .whitespaces) == cookieName else { return nil }
            return pair[1].trimmingCharacters(in: .whitespaces)
        }
        guard values.count == 1, isToken(values[0]) else { return nil }
        return values[0]
    }

    /// A JWT: three base64url parts, at most 4,096 bytes. Nothing that could end a header or a cookie passes.
    static func isToken(_ text: String) -> Bool {
        guard text.utf8.count <= 4_096 else { return false }
        let parts = text.utf8.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        return parts.count == 3 && parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { byte in
                switch byte {
                case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                     UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"): true
                default: false
                }
            }
        }
    }

    // Never the name, the password or the token.
    nonisolated var description: String { "AudioMuseSession" }
    nonisolated var debugDescription: String { description }
    nonisolated var customMirror: Mirror { Mirror(self, children: [:]) }
}
