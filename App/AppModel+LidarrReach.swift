import Foundation
import LidarrKit

/// Round 34 L1 (owner, 2026-12-09: "I am unable to set up the new music folder for Lidarr in the iPad version where the
/// settings were transfered"; controller ruling). Two dead ends a device can meet with a Lidarr it didn't connect itself
/// (shared sign-ins, K1), and with any Lidarr it can't read:
/// - **Why Lidarr hasn't been read here** (D540): the address not allowed on this device (T2, D439), Local Network off
///   (T3), not answering, the key refused, still reading, offline. The Finds page and the Lidarr page's rows say so, in
///   text with a symbol, and point to the fix; never a bare "No root folder in Lidarr".
/// - **This device's own set-up** (D541, D542): Allow changes and "Set up Magpie in Lidarr" are per device (D439), so a
///   shared Lidarr isn't set up here until both are done here. Finds isn't "set up" until Try can use it, and the Finds
///   page names the steps left and goes to them.
extension AppModel {
    /// Where reading the connected Lidarr stands on this device. Nil without a Lidarr, or while it steps aside (Aurral
    /// only, D391: its page says so).
    var lidarrReach: LidarrReach? {
        guard let lidarr, !lidarrStepsAside else { return nil }
        if isOffline { return .offline }
        if lidarrAwaitingConsent { return .needsAllow }
        guard let status = lidarrStatus else { return .reading }
        if status.reachable {
            // Round 35 L2 (D556): answered, but its folders weren't read: say what failed, never "no root folder".
            switch status.rootsFailure {
            case nil: return .read
            case .keyRejected: return .keyRejected
            case let failure?: return .foldersUnread(failure)
            }
        }
        if status.keyRejected { return .keyRejected }
        if ServerAddress.needsLocalNetworkPermission(lidarr.base), localNetwork.state == .denied { return .localNetworkOff }
        return .notAnswering
    }

    /// Fix round 1 (M5): Try Again's read is under way (its button reads "Reading Lidarr…" and is disabled).
    var isRetryingLidarr: Bool { lidarrRetry != nil }

    /// Try Again: reads Lidarr again, once at a time (a tap while a read runs starts nothing). A read only.
    func retryLidarrRead() {
        guard lidarrRetry == nil else { return }
        lidarrRetry = Task { [weak self] in
            _ = await self?.lidarrAudit()
            self?.lidarrRetry = nil
        }
    }

    /// The steps left on this device before Try uses the Finds folder, once the folder itself is chosen (D542). Empty
    /// when nothing is left (or the Finds folder isn't finished: the page's own rows say what's left there).
    var findsSetUpSteps: [FindsSetUpStep] {
        guard let finds = findsSetup, finds.useFindsFolder, finds.isComplete else { return [] }
        var steps: [FindsSetUpStep] = []
        if !changesAllowed { steps.append(.allowChanges) }
        if lidarrSetup?.isProvisioned != true || lidarrSetup?.findTagId == nil { steps.append(.setUp) }
        return steps.contains(.setUp) ? steps : []
    }

    /// The Finds page's footer line, with this device's steps named when set-up is left (D542). The only footer for a
    /// `FindsStatus` (fix round 1, M1: the status has none, so no caller can show the wrong set-up line).
    var findsFooter: String {
        switch findsStatus {
        case .off: FindsCopy.off
        case .notFinished: FindsCopy.notFinished
        case .needsSetUpAgain: FindsCopy.setUpHere(changesAllowed: changesAllowed)
        case .on: FindsCopy.done
        }
    }
}

/// Round 34 L1 (D540): why the connected Lidarr hasn't been read on this device, or that it has.
enum LidarrReach: Equatable {
    case read
    /// A plain-http public address this device hasn't allowed yet (consent is per device, D439).
    case needsAllow
    /// A home-network address while iOS's Local Network setting is off for Magpie.
    case localNetworkOff
    /// Lidarr answered 401/403: the saved key no longer works.
    case keyRejected
    case notAnswering
    /// Not read yet (the audit is under way).
    case reading
    case offline
    /// Round 35 L2 (D556): Lidarr answered, but reading its root folders failed (never shown as "no root folder").
    case foldersUnread(LidarrReadFailure)

    /// The cases Try Again reads again for.
    var retries: Bool {
        switch self {
        case .notAnswering, .foldersUnread: true
        default: false
        }
    }
}

