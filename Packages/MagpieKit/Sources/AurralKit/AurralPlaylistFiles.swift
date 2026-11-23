import Foundation
import MagpieCore

/// Round 29 B (owner, 2026-11-23, item 3): "Right now every flow comes up twice since I can see everyone's flows and
/// playlists when I want to only see it once based on whoever the flow/playlist belongs to" (D359).
///
/// Aurral 3 writes one `.m3u` file per flow and static playlist into `<library>/_playlists/` and Navidrome imports each
/// one as a playlist named after the file and keyed by its path (Navidrome v0.64.2 `core/playlists/import.go`). The file
/// names are a port of Aurral 3.0.1's `playlistDisplayNames` (`services/playlists/playlistFiles.ts:30–48`, read in its
/// public source, never run; fix round 1 checked it line by line against 3.0.1's `playlistFiles.ts` and
/// `playlistManager.ts` `syncPlaylists`): items oldest first; the first owner of a name keeps it bare; a later owner's is
/// "<username> - <name>"; a name still taken gets " (2)", " (3)"…; `<>:"/\|?*` become "_" and the name is trimmed.
/// Knowing them, a Navidrome playlist at `…/_playlists/<file>.m3u` is that item's copy (D361).
public enum AurralPlaylistFiles {
    /// Aurral's `sanitizePlaylistFileName`: `<>:"/\|?*` → "_", surrounding white space trimmed.
    public static func sanitize(_ name: String) -> String {
        String(name.map { "<>:\"/\\|?*".contains($0) ? "_" : $0 }).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The most items named at once and the highest copy number tried (bounded: hostile lists stay cheap).
    static let maxItems = 5_000
    static let maxCopyNumber = 99

    /// `[item id: file name without ".m3u"]` for every item Aurral listed (every user's, as an admin reads them), exactly as
    /// 3.0.1's `playlistDisplayNames` and `syncPlaylists` name the files. `items` in Aurral's own order (its flows as
    /// listed, then its static playlists as listed): JavaScript's sort is stable, so equal `createdAt` keeps that order
    /// (fix round 1, I1 (a)); undated items (Aurral always dates them) come last, in the same order. The bound applies
    /// after sorting (M1). Per item: the first owner of a name (`fileKey`) keeps it bare; another owner's is
    /// "<username> - <name>", or the bare name when Aurral has no username for them (`prefixedName`, I1 (b)); then
    /// " (2)", " (3)"… is added to that name **before** it is sanitised, until its key is free (M1); the file is the
    /// result sanitised and trimmed. Owners compare by Aurral user id alone (`ownerUserId ?? null`). An item whose name
    /// is still taken at " (99)" gets none.
    public static func names(items: [AurralFlow]) -> [String: String] {
        let ordered = items.enumerated().sorted { a, b in
            switch (a.element.createdAt, b.element.createdAt) {
            case let (x?, y?) where x != y: return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.offset < b.offset
            }
        }.prefix(maxItems).map(\.element)
        var firstOwner: [Data: Owner] = [:]
        var taken = Set<Data>()
        var result: [String: String] = [:]
        for item in ordered where !item.id.isEmpty && result[item.id] == nil {
            guard !sanitize(item.name).isEmpty else { continue }
            let key = fileKey(item.name)
            let owner = Owner(id: item.ownerUserId)
            if firstOwner[key] == nil { firstOwner[key] = owner }
            let name = firstOwner[key] == owner ? item.name : prefixedName(item)
            var candidate = name, number = 2
            while taken.contains(fileKey(candidate)), number <= maxCopyNumber + 1 {
                candidate = name + " (\(number))"
                number += 1
            }
            guard !taken.contains(fileKey(candidate)) else { continue }
            taken.insert(fileKey(candidate))
            result[item.id] = sanitize(candidate)
        }
        return result
    }

    /// For a user who isn't an admin (Aurral shows them only their own items, so the others' order is unknown): every
    /// file name their item may have: the bare name and "<username> - <name>", each also with " (2)"…" (99)".
    public static func candidates(for item: AurralFlow) -> [String] {
        candidates(for: item, prefixedOnly: false)
    }

    /// Fix round 1 (I1 (c)): `prefixedOnly`: only the "<username> - <name>" forms, the ones only this user's items take
    /// (a bare file may be any owner's: the oldest).
    static func candidates(for item: AurralFlow, prefixedOnly: Bool) -> [String] {
        guard !sanitize(item.name).isEmpty else { return [] }
        var bases = prefixedOnly ? [] : [item.name]
        if let username = item.ownerUsername, !username.isEmpty { bases.append(username + " - " + item.name) }
        var names: [String] = []
        for base in bases {
            names.append(sanitize(base))
            for number in 2...maxCopyNumber { names.append(sanitize(base + " (\(number))")) }
        }
        return names
    }

    /// Aurral's `fileKey`: the sanitised name in JavaScript's `toLowerCase()`, compared code point by code point (no
    /// Unicode-equivalence folding, as JavaScript compares strings; M1).
    static func fileKey(_ name: String) -> Data { Data(sanitize(name).lowercased().utf8) }

    /// Aurral's `prefixedName`: "<username> - <name>", or the name when there is no username.
    static func prefixedName(_ item: AurralFlow) -> String {
        guard let username = item.ownerUsername, !username.isEmpty else { return item.name }
        return username + " - " + item.name
    }

    /// An owner as Aurral compares them: the user id, nil for none (two items with none are one owner's).
    struct Owner: Hashable { var id: Int? }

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
    // R29 merge: use AurralCapabilities.contract
    public static func isContract2(appVersion: String?, apiVersion: Int?) -> Bool {
        guard apiVersion == 2, let version = AurralVersion.numbers(appVersion) else { return false }
        return version >= (3, 0)
    }
}
