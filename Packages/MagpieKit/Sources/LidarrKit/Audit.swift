import Foundation

/// Read-only snapshot of how the owner's Lidarr is set up. `run` never throws: a section that fails to read
/// simply stays at its empty value, and `reachable` says whether `/system/status` answered.
public struct LidarrAudit: Sendable, Equatable {
    public var reachable: Bool
    /// `/system/status` answered 401/403: the saved API key no longer works (regenerated in Lidarr).
    public var keyRejected: Bool
    public var version: String
    public var authEnabled: Bool
    public var roots: [RootFolder]
    /// Round 35 L2 (D556): why `/rootfolder` wasn't read, or nil when it was. An empty `roots` with no failure is a
    /// Lidarr that has no root folder; with one, the folders are unknown and must never read as "none".
    public var rootsFailure: LidarrReadFailure?
    /// All four profiles `Provisioner` creates exist, by exact name.
    public var hasMagpieProfiles: Bool
    /// Tubifarry (or any Lidarr plugin) is installed (A15).
    public var tubifarry: Bool
    /// False means deleting from Lidarr is permanent (G3).
    public var recycleBinSet: Bool
    public var healthIssues: [HealthIssue]
    /// The `magpie-find` tag's id, found by name (read-only). A setup made before Finds mode lacks it.
    public var findTagId: Int?
    /// The "Magpie Lossless" quality profile's id, found by exact name (read-only): what Keep moves a find to.
    public var losslessProfileId: Int?

    public init(reachable: Bool = false, keyRejected: Bool = false, version: String = "", authEnabled: Bool = false, roots: [RootFolder] = [],
                hasMagpieProfiles: Bool = false, tubifarry: Bool = false, recycleBinSet: Bool = false,
                healthIssues: [HealthIssue] = []) {
        self.reachable = reachable; self.keyRejected = keyRejected; self.version = version; self.authEnabled = authEnabled; self.roots = roots
        self.hasMagpieProfiles = hasMagpieProfiles; self.tubifarry = tubifarry; self.recycleBinSet = recycleBinSet
        self.healthIssues = healthIssues
    }

    public static func run(_ c: LidarrClient) async -> LidarrAudit {
        var audit = LidarrAudit()
        do {
            let status = try await c.status()
            audit.reachable = true
            audit.version = status.version
            audit.authEnabled = status.authenticationMethod.lowercased() != "none"
        } catch LidarrError.unauthorized {
            audit.keyRejected = true
        } catch {}
        do {
            let read = try await c.checkedRootFolders()
            audit.roots = read.roots
            // Fix round 1 (M1): what was read is kept, but a list with items left out isn't "read".
            if read.roots.count < read.listed { audit.rootsFailure = .partial(read: read.roots.count, listed: read.listed) }
        } catch {
            audit.rootsFailure = LidarrReadFailure(error)
        }
        let qualityProfiles = (try? await c.qualityProfiles()) ?? []
        let quality = Set(qualityProfiles.map(\.name))
        audit.losslessProfileId = qualityProfiles.first { $0.name == Provisioner.losslessName }?.id
        let metadata = Set(((try? await c.metadataProfiles()) ?? []).map(\.name))
        audit.hasMagpieProfiles = quality.isSuperset(of: Provisioner.qualityProfileNames)
            && metadata.isSuperset(of: Provisioner.metadataProfileNames)
        let plugins = (try? await c.pluginTexts()) ?? nil
        audit.tubifarry = plugins?.contains { $0.contains("tubifarry") } ?? false
        audit.recycleBinSet = ((try? await c.recycleBin()) ?? nil) != nil
        audit.healthIssues = (try? await c.health()) ?? []
        // Lidarr stores tag labels lower-cased; the same label is the same tag (as in `Provisioner`).
        audit.findTagId = ((try? await c.tags()) ?? []).first { $0.label.lowercased() == Provisioner.findTag }?.id
        return audit
    }
}

/// Round 35 L2 (D556): what failed when a read answered nothing usable. Settings words come from the app.
public enum LidarrReadFailure: Sendable, Equatable {
    /// 401 or 403: the key was refused.
    case keyRejected
    /// Another error status.
    case http(status: Int)
    /// An answer that isn't what Lidarr sends (not a list, or no item with an id and a path).
    case unreadable
    /// No answer: timed out, refused, the network was down.
    case notAnswering
    /// Fix round 1 (M1): some items read (kept in `roots`), the rest weren't folders. Nothing is adopted from it.
    case partial(read: Int, listed: Int)

    public init(_ error: Error) {
        switch error {
        case LidarrError.unauthorized: self = .keyRejected
        case LidarrError.http(let status): self = .http(status: status)
        case LidarrError.decoding: self = .unreadable
        default: self = .notAnswering
        }
    }
}
