import Foundation
import MagpieCore

/// Round 29 B (owner, 2026-11-23, item 3): "Right now every flow comes up twice since I can see everyone's flows and
/// playlists when I want to only see it once based on whoever the flow/playlist belongs to" (D359).
///
/// Aurral 3 writes one `.m3u` file per flow and static playlist into `<library>/_playlists/` and Navidrome imports each
/// one as a playlist named after the file and keyed by its path (Navidrome v0.64.2 `core/playlists/import.go`). The file
/// names are a port of Aurral 3.0.1's `playlistDisplayNames` (`services/playlists/playlistFiles.ts:30–48`, read in its
/// public source, never run): items oldest first; the first owner of a name (case folded, sanitised) keeps it bare;
/// a later owner's is "<username> - <name>"; a name still taken gets " (2)", " (3)"…; `<>:"/\|?*` become "_" and the
/// name is trimmed. Knowing them, a Navidrome playlist at `…/_playlists/<file>.m3u` is that item's copy exactly (D361).
public enum AurralPlaylistFiles {
    /// Aurral's `sanitizePlaylistFileName`: `<>:"/\|?*` → "_", surrounding white space trimmed.
    public static func sanitize(_ name: String) -> String {
        String(name.map { "<>:\"/\\|?*".contains($0) ? "_" : $0 }).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The most items named at once and the highest copy number tried (bounded: hostile lists stay cheap).
    static let maxItems = 5_000
    static let maxCopyNumber = 99

    /// `[item id: file name without ".m3u"]` for every item Aurral listed (every user's, as an admin reads them): oldest
    /// `createdAt` first, items without one last, ties by id. An item with no name, or a later owner with no username to
    /// prefix, gets none (Magpie can't know its file) and takes no name from the others.
    public static func names(items: [AurralFlow]) -> [String: String] {
        let ordered = items.prefix(maxItems).sorted { a, b in
            switch (a.createdAt, b.createdAt) {
            case let (x?, y?) where x != y: return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.id < b.id
            }
        }
        var owners: [String: String] = [:]   // folded name → its first owner
        var used = Set<String>()   // folded file names taken
        var result: [String: String] = [:]
        for item in ordered where !item.id.isEmpty && result[item.id] == nil {
            let bare = sanitize(item.name)
            guard !bare.isEmpty else { continue }
            let key = bare.lowercased()
            let owner = ownerKey(item)
            var name = bare
            if let first = owners[key] {
                if first != owner {
                    guard let username = item.ownerUsername?.trimmingCharacters(in: .whitespaces), !username.isEmpty
                    else { continue }
                    name = sanitize(username + " - " + item.name)
                }
            } else {
                owners[key] = owner
            }
            var candidate = name, number = 2
            while used.contains(candidate.lowercased()), number <= maxCopyNumber + 1 {
                candidate = name + " (\(number))"
                number += 1
            }
            guard !used.contains(candidate.lowercased()) else { continue }
            used.insert(candidate.lowercased())
            result[item.id] = candidate
        }
        return result
    }

    /// For a user who isn't an admin (Aurral shows them only their own items, so the others' order is unknown): every
    /// file name their item may have: the bare name and "<username> - <name>", each also with " (2)"…" (99)".
    public static func candidates(for item: AurralFlow) -> [String] {
        let bare = sanitize(item.name)
        guard !bare.isEmpty else { return [] }
        var bases = [bare]
        if let username = item.ownerUsername?.trimmingCharacters(in: .whitespaces), !username.isEmpty {
            bases.append(sanitize(username + " - " + item.name))
        }
        var names: [String] = []
        for base in bases {
            names.append(base)
            for number in 2...maxCopyNumber { names.append(base + " (\(number))") }
        }
        return names
    }

    /// The file name (without ".m3u") of a Navidrome playlist imported from Aurral 3's folder: its `path` (any
    /// separator) ends `/_playlists/<file>.m3u` and that `_playlists` isn't 2.13's (`aurral-weekly-flow/_playlists`,
    /// which Aurral 3 moves away from, `services/playlistFilesystemMigration.ts:13–35`: a copy there is an old one).
    /// Nil for anything else (no path: made through Navidrome's API or by hand).
    public static func currentFileName(path: String?) -> String? {
        guard let path, !path.isEmpty, path.utf8.count <= 4096 else { return nil }
        let parts = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init)
        guard parts.count >= 2, let file = parts.last, parts[parts.count - 2] == "_playlists" else { return nil }
        if parts.count >= 3, parts[parts.count - 3].lowercased() == legacyFolder { return nil }
        guard file.lowercased().hasSuffix(".m3u") else { return nil }
        let name = String(file.dropLast(4))
        return name.isEmpty ? nil : name
    }

    /// Aurral 2.13's flow folder.
    static let legacyFolder = "aurral-weekly-flow"

    /// Aurral 3's app contract (D352's rule: `appVersion` ≥ 3.0 and `api.version` 2). Step 0 and the leftovers run only
    /// there (2.13 unchanged). Round 29 A's `AurralCapabilities.contract` says the same once merged.
    public static func isContract2(appVersion: String?, apiVersion: Int?) -> Bool {
        guard apiVersion == 2, let version = AurralVersion.numbers(appVersion) else { return false }
        return version >= (3, 0)
    }

    /// Whose an item is, for "the first owner of a name": Aurral's user id, else its username.
    private static func ownerKey(_ item: AurralFlow) -> String {
        if let id = item.ownerUserId { return "id:\(id)" }
        return "name:" + (item.ownerUsername ?? "")
    }
}
