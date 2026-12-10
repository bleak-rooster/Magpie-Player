import Foundation
import LidarrKit

/// Round 35 L2 (owner, 2026-12-11: "after having loaded the settings from the iphone, it says that there is no root folder
/// in Lidarr for where New music goes to, which is preventing the setup from being completed").
///
/// The cause: on the iPad nothing of Lidarr's set-up travels (D431, D439), and the Finds page asks for the Finds folder
/// first. Chosen first, the Finds folder left one root for "New music goes to"; the row hid the Finds folder from its
/// choices and showed a picker only for two or more, and the audit adopted a root only when Lidarr had exactly one in all,
/// so the row fell through to "None yet: add one in Lidarr" and the library step refused ("Choose where new music goes
/// first"). What the row shows is worked out here, so it is tested, and the view only draws it (D555, D557).
extension AppModel {
    /// Lidarr's root folders new music can go to: those read, less the Finds folder confirmed on this device (G2).
    nonisolated static func newMusicRoots(_ audit: LidarrAudit, isFindsRoot: (String) -> Bool) -> [String] {
        audit.roots.map(\.path).filter { !$0.isEmpty && !isFindsRoot($0) }
    }

    /// What Settings › Lidarr's "New music goes to" shows. Nil without a Lidarr read (or being read) here.
    var newMusicRootRow: NewMusicRootRow? {
        let choices = lidarrStatus.map { Self.newMusicRoots($0, isFindsRoot: isFindsRoot) } ?? []
        let chosen = lidarrSetup?.rootFolderPath
        // A picker whenever there's something to choose: two or more, or one while nothing is chosen (D555).
        if choices.count > 1 || (chosen == nil && !choices.isEmpty) { return .choose(choices, chosen: chosen) }
        if let chosen { return .chosen(chosen) }
        if let reach = lidarrReach, reach != .read { return .unread(reach) }   // D540, D556: why, never "none"
        guard let status = lidarrStatus else { return nil }
        return status.roots.isEmpty ? .noRoot : .onlyFinds   // read: none at all, or only the Finds folder (D557)
    }
}

/// Round 35 L2 (D555, D557): "New music goes to" on the Lidarr page.
enum NewMusicRootRow: Equatable {
    /// A picker of `choices` ("Choose…" while `chosen` is nil).
    case choose([String], chosen: String?)
    case chosen(String)
    /// Lidarr's folders haven't been read here: why (D540, D556).
    case unread(LidarrReach)
    /// Read, and Lidarr has no root folder.
    case noRoot
    /// Read, and its only root folder is this device's Finds folder.
    case onlyFinds
}
