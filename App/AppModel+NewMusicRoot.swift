import Foundation
import LidarrKit

/// Round 35 L2 (owner, 2026-12-11: "after having loaded the settings from the iphone, it says that there is no root folder
/// in Lidarr for where New music goes to, which is preventing the setup from being completed").
///
/// The cause: on the iPad nothing of Lidarr's set-up travels (D431, D439), and the Finds page asks for the Finds folder
/// first. Chosen first, the Finds folder left one root for "New music goes to"; the row hid the Finds folder from its
/// choices and showed a picker only for two or more, so it fell through to "None yet: add one in Lidarr" and the library
/// step refused ("Choose where new music goes first").
///
/// Fix round 1 (controller ruling, D555): what's left is offered, never adopted ("when in doubt, don't write"): one root
/// left is a single "Use <path>" button, two or more a picker; a chosen root stays changeable while another candidate
/// exists. The row is worked out here, so it is tested, and the view only draws it (D555, D557).
extension AppModel {
    /// Lidarr's root folders new music can go to: those read, less this Lidarr's Finds folder confirmed here (G2, I1).
    nonisolated static func newMusicRoots(_ audit: LidarrAudit, isFindsRoot: (String) -> Bool) -> [String] {
        audit.roots.map(\.path).filter { !$0.isEmpty && !isFindsRoot($0) }
    }

    /// What Settings › Lidarr's "New music goes to" shows. Nil without a Lidarr read (or being read) here.
    var newMusicRootRow: NewMusicRootRow? {
        let candidates = lidarrStatus.map { Self.newMusicRoots($0, isFindsRoot: isFindsRoot) } ?? []
        if let chosen = lidarrSetup?.rootFolderPath {
            // Changeable whenever another candidate exists: the picker, with the chosen one always among its options.
            let others = candidates.filter { !Self.sameFolder($0, chosen) }
            if others.isEmpty { return .chosen(chosen) }
            let options = candidates.contains(chosen) ? candidates : [chosen] + candidates
            return .choose(options, chosen: chosen)
        }
        if candidates.count == 1 { return .use(candidates[0]) }
        if candidates.count > 1 { return .choose(candidates, chosen: nil) }
        if let reach = lidarrReach, reach != .read { return .unread(reach) }   // D540, D556: why, never "none"
        guard let status = lidarrStatus else { return nil }
        return status.roots.isEmpty ? .noRoot : .onlyFinds   // read: none at all, or only the Finds folder (D557)
    }

    /// A root as the row lists it: marked when Lidarr says it can't reach it (fix round 1, M2: offered, never adopted).
    func newMusicRootLabel(_ path: String) -> String {
        let root = lidarrStatus?.roots.first { $0.path == path }
        return root?.accessible == false ? NewMusicRootCopy.unreachable(path) : path
    }
}

/// Round 35 L2 (D555, D557): "New music goes to" on the Lidarr page.
enum NewMusicRootRow: Equatable {
    /// One root left and none chosen: a single "Use <path>" button (fix round 1).
    case use(String)
    /// A picker of the options ("Choose…" while `chosen` is nil); with one chosen, it is the Change action.
    case choose([String], chosen: String?)
    /// Chosen, and no other root to change to.
    case chosen(String)
    /// Lidarr's folders haven't been read here: why (D540, D556).
    case unread(LidarrReach)
    /// Read, and Lidarr has no root folder.
    case noRoot
    /// Read, and its only root folder is this device's Finds folder.
    case onlyFinds
}

/// Round 35 L2 fix round 1: the row's words. Settings copy (Lidarr is named).
enum NewMusicRootCopy {
    static func use(_ label: String) -> String { "Use \(label)" }
    static func unreachable(_ path: String) -> String { "\(path) (Lidarr can\u{2019}t reach it)" }
}
