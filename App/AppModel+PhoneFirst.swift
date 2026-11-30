import Foundation
import MagpieCore
import Playback

/// Round 30 C (owner, 2026-11-30, item 7: "Ensure that the downloads section works even if the app can't connect to the
/// servers and is trying to connect for 30 seconds as is part of the design"): the album, artist and playlist pages
/// show the phone's copy at once while Magpie is checking (D324's suspect, before the 30 s mark) or the library hasn't
/// answered since launch (the launch's login, which every read waits for), and the server's read runs behind it; when it
/// answers, the server's page replaces the copy in place, unless the owner has started playing from the copy (then the
/// server's page shows at the next visit, so nothing moves under a song that's playing). A page with nothing on the
/// phone waits as before. Fix round 1 (controller ruling I1, M2): the copy says "Checking your library…"
/// (`PageSource.phoneChecking`) until the read fails (then D341's `.phoneCopy` note) or answers; a copy kept because
/// the owner played from it loses its note (`.phone`) (D411, amends D341).
extension AppModel {
    /// Online, but the library hasn't answered yet: suspect, or no authenticated answer since this session started.
    /// Offline (automatic or Offline mode) is the phone's own page (`.phone`), as before.
    var showsPhoneFirst: Bool {
        guard !isOffline, session != nil else { return false }
        return reachability.machine.isDown || reachability.lastAnswerAt == nil
    }

    /// What the queue was when a phone-first copy went on screen: its entries' identities (a new Play makes new ones).
    func phoneFirstQueueMark() -> [UUID] { player.queue.main.map(\.id) }

    /// Whether the server's answer may replace the phone's copy: not when a new queue started since `mark` is playing
    /// one of the copy's songs (the owner played from it).
    func phoneFirstMayReplace(since mark: [UUID], pageSongIds: Set<String>) -> Bool {
        guard phoneFirstQueueMark() != mark, let current = player.queue.current else { return true }
        return !pageSongIds.contains(current.song.id)
    }
}
