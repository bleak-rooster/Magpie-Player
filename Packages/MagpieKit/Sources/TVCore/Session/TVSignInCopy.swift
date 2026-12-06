import Foundation
import MagpieCore
import NavidromeKit

/// Round 32 T1 (owner, 2026-12-06): what the TV's sign-in says. The phone's words verbatim (App/Screens/Connect/
/// ConnectErrorCopy.swift; plan §5.3), kept here because the phone's copy hangs off `AppModel` and names the phone.
/// Only the lines a TV can meet: no simulator certificate hint, no Local Network settings path (tvOS asks once and
/// has no per-app switch to point at) (D461).
public enum TVSignInCopy {
    public static let badCredentials = "That username or password didn't work."
    public static let noAddress = "Add the address of your music server."
    public static let generic = "Something went wrong talking to your music server. Try again in a moment."
    public static let unexpectedData = "Your music server sent something Magpie didn't expect."
    public static let notAMusicServer = "That address answered, but it doesn't look like a music server. If a sign-in page sits in front of it, use an address that reaches the server directly."
    public static let credentialsInAddress = "Leave your username and password out of the address. Enter them in the fields below."
    public static let plainHTTPTitle = "This address isn't encrypted."
    public static let plainHTTPMessage = "Your password will be sent in the clear. Use an https:// address when you can."
    public static let plainHTTPConfirm = "Send Anyway"
    public static let httpsNotAnswering = "That address doesn't answer over https. If your server uses plain http, type http:// in front."
    public static let untrustedCertificate = "Your server's certificate isn't trusted by this device yet. Install the certificate authority that signed it, then try again."

    public static func unreachable(_ host: String) -> String {
        "Couldn't reach \(host). Check the address and that the server is running."
    }

    public static func invalidAddress(_ text: String) -> String {
        "\u{201C}\(text)\u{201D} doesn't look like a web address."
    }

    /// The one line for a failed sign-in. Aurral's "needs Aurral 3" line for an Aurral that answered the protocol
    /// error (R29 D, `LibraryFlavour.olderAurral`).
    public static func message(for error: Error, source: TVLibrarySource) -> String {
        switch error {
        case TVSignInError.noAddress: return noAddress
        case TVSignInError.invalidAddress(let text): return invalidAddress(text)
        case TVSignInError.credentialsInAddress: return credentialsInAddress
        // The phone sends an empty field and the server refuses it; the TV says the same without asking.
        case TVSignInError.missingCredentials: return badCredentials
        case TVSignInError.consentRequired: return plainHTTPMessage
        case NavidromeError.badCredentials: return badCredentials
        case NavidromeError.noReachableServer: return unreachable("your music server")
        case NavidromeError.unexpectedResponse: return notAMusicServer
        case NavidromeError.unexpectedData: return source == .aurral ? LibraryFlavour.olderAurral : unexpectedData
        case let e as URLError:
            if [.serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateHasBadDate,
                .serverCertificateNotYetValid].contains(e.code) { return untrustedCertificate }
            if e.failingURL?.scheme?.lowercased() == "https",
               [.secureConnectionFailed, .cannotParseResponse, .badServerResponse].contains(e.code) { return httpsNotAnswering }
            let host = e.failingURL.flatMap { url in url.host.map { h in url.port.map { "\(h):\($0)" } ?? h } }
            return unreachable(host ?? "your music server")
        default: return generic
        }
    }
}
