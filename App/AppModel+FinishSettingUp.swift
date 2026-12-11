import Foundation
import LidarrKit
import MagpieCore
import NavidromeKit

/// Round 36 F1 (owner, 2026-12-12: "I have managed to update the where new music goes option but I am still left with the
/// review settings at the top of the home screen. Ensure that everything can be completed easily from the review settings
/// option and that it updates accordingly. There should be no errors left with this setting").
///
/// The cause (D560): on the iPad that took the iPhone's settings and sign-ins, Home's card stays while Try can't work
/// here or Finds is half set up (`showsFinishSettingUp`). After R35L2's "Use <path>", three things were still left, none
/// of them named: Allow changes (per device, off on a Lidarr that came by shared sign-ins, D439), "Set up Magpie in
/// Lidarr" (per device, D542, although the iPhone had made every profile and tag), and, with Finds on, the Finds library
/// (the settings carry the library's id, never the Finds set-up, D431). Review opened the long Lidarr page, whose first
/// row the owner fixed; the switch and the set-up button were further down, under other settings, and nothing said they
/// were what kept the card.
///
/// The fix: Review opens one checklist of exactly what keeps the card (D560, D562), each step done in place, and the
/// iPhone's set-up is found by reads (D561) so it is never made twice. "All set" is the card's own rule, so the two can't
/// disagree.
extension AppModel {
    /// Home's card's checklist for the connected Lidarr. Nil without one, or while it steps aside (Aurral only, D391).
    var setUpChecklist: SetUpChecklist? {
        guard let lidarr, !lidarrStepsAside else { return nil }
        var steps: [SetUpStep] = []
        var done = Set<SetUpStep>()
        func add(_ step: SetUpStep, done isDone: Bool) {
            steps.append(step)
            if isDone { done.insert(step) }
        }
        // Consent is per device (D439): a step only for a plain-http public address, done once allowed here.
        if ServerAddress.isUnencryptedPublic(lidarr.base) { add(.allowAddress, done: !lidarrAwaitingConsent) }
        add(.allowChanges, done: changesAllowed)
        add(.setUpLidarr, done: setUpLidarrDone)
        add(.newMusicRoot, done: lidarrSetup?.rootFolderPath != nil)
        // Finds off is a choice, not a step left (B-M2): its steps are listed only while it is on.
        if let finds = findsSetup, finds.useFindsFolder {
            add(.findsFolder, done: finds.findsRoot != nil)
            add(.findsLibrary, done: finds.isComplete)
        }
        // Lidarr not read here: why, and its fix, above the steps that need it (D540). The address is a step of its own.
        let blocker = lidarrReach.flatMap { [.read, .needsAllow].contains($0) ? nil : $0 }
        return SetUpChecklist(steps: steps, done: done, blocker: blocker)
    }

    /// Magpie's profiles and tags are known on this device: made or found here (D561). The Finds tag counts while Finds
    /// is on (`findsStatus`'s rule, D542); off, an older set-up without it still lets Try work.
    var setUpLidarrDone: Bool {
        guard lidarrSetup?.isProvisioned == true else { return false }
        return lidarrSetup?.findTagId != nil || findsSetup?.useFindsFolder != true
    }

    /// Review M3: Set Up (and its Try Again) can run: changes allowed, and Lidarr read here (else the notice above says
    /// why). A failed run never enables it on its own; the step's line says what to do.
    var setUpCanRun: Bool { changesAllowed && setUpChecklist?.blocker == nil && lidarrReach == .read }

    /// "Set up Magpie in Lidarr" from the checklist: `provisionLidarr` (through the gate; it makes only what's missing,
    /// and reuses what another device made), then what happened in words. Never silent: a failure says what failed.
    func setUpMagpieInLidarr() async -> SetUpOutcome {
        do {
            let result = try await provisionLidarr()
            return .done(result.created.isEmpty ? FinishSettingUpCopy.nothingNeeded
                                                : "Added " + result.created.joined(separator: ", ") + ".")
        } catch {
            return .failed(RequestsSettingsView.provisionError(error))
        }
    }

    /// Round 36 F1 (D561): Magpie's set-up another device made in this Lidarr, found by reads only and kept here, as
    /// `adoptFindTag` keeps a found tag. Only while this device's isn't complete, only from a Lidarr that answered with
    /// all of Magpie's profiles, and only into the Lidarr it read (A-M4). Anything missing or set up differently: nothing
    /// is adopted ("Set up Magpie in Lidarr" stays a step and says why). Never a write.
    func adoptFoundSetUp(_ audit: LidarrAudit, from client: LidarrClient, scope: String?) async {
        guard audit.reachable, audit.hasMagpieProfiles, audit.findTagId != nil,
              lidarrSetup?.isProvisioned != true || lidarrSetup?.findTagId == nil else { return }
        let found: ProvisionResult?
        do {
            found = try await Provisioner().found(client: client)
        } catch {
            Log.logger("lidarr").info("Magpie's set-up not adopted: \(Log.category(of: error), privacy: .public)")
            return
        }
        guard let found, lidarrClient != nil, lidarrScope == scope, var setup = lidarrSetup, setup.scope == scope else { return }
        setup.fastStartProfileId = found.fastStartProfileId
        setup.findsMetadataProfileId = found.findsMetadataProfileId
        setup.magpieTagId = found.magpieTagId
        setup.findTagId = found.findTagId
        setup.losslessProfileId = found.losslessProfileId
        lidarrSetup = setup
        setupStore.save(setup)
    }

