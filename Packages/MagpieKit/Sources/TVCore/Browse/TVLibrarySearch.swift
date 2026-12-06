import Foundation
import MagpieCore
import NavidromeKit

/// Round 32 T2 (owner, 2026-12-06): Search on the TV reads your library only (plan §5.8, PD14; D468): one `search3`,
/// scoped as the client is. No outside search, no requests, no previews: the TV never looks for new music.
public enum TVLibrarySearch {
    /// nil for a blank query (nothing is sent).
    public static func run(_ query: String, client: NavidromeClient) async throws -> LibrarySearchResult? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return try await client.search(text, songCount: 30, albumCount: 18, artistCount: 12)
    }
}
