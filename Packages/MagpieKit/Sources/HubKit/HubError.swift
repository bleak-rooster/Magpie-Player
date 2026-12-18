import Foundation
import MagpieCore

/// Round 43 I1 (owner, 2026-12-18; D652): the Magpie server's own refusal codes (plan §4.4), sent as
/// `{"magpieHubError": "<code>"}` with `X-Magpie-Hub-Error: <code>` and `X-Magpie-Refusal: 1`.
public enum HubErrorCode: String, CaseIterable, Sendable {
    case signedOut = "signed_out"
    case wrongSignIn = "wrong_sign_in"
    case serviceSignInNeeded = "service_sign_in_needed"
    case serviceSignInRefused = "service_sign_in_refused"
    case passwordChangeRequired = "password_change_required"
    case notAdmin = "not_admin"
    case notPermitted = "not_permitted"
    case notSetUp = "not_set_up"
    case alreadySetUp = "already_set_up"
    case usernameTaken = "username_taken"
    case lastAdmin = "last_admin"
    case tooMany = "too_many"
    case unencryptedNeedsOk = "unencrypted_needs_ok"
    case inviteExpired = "invite_expired"
    case badRequest = "bad_request"
    case weakPassword = "weak_password"
    case serviceRefused = "service_refused"
    case notThatServer = "not_that_server"
    case keyRefused = "key_refused"
    case busy
    case hubUnavailable = "hub_unavailable"

    /// The status the server sends the code with (§4.4).
    public var status: Int {
        switch self {
        case .signedOut, .wrongSignIn, .serviceSignInNeeded, .serviceSignInRefused: 401
        case .passwordChangeRequired, .notAdmin, .notPermitted: 403
        case .notSetUp: 404
        case .alreadySetUp, .usernameTaken, .lastAdmin, .tooMany, .unencryptedNeedsOk: 409
        case .inviteExpired: 410
        case .badRequest, .weakPassword: 400
        case .serviceRefused, .notThatServer, .keyRefused: 422
        case .busy: 429
        case .hubUnavailable: 503
        }
    }
}

/// Round 43 I1 (owner, 2026-12-18; D652): what went wrong talking to a Magpie server, in the words the apps act on
/// (plan §5 I1 item 1). The sign-in screens map each to §6's copy (I2, I4).
public enum HubError: Error, Equatable, Sendable {
    /// No, an unknown, a revoked or an expired device credential: back to the sign-in.
    case signedOut
    /// The username or password didn't work.
    case wrongSignIn
    /// The account has a temporary password: choose a new one on the server's page first.
    case passwordChangeRequired
    /// The server has no accounts yet (`state: setup`).
    case setupNeeded
    /// The address is a Magpie web player without accounts turned on (`state: off`).
    case hubOff
    /// The server can't open its accounts (`state: unavailable`, or `hub_unavailable`).
    case unavailable
    /// The address answered, but not as a Magpie server (or isn't a web address at all).
    case notMagpie
    /// A Magpie server speaking a newer contract than this app (`api` > 1).
    case newerServer
    /// Too many tries or a full queue: wait this many seconds (1…900).
    case busy(retryAfter: Int)
    /// 421 with the refusal header: the server doesn't answer to the Host this address names (W129).
    case misdirected
    /// `HubTransport` refused a request to anywhere but the Magpie server (nothing was sent).
    case offHub
    /// An answer that didn't read: too big, too deep, the wrong shape, a name too long, a token not in Magpie's shape,
    /// or a refusal code this app doesn't know. Never guessed at.
    case badAnswer
    /// Any other refusal code (§4.4): the service's sign-in needed or refused, not permitted, not set up, …
    case refused(HubErrorCode)
    /// The request didn't get an answer.
    case transport(TransportFailure)

    public enum TransportFailure: Sendable, Equatable { case unreachable, timedOut }

    /// The most `Retry-After` is honoured for, and what a missing or unreadable one means.
    static let maxRetryAfter = 900
    static let defaultRetryAfter = 60

    /// The server's own refusal in `response`, or nil when it isn't one (a body nobody named, an upstream's answer).
    /// The code is read from `X-Magpie-Hub-Error` first, then the body's `magpieHubError`; a 421 carrying
    /// `X-Magpie-Refusal` is `misdirected` whatever its body.
    public static func from(_ response: HTTPURLResponse, body: Data) -> HubError? {
        if response.statusCode == 421, response.value(forHTTPHeaderField: "X-Magpie-Refusal") != nil { return .misdirected }
        let named = response.value(forHTTPHeaderField: "X-Magpie-Hub-Error")?.trimmingCharacters(in: .whitespaces)
        guard let text = named ?? HubContract.errorCodeText(in: body) else { return nil }
        guard let code = HubErrorCode(rawValue: text) else { return .badAnswer }
        switch code {
        case .signedOut: return .signedOut
        case .wrongSignIn: return .wrongSignIn
        case .passwordChangeRequired: return .passwordChangeRequired
        case .hubUnavailable: return .unavailable
        case .busy: return .busy(retryAfter: retryAfter(response.value(forHTTPHeaderField: "Retry-After")))
        default: return .refused(code)
        }
    }

    /// Whole seconds, 1…900; 60 when it doesn't read.
    static func retryAfter(_ header: String?) -> Int {
        guard let text = header?.trimmingCharacters(in: .whitespaces), !text.isEmpty, text.count <= 9,
              text.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }), let seconds = Int(text), seconds > 0 else {
            return defaultRetryAfter
        }
        return min(seconds, maxRetryAfter)
    }

    /// A transport's failure, as the apps tell it: unreachable, timed out, or an answer too big to be one.
    static func from(transport error: any Error) -> any Error {
        if error is CancellationError { return error }
        if error is ResponseTooLarge { return HubError.badAnswer }
        if let hub = error as? HubError { return hub }
        if let url = error as? URLError {
            if url.code == .cancelled { return CancellationError() }
            return HubError.transport(url.code == .timedOut ? .timedOut : .unreachable)
        }
        return HubError.transport(.unreachable)
    }
}