/// Round 34 L1 (D542): a step left on this device before Finds is in use.
enum FindsSetUpStep: Equatable {
    case allowChanges
    case setUp
}

/// Round 34 L1 (D540): the words for `LidarrReach`. Settings copy, so Lidarr is named; the device is `DeviceCopy`'s.
enum LidarrReachCopy {
    /// The full line, with where the fix is.
    static func line(_ reach: LidarrReach) -> String {
        let here = DeviceCopy.thisIPhone
        return switch reach {
        case .read: ""
        case .needsAllow: "Lidarr hasn\u{2019}t been reached from \(here) yet. Allow this address in Settings \u{203A} Lidarr."
        case .localNetworkOff:
            "Lidarr can\u{2019}t be reached from \(here) while local network access is off. Turn it on in Settings \u{203A} Navidrome."
        case .keyRejected: "Lidarr no longer accepts the API key saved on \(here). Connect Lidarr again in Settings \u{203A} Lidarr."
        case .notAnswering: "Lidarr isn\u{2019}t answering \(here) right now. Check it\u{2019}s running and reachable from here, then try again."
        case .reading: "Reading Lidarr\u{2019}s folders\u{2026}"
        case .offline: "You\u{2019}re offline. Lidarr is read again once you\u{2019}re back online."
        case .foldersUnread(let failure):
            "Lidarr answered \(here), but its folders couldn\u{2019}t be read (\(what(failure))). Try again in a moment."
        }
    }

    /// Round 35 L2 (D556): what failed, in plain words.
    static func what(_ failure: LidarrReadFailure) -> String {
        switch failure {
        // Fix round 1 (M3): `lidarrReach` turns a refused key into `.keyRejected` (its own line and Connect Lidarr
        // Again), so this is never shown; it is kept so the switch stays exhaustive without a `default`.
        case .keyRejected: "the API key was refused"
        case .http(let status): "it answered with error \(status)"
        case .unreadable: "its answer wasn\u{2019}t a list of folders"
        case .notAnswering: "it stopped answering"
        case .partial(let read, let listed): "only \(read) of \(listed) could be read"
        }
    }

    /// The short form, for a row's value.
    static func short(_ reach: LidarrReach) -> String {
        switch reach {
        case .read: ""
        case .needsAllow: "Allow this address first"
        case .localNetworkOff: "Local network access is off"
        case .keyRejected: LidarrSummary.keyRejected
        case .notAnswering: "Not answering"
        case .reading: "Reading Lidarr\u{2026}"
        case .offline: "You\u{2019}re offline"
        case .foldersUnread: "Folders couldn\u{2019}t be read"
        }
    }

    static func symbol(_ reach: LidarrReach) -> String {
        switch reach {
        case .read: "checkmark.circle"
        case .needsAllow: "lock.open"
        case .localNetworkOff: "network.slash"
        case .keyRejected: "key"
        case .notAnswering: "wifi.exclamationmark"
        case .reading: "arrow.triangle.2.circlepath"
        case .offline: "wifi.slash"
        case .foldersUnread: "exclamationmark.triangle"
        }
    }

    /// The fix's button, where the notice can take you there.
    static func action(_ reach: LidarrReach) -> String? {
        switch reach {
        case .needsAllow: LidarrConnectCopy.allowAddress
        case .localNetworkOff: "Go to Settings \u{203A} Navidrome"
        case .keyRejected: "Connect Lidarr Again"
        case .notAnswering, .foldersUnread: "Try Again"
        case .read, .reading, .offline: nil
        }
    }

    /// Try Again while its read runs (fix round 1, M5).
    static let retrying = "Reading Lidarr\u{2026}"

    /// Under the Finds folder header while Lidarr hasn't been read: the folders come from Lidarr.
    static let foldersWait = "Lidarr\u{2019}s folders show here once it has been read."
}

/// Round 34 L1 (D541): the Lidarr page's words for this device's own set-up.
enum LidarrPageCopy {
    /// Beside "Set up Magpie in Lidarr" while Allow changes is off; the row goes to the switch.
    static let provisionNeedsAllow = "Turn on \u{201C}Allow Magpie to change your library\u{201D} first"
    /// "New music goes to" when Lidarr was read and has no root folder (D540): what to do.
    static let noRoot = "None yet: add one in Lidarr"
    /// Round 35 L2 (D557): read, and its only root folder is this device's Finds folder.
    static let onlyFinds = "Only your Finds folder: add another in Lidarr"
}
