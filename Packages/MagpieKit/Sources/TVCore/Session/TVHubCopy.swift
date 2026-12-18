import Foundation
import HubKit
import NavidromeKit

/// Round 43 I4 (owner, 2026-12-18; plan §6; D676, D679): what the Apple TV says about its Magpie server, §6's words with
/// "this Apple TV". Two departures, both because the TV has no such thing to offer (no dead buttons, nothing untrue):
/// no "Open Magpie server" (tvOS has no web browser to open it in), and no "downloads" in the moving lines (the TV
/// keeps none, PD12).
public enum TVHubCopy {
    // Sign-in (§6 "Sign-in (web and apps)").
    public static let firstRunLine = "Sign in once and your music is ready."
    public static let heading = "Sign in to your Magpie server"
    public static let address = "Address"
    public static let addressPlaceholder = "https://music.example"
    public static let username = "Username"
    public static let password = "Password"
    public static let signIn = "Sign in"
    public static let footer = "Your Magpie server keeps the sign-ins for your music, so you don't enter them here."

    public static let wrongSignIn = "That username and password didn't work."
    public static let busy = "Too many tries. Wait a minute, then try again."
    public static let notMagpie = "That address isn't a Magpie server. Check it and try again."
    public static let hubOff = "This Magpie doesn't have accounts turned on. Whoever runs it can turn them on."
    public static let setupNeeded = "This Magpie server has no accounts yet. Open it in a browser to create the first one."
    public static let passwordChangeRequired = "Choose a new password on your Magpie server first, then sign in here."
    public static let newerServer = "This Magpie server is newer than this app. Update Magpie, then sign in."
    public static let misdirected = "This Magpie server doesn't answer to that address. Whoever runs it can add it."
    public static let unavailable = "Magpie's server can't open its accounts right now. Whoever runs it can check its data folder."
    public static let signedOut = "Your Magpie server signed this Apple TV out. Sign in again to carry on."
    /// §6's TV line for a service the TV needs that isn't ready (its library, or Aurral for Discover).
    public static let setUpThere = "Set this up on your Magpie server."

    // Settings (§6 "Apps, Magpie server mode").
    public static let settingsTitle = "Magpie server"
    public static func signedInAs(_ username: String) -> String { "Signed in as \(username)" }
    public static let signedInAsLabel = "Signed in as"
    public static let keepsSignIns = "Your Magpie server keeps the sign-ins for your music. Change them there."
    public static let signOut = "Sign out"
    public static let signOutConfirm = "Sign out of your Magpie server? Magpie forgets this device's sign-in."
    /// §6's confirm while earlier sign-ins are kept, without the downloads the TV doesn't have.
    public static let signOutConfirmWithEarlier = "Sign out of your Magpie server? Magpie forgets this device's sign-in and your earlier sign-ins. To keep them, choose Sign in directly instead."
    public static let throughServer = "Through your Magpie server"

    // Moving (§6 "Moving", "this Apple TV"; no downloads on a TV).
    public static let moveRow = "Move to a Magpie server"
    public static let moveLine = "Keep your settings, and sign in once for all your music."
    public static let checking = "Checking it's the same music…"
    public static let moved = "Moved. Your settings came with you."
    public static let notTheSame = "This Magpie server's music doesn't look like the music on this Apple TV, so nothing was moved."
    public static let startFresh = "Start fresh with the Magpie server"
    public static let startFreshLine = "Your music here stays as it is, for when you sign in directly again."
    public static let stayAsIAm = "Stay as I am"
    public static let couldntCheck = "Magpie couldn't check your music just now. Nothing has changed. Try again in a moment."
    public static let earlierKept = "Your earlier sign-ins are still on this Apple TV, so you can go back."
    public static let signInDirectly = "Sign in directly instead"
    public static let signInDirectlyLine = "Magpie uses your earlier sign-ins and keeps your settings."

    /// The one line for a sign-in that stopped. Unreachable addresses use today's lines (`TVSignInCopy`).
    public static func message(for error: Error, address: String) -> String {
        switch error {
        case HubError.wrongSignIn: return wrongSignIn
        case HubError.busy: return busy
        case HubError.notMagpie, HubError.badAnswer: return notMagpie
        case HubError.hubOff: return hubOff
        case HubError.setupNeeded: return setupNeeded
        case HubError.passwordChangeRequired: return passwordChangeRequired
        case HubError.newerServer: return newerServer
        case HubError.misdirected: return misdirected
        case HubError.unavailable: return unavailable
        case HubError.signedOut: return signedOut
        case HubError.transport:
            let host = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines))?.host(percentEncoded: false)
            return TVSignInCopy.unreachable(host ?? "your music server")
        case TVHubSignInError.libraryNotReady: return setUpThere
        default: return TVSignInCopy.message(for: error, source: .navidrome)
        }
    }
}

/// Round 43 I4 (D676): a Magpie server sign-in that worked, but with no library ready for this user on it (no Navidrome
/// or Aurral sign-in saved there): the TV signs the device out again and says to set it up there.
public enum TVHubSignInError: Error, Equatable, Sendable {
    case libraryNotReady
}