    /// The Finds page's libraries hold none at the Finds folder's own path (the library may be missing in Navidrome, or
    /// seen at another path: `FindsCopy.libraryMissing` says both). False until a Finds folder is chosen, or once its
    /// library is.
    func findsLibraryMissing(in libraries: [NavidromeLibrary]) -> Bool {
        guard let finds = findsSetup, finds.library == nil, let root = finds.navidromeRoot else { return false }
        return !libraries.contains { PathGuard.standardize($0.path) == root }
    }
}

/// Round 36 F1 (D560): one step of Home's "Finish setting up", in the order they're done.
enum SetUpStep: Hashable, Sendable {
    /// Allow this plain-http public address on this device (T2, D439).
    case allowAddress
    /// "Allow Magpie to change your library" (G1, per device).
    case allowChanges
    /// "Set up Magpie in Lidarr": made here, or found from another device (D561).
    case setUpLidarr
    /// "New music goes to" (D555).
    case newMusicRoot
    /// The Finds folder (G2: the owner's choice), while Finds is on.
    case findsFolder
    /// The Finds library in Navidrome, and the path mapping when the paths differ (B6), while Finds is on.
    case findsLibrary
}

/// Round 36 F1 (D560, D562): what's left before Home's card goes. `allSet` is exactly "no card" (online, with a Lidarr).
struct SetUpChecklist: Equatable {
    /// Every step that applies here, done or not, in order.
    var steps: [SetUpStep]
    var done: Set<SetUpStep>
    /// Lidarr hasn't been read on this device, and why (D540): shown above the steps, with its fix.
    var blocker: LidarrReach?

    var left: [SetUpStep] { steps.filter { !done.contains($0) } }
    var allSet: Bool { left.isEmpty }
    func isDone(_ step: SetUpStep) -> Bool { done.contains(step) }
}

/// What "Set up Magpie in Lidarr" did, in words for the step.
enum SetUpOutcome: Equatable {
    case done(String)
    case failed(String)
}

/// Round 36 F1 (D560, D564): the checklist's words. A Settings page, so Lidarr may be named; the device is DeviceCopy's.
enum FinishSettingUpCopy {
    static let title = "Finish setting up"
    static func intro(left: Int) -> String {
        let device = DeviceCopy.thisIPhone
        return switch left {
        case 0: "Everything is set up on \(device)."
        case 1: "One step left on \(device). It can be done right here."
        default: "\(left) steps left on \(device). Each one can be done right here, in order."
        }
    }
    static let allSet = "All set"
    static var allSetDetail: String { "Magpie can bring songs home on \(DeviceCopy.thisIPhone)." }
    static let done = "Done"
    static let toDo = "To do"
    static let failed = "Didn\u{2019}t work"
    static let tryAgain = "Try Again"
    static let nothingNeeded = "Already set up. Nothing needed changing."
    static let notReached = "Couldn\u{2019}t reach Lidarr. Try again in a moment."

    static func title(_ step: SetUpStep) -> String {
        switch step {
        case .allowAddress: "Allow Lidarr\u{2019}s address"
        case .allowChanges: "Allow Magpie to change your library"
        case .setUpLidarr: "Set up Magpie in Lidarr"
        case .newMusicRoot: "New music goes to"
        case .findsFolder: "Finds folder"
        case .findsLibrary: "Finds library"
        }
    }

    /// Under a step that's still to do: what it's for, or what it waits on.
    static func toDo(_ step: SetUpStep, changesAllowed: Bool) -> String {
        switch step {
        case .allowAddress: "Lidarr\u{2019}s address isn\u{2019}t private, so \(DeviceCopy.thisIPhone) asks before sending your key to it."
        case .allowChanges: "Lets Magpie bring songs home on \(DeviceCopy.thisIPhone). Every change is logged."
        case .setUpLidarr:
            changesAllowed
                ? "Uses Magpie\u{2019}s profiles and tags in Lidarr, and adds any that are missing."
                : "Turn on \u{201C}Allow Magpie to change your library\u{201D} first."
        case .newMusicRoot: "The Lidarr folder new music goes into."
        case .findsFolder: "The Lidarr folder for songs you\u{2019}re trying out."
        case .findsLibrary: "The library in Navidrome that is your Finds folder."
        }
    }

    /// Under a step that's done.
    static let setUpDone = "Magpie\u{2019}s profiles and tags are ready."
    static let changesOn = "On"
    static let addressAllowed = "Allowed on this device"
    static let findsOff = "Off: new music goes straight into your library."
    static let findsOptional = "Use a Finds folder"
    static let optional = "Optional"
    static let setUpAction = "Set Up Magpie in Lidarr"
    static let findsFolderFirst = "Choose the Finds folder first."
    static let noLidarr = "Connect Lidarr to bring songs home."
    static let goToLidarr = "Go to Settings \u{203A} Lidarr"
    /// The Lidarr page's link while steps are left.
    static func stepsLeft(_ left: Int) -> String { left == 1 ? "1 step left" : "\(left) steps left" }
}
