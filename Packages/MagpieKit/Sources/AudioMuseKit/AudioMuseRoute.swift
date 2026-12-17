import Foundation
import MagpieCore

/// Round 41 A1 (owner, 2026-12-16; D600): the only two calls Magpie makes to AudioMuse-AI (read in its source, v3.8.2):
/// - `POST auth`: the sign-in, `{user, password}`; the session comes back in a cookie;
/// - `GET api/similar_tracks`: the songs that sound like one song. With no query at all it is the probe: 400 once the
///   caller may ask, 401 when it wants a sign-in, 403 while its own setup isn't finished.
/// Everything else it answers writes, starts work or belongs to an administrator (`api/analysis/start`,
/// `api/create_playlist`, `api/users` and more), so nothing else can be expressed. Pinned in scripts/check-writes.sh.
enum AudioMuseRoute: Sendable, Equatable {
    case signIn
    /// `n` is held to 1–200 (AudioMuse-AI has no ceiling of its own). `oneCopy`: one copy of a song and a few songs of an
    /// artist at most. `walk`: ordered so each song leads to the next, not by closeness to the first.
    case similar(id: String, n: Int, oneCopy: Bool, walk: Bool)
    case probe

    /// The most songs asked for, and the most rows of an answer used.
    static let maxSongs = 200

    // G1 allowlist: audiomuse sign-in
    static let signInMethod = "POST"

    var method: String {
        switch self {
        case .signIn: Self.signInMethod
        case .similar, .probe: "GET"
        }
    }

    var path: String {
        switch self {
        case .signIn: "auth"
        case .similar, .probe: "api/similar_tracks"
        }
    }

    var query: [URLQueryItem] {
        switch self {
        case .signIn, .probe: []
        case .similar(let id, let n, let oneCopy, let walk):
            [URLQueryItem(name: "item_id", value: id),
             URLQueryItem(name: "n", value: String(min(Self.maxSongs, max(1, n)))),
             URLQueryItem(name: "eliminate_duplicates", value: oneCopy ? "true" : "false"),
             URLQueryItem(name: "radius_similarity", value: walk ? "true" : "false")]
        }
    }

    /// The call under `base`, whose own path is kept (`https://music.example/audiomuse`). Nil for an id it can't take.
    func url(base: URL) -> URL? {
        if case .similar(let id, _, _, _) = self, !Self.isSongId(id) { return nil }
        return ServerEndpoint(bases: [base]).url(base, path: path, query: query)
    }

    /// A song's id as AudioMuse-AI takes and gives it (the music server's own): 1 to 1,024 bytes, no control character.
    static func isSongId(_ id: String) -> Bool {
        (1...1_024).contains(id.utf8.count) && !id.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }
}
