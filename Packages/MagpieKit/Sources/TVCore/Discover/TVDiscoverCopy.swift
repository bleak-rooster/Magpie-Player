import AurralKit
import Foundation
import NavidromeKit

/// Round 33 A1 (owner, 2026-12-08): the TV's Discover and Aurral sign-in words (D518, D520). Discover talks about music;
/// only Settings › Aurral names the service (as the phone's `AurralCopy`, whose sign-in lines these are). Nothing here
/// offers to download, retry, refresh, create, edit or delete.
public enum TVDiscoverCopy {
    public static let title = "Discover"

    // MARK: Discover

    public static let noneTitle = "Nothing in Discover yet"
    public static let noneLine = "Your flows and the playlists made for you show here once they\u{2019}re ready."
    /// D271's words for an item no playlist is known to be.
    public static let notReady = "Not ready yet. Check back later."
    public static let unreachableLine = "Discover isn\u{2019}t answering right now. Your playlists still play."
    /// Aurral ended the session and the saved password no longer works.
    public static let signInAgain = "Discover signed you out. Sign in again in Settings."
    /// Fix round 1 (controller ruling, tab bar): the always-present tab without Aurral, and with an Aurral library.
    public static let notConnectedTitle = "Your flows show here"
    public static let notConnectedLine = "Connect Aurral in Settings \u{203A} Aurral to see your flows and Aurral playlists here."
    public static let aurralLibraryTitle = "Discover isn\u{2019}t available"
    public static let aurralLibraryLine = "Discover isn\u{2019}t available on this Apple TV while your library comes from Aurral."
    /// Fix round 1 (task review M2): asked to sign in again before anything was read.
    public static let signInAgainTitle = "Sign in to Aurral again"
    /// Aurral answered 403 for the flows (`accessFlow` is off for this user, round 14): Discover says so, quietly.
    public static let notPermitted = "Your account can\u{2019}t see flows. Ask whoever runs your server."

    /// Round 34 D1 (owner, 2026-12-08): Discover under Yours with nothing of the user's own (proposed D528).
    public static let noneOfYoursTitle = "Nothing of yours in Discover yet"
    public static let noneOfYoursLine = "Flows and playlists you made show here. Choose All to see everyone\u{2019}s."
    /// D205's words under another user's tile, and what VoiceOver says for them.
    public static func madeBy(_ owner: String) -> String { "made by \(owner)" }
    /// Fix round 1 (F6): the caption for another user's item Aurral gave no name for ("made by someone else").
    public static let someoneElse = "someone else"

    public static func emptyTitle(_ kind: TVDiscoverItem.Kind) -> String {
        kind == .flow ? "No songs in this flow yet" : "No songs in this playlist yet"
    }

    public static let emptyLine = "Songs show here once they\u{2019}re in your library. Check back later."

    /// "Getting songs: 3 of 10" (the phone's `DiscoverCopy.progress`).
    public static func progress(_ p: AurralProgress) -> String { "Getting songs: \(p.done) of \(p.total)" }

    public static func kindName(_ kind: TVDiscoverItem.Kind) -> String { kind == .flow ? "Flow" : "Playlist" }

    /// "Flow · 25 songs".
    public static func itemLine(_ kind: TVDiscoverItem.Kind, songs: Int) -> String {
        "\(kindName(kind)) \u{00B7} \(TVBrowseCopy.songCount(songs))"
    }

    // MARK: Settings › Aurral (the phone's AurralCopy, on the TV)

    public static let settingsTitle = "Aurral"
    public static let signInFooter = "Sign in with your Aurral account: Discover shows your own flows and playlists. Your password stays on this Apple TV so Magpie can sign in again when Aurral asks. Magpie only reads Aurral here: nothing is downloaded or changed."
    public static let signOutFooter = "Signs out of Aurral and forgets the address, your account and your password on this Apple TV. Nothing else in Aurral changes."
    public static let noAddress = "Add the address of your Aurral server."
    public static let badLogin = "That username or password didn\u{2019}t work."
    public static let rateLimited = "Too many tries. Wait a few minutes, then try again."
    public static let signedOut = "Aurral signed you out. Sign in again to keep Discover up to date."
    public static let notAurral = "That address answered, but it doesn\u{2019}t look like Aurral."
    public static let generic = "Something went wrong talking to Aurral. Try again in a moment."
    public static let plainHTTPMessage = "Your Aurral password, and the session Magpie keeps for 30 days, will be sent in the clear. Use an https:// address when you can."
    public static let signOutTitle = "Sign out of Aurral?"
    /// Aurral as the TV's library (R29 E1's Aurral only) isn't on the TV this round (R4): its row says so.
    public static let notWithAurralLibrary = "Sign in to Navidrome to use Discover on this Apple TV."

    /// "jordan · 3.0.1", or "jordan" when Aurral didn't say its version (the phone's `AurralCopy.summary`).
    public static func signedInValue(username: String, version: String?) -> String {
        guard let version, !version.isEmpty else { return username }
        return "\(username) \u{00B7} \(version)"
    }

    /// The one line for a failed Aurral sign-in.
    public static func message(for error: Error) -> String {
        switch error {
        case AurralError.badLogin: return badLogin
        case AurralError.rateLimited: return rateLimited
        case AurralError.signInNeeded, AurralError.unauthorized: return signedOut
        case AurralError.notFound, AurralError.decoding: return notAurral
        case TVSignInError.noAddress: return noAddress
        case TVSignInError.invalidAddress(let text): return TVSignInCopy.invalidAddress(text)
        case TVSignInError.credentialsInAddress: return TVSignInCopy.credentialsInAddress
        case TVSignInError.missingCredentials: return badLogin
        case TVSignInError.consentRequired: return plainHTTPMessage
        case is URLError: return TVSignInCopy.message(for: error, source: .navidrome)
        default: return generic
        }
    }
}
