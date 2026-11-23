import Foundation
import MagpieCore

/// Round 29 B (owner, 2026-11-23, item 3): "Right now every flow comes up twice…" (D360). Aurral 3 hands Navidrome its
/// flows and playlists as `.m3u` files, and Navidrome keys each imported playlist by its file's path; the Subsonic
/// playlist list doesn't carry the path, Navidrome's native `/api/playlist` does (v0.64.2 `model/playlist.go`: `path`,
/// `sync`; `persistence/playlist_repository.go` doesn't hide `path` by visibility). Read only, a page of 500 at a time,
/// at most 20 pages, through the same JWT path as every other native read. A failure throws: the caller treats it as
/// "no file evidence" and D203 decides as before.
extension NavidromeClient {
    /// The playlists this account can see, with each one's file path (nil: none, or not sent).
    public func nativePlaylists(pageSize: Int = 500, maxPages: Int = 20) async throws -> [NativePlaylist] {
        var rows: [NativePlaylist] = [], seen = Set<String>(), start = 0
        for _ in 0..<max(1, maxPages) {
            let query = [URLQueryItem(name: "_start", value: String(start)), URLQueryItem(name: "_end", value: String(start + pageSize)),
                         URLQueryItem(name: "_sort", value: "id"), URLQueryItem(name: "_order", value: "ASC")]
            let (data, response) = try await native("api/playlist", query)
            guard let page = try? JSONDecoder().decode([NativePlaylistRow].self, from: data) else {
                throw NavidromeError.unexpectedData
            }
            for row in page {
                guard let playlist = NativePlaylist(row), seen.insert(playlist.id).inserted else { continue }
                rows.append(playlist)
            }
            start += pageSize
            let total = response.value(forHTTPHeaderField: "X-Total-Count").flatMap { Int($0) }
            if page.count < pageSize || total.map({ start >= $0 }) == true { break }
        }
        return rows
    }
}
