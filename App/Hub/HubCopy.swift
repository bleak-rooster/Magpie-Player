import Foundation
import HubKit

/// Round 43 I2 (owner, 2026-12-18; plan §6, verbatim): the words of signing in to a Magpie server on iPhone and iPad,
/// running through it, and moving to it. "Magpie server" is the only name used; the services are named only where a
/// settings screen must name them (I3). Device words follow `DeviceCopy` ("this iPhone" / "this iPad").
enum HubCopy {
    // MARK: - First run

    static let rowTitle = "Magpie server"
    static let rowDetail = "Sign in once and your music is ready."
    /// SF Symbol of the row (fallback `key.horizontal` where the first isn't known).
    static let symbol = "person.2.badge.key"
    static let fallbackSymbol = "key.horizontal"

    // MARK: - Sign-in

    static let heading = "Sign in to your Magpie server"
    static let address = "Address"
    static let addressPlaceholder = "https://music.example"
    static let username = "Username"
    static let password = "Password"
    static let signIn = "Sign in"
    static let footer = "Your Magpie server keeps the sign-ins for your music, so you don't enter them here."

    static let wrongSignIn = "That username and password didn't work."
    static let busy = "Too many tries. Wait a minute, then try again."
    static let notMagpie = "That address isn't a Magpie server. Check it and try again."
    static let hubOff = "This Magpie doesn't have accounts turned on. Whoever runs it can turn them on."
    static let setupNeeded = "This Magpie server has no accounts yet. Open it in a browser to create the first one."
    static let passwordChangeRequired = "Choose a new password on your Magpie server first, then sign in here."
    static let openServer = "Open Magpie server"
    static let newerServer = "This Magpie server is newer than this app. Update Magpie, then sign in."
    static let misdirected = "This Magpie server doesn't answer to that address. Whoever runs it can add it."
    static let unavailable = "Magpie's server can't open its accounts right now. Whoever runs it can check its data folder."

    /// "This address isn't encrypted." (the Navidrome form's words, D74/D460) before the password goes over plain http
    /// to a public address.
    static let plainHTTPTitle = ConnectErrorCopy.plainHTTPTitle
    static let plainHTTPMessage = ConnectErrorCopy.plainHTTPMessage
    static let plainHTTPConfirm = ConnectErrorCopy.plainHTTPConfirm

    /// Signed out by the server (`signed_out`): "Your Magpie server signed this iPhone out. Sign in again to carry on."
    static func signedOut(_ device: DeviceCopy.Device = DeviceCopy.current) -> String {
        "Your Magpie server signed \(DeviceCopy.words(for: device).thisIPhone) out. Sign in again to carry on."
    }

    /// What a failed sign-in says. Unreachable addresses use today's Connect lines (`ConnectErrorCopy`).
    static func message(for error: Error, address: URL? = nil) -> String {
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
        case HubError.transport, HubError.offHub, HubError.signedOut, HubError.refused:
            return ConnectErrorCopy.unreachable(address.flatMap(ConnectErrorCopy.hostAndPort) ?? "your Magpie server")
        default: return ConnectErrorCopy.message(for: error)
        }
    }

    /// The temporary-password refusal offers the server's own page (no dead button: it opens in Safari).
    static func offersOpenServer(for error: Error) -> Bool { (error as? HubError) == .passwordChangeRequired }

    // MARK: - Settings (I3 reads these)

    static func signedInAs(_ username: String) -> String { "Signed in as \(username)" }
    static let keepsSignIns = "Your Magpie server keeps the sign-ins for your music. Change them there."
    static let signOut = "Sign out"
    static let signOutConfirm = "Sign out of your Magpie server? Magpie forgets this device's sign-in."
    static let sharingLine = "Each device signs in to your Magpie server itself."

    /// A service's state line (text plus its symbol, D3).
    static func state(_ state: HubServiceState) -> (text: String, symbol: String)? {
        switch state {
        case .ready: return (text: "Through your Magpie server", symbol: "checkmark.circle")
        case .needsSignIn: return (text: "Add your sign-in on your Magpie server", symbol: "person.crop.circle.badge.exclamationmark")
        case .signInRefused: return (text: "Your Magpie server couldn't sign in. Update it there.", symbol: "exclamationmark.triangle")
        case .notPermitted: return (text: "Not turned on for you. Ask whoever runs your Magpie server.", symbol: "lock")
        case .notSetUp: return nil
        }
    }

    /// "Not set up on your Magpie server: AudioMuse-AI, Soulseek (slskd)."
    static func notSetUp(_ names: [String]) -> String? {
        names.isEmpty ? nil : "Not set up on your Magpie server: \(names.joined(separator: ", "))."
    }

    // MARK: - Moving (§4.9; owner answer 7)

    static let moveRow = "Move to a Magpie server"
    static let moveRowDetail = "Keep your settings and downloads, and sign in once for all your music."
    static let checking = "Checking it's the same music…"
    static let moved = "Moved. Your settings and downloads came with you."
    static let movedWithoutLidarr = "Magpie won't change what you brought in before from here, as it couldn't be sure it's the same Lidarr. Sign in directly again to keep or let those go."
    static let slskdOff = "Download clean-up is switched off here. Switch it on again in Soulseek (slskd) if you want it."
    static let listenBrainzHeld = "Plays waiting for ListenBrainz stay with your earlier account."
    static func notTheSame(_ device: DeviceCopy.Device = DeviceCopy.current) -> String {
        "This Magpie server's music doesn't look like the music on \(DeviceCopy.words(for: device).thisIPhone), so nothing was moved."
    }
    static let startFresh = "Start fresh with the Magpie server"
    static let startFreshDetail = "Your music here stays as it is, for when you sign in directly again."
    static let stayAsIAm = "Stay as I am"
    static let couldntCheck = "Magpie couldn't check your music just now. Nothing has changed. Try again in a moment."
    static let moveBusy = "Magpie is bringing in music right now. Try again when it's finished."
    static let moveOffline = "You're offline. Move when you're back online."
    static func earlierSignInsKept(_ device: DeviceCopy.Device = DeviceCopy.current) -> String {
        "Your earlier sign-ins are still on \(DeviceCopy.words(for: device).thisIPhone), so you can go back."
    }
    static let signInDirectly = "Sign in directly instead"
    static let signInDirectlyDetail = "Magpie uses your earlier sign-ins and keeps your settings and downloads."
    static let forgetEarlier = "Forget earlier sign-ins"
    static let forgetEarlierConfirm = "Forget your earlier sign-ins? You'd need to type them again to go back."
    static func signOutAfterMoveConfirm(_ device: DeviceCopy.Device = DeviceCopy.current) -> String {
        "Sign out of your Magpie server? Magpie forgets this device's sign-in, your earlier sign-ins and the downloads on \(DeviceCopy.words(for: device).thisIPhone). To keep them, choose Sign in directly instead."
    }
}
