import AurralKit
import Foundation
import MagpieCore

/// Round 40 A2 (owner Q2 and Q4, 2026-12-15; D592, D593): the chart playlists made before live charts, offered once on
/// each device ("Keep your chart playlists up to date?": "Make them live" / "Not now"; Not now never asks again, and
/// each chart still offers Make a live playlist), and A1's `LiveChartMigration` run.
///
/// - Offered: the user's own old country or worldwide chart flows on Aurral 3 (replaced: Aurral 3 can't give a playlist
///   an import source), and the chart flows Magpie keeps that don't follow their chart here yet (a genre chart, any chart
///   on 2.13: no server change, they hold the whole chart from their next keep-up, which needs the same consent).
/// - "Make them live": each offered old chart flow gets an entry `{chartKey, oldId, step}` in the book's `migration`
///   map; then, after each status read (and at once), A1's `next` decides its step from that fresh status: D212's delete
///   of the old one (keeping the name: removed first, owner Q4), then, once a status no longer lists it, Add flow for
///   the chart (Aurral names it after the chart, the name the old one had), then done once a status lists Aurral's
///   import. Each step is saved before its send (M6); a save that fails sends nothing. A lost answer is re-proven by the
///   next fresh status; nothing is sent again on a guess (A1's 120 s wait, D212's own limit).
/// - Never on 2.13 or an Aurral Magpie can't vouch for; never another user's item, or one a fresh status no longer shows
///   as the user's own old chart flow; never a genre chart. No Lidarr write.
extension AppModel {
    nonisolated static let liveChartConsentKeyPrefix = "magpie.liveChartConsent."

    /// D593: the owner's answer on this device, per account (the feeds' scope: a hash, never a name); kept over a
    /// sign-out, so a "Not now" is never asked again.
    var liveChartConsent: LiveChartConsent? {
        guard let scope = aurralFeedsScope else { return nil }
        return appDefaults.string(forKey: Self.liveChartConsentKeyPrefix + scope).flatMap(LiveChartConsent.init(rawValue:))
    }

    private func setLiveChartConsent(_ consent: LiveChartConsent) {
        guard let scope = aurralFeedsScope else { return }
        appDefaults.set(consent.rawValue, forKey: Self.liveChartConsentKeyPrefix + scope)
    }

    /// The sheet to show on the first Trending or Discover visit (A3), or nil: asked already on this device, nothing to
    /// offer, or nothing may be written (no Aurral, offline, no playlist permission). Read from the last status, which
    /// must be the user's whole list (`isWholeList`).
    var liveChartMigrationOffer: LiveChartMigrationOffer? {
        guard liveChartConsent == nil, canMakeLiveCharts, let status = discover.status, isWholeList(status) else { return nil }
        let user = discover.bootstrap?.user, contract = aurralContract, table = liveChartTable
        let migrating = aurralFeeds.liveChartBook.migration
        var items = LiveChartMigration.offer(status: status, user: user, contract: contract, table: table)
            .filter { migrating[$0.oldId] == nil }
            .compactMap { entry in
                status.sharedPlaylists.first { $0.id == entry.oldId }.map {
                    LiveChartMigrationOffer.Item(playlistId: $0.id, name: $0.name, chartKey: entry.chartKey, replaced: true)
                }
            }
        for found in liveChartRoles(status) {
            guard case .clientKept(let key) = found.role, !followsItsChart(found) else { continue }
            items.append(.init(playlistId: found.item.id, name: found.item.name, chartKey: key, replaced: false))
        }
        return items.isEmpty ? nil : LiveChartMigrationOffer(items: items)
    }

    /// "Make them live": each old chart flow offered given its entry (saved), then the answer saved, then a fresh status
    /// read and the first steps. Fix round 1 (M1, D594): in that order, so entries that couldn't be saved leave the
    /// question unanswered and the old playlists are offered again.
    func acceptLiveChartMigration() async {
        guard let offer = liveChartMigrationOffer else { return }
        let entries = offer.items.filter(\.replaced).map { LiveChartMigration.Entry(chartKey: $0.chartKey, oldId: $0.playlistId) }
        guard beginLiveChartMigration(entries) else { return }
        setLiveChartConsent(.accepted)
        guard let client = aurralClient, !isOffline else { return }
        let status: AurralStatus
        do { status = try await client.status() } catch {
            noteAurralError(error)
            return   // the next status read starts them
        }
        noteStatus(status)
        await afterLiveChartStatusRead(status)?.value
    }

    /// "Not now": never asked again on this device; nothing is sent.
    func declineLiveChartMigration() {
        guard liveChartMigrationOffer != nil else { return }
        setLiveChartConsent(.notNow)
    }

    /// The entries saved in the book's `migration` map (one not yet there only), before anything is sent. False when
    /// the book couldn't be saved.
    func beginLiveChartMigration(_ entries: [LiveChartMigration.Entry]) -> Bool {
        var book = aurralFeeds.liveChartBook
        for entry in entries where book.migration[entry.oldId].map({ $0.step == .done }) ?? true {
            book.migration[entry.oldId] = entry
        }
        return book == aurralFeeds.liveChartBook || aurralFeeds.setLiveChartBook(book)
    }

    /// Fix round 1 (D594): the chart's unfinished entry whose old playlist `status` no longer lists: Make a live playlist
    /// carries on with it rather than adding the chart beside it.
    func liveChartMigrationLeft(_ chartKey: String, status: AurralStatus) -> String? {
        let listed = Set((status.sharedPlaylists + status.flows + status.othersPlaylists).map(\.id))
        return aurralFeeds.liveChartBook.migration.values
            .filter { $0.chartKey == chartKey && $0.step != .done && !listed.contains($0.oldId) }.map(\.oldId).min()
    }

    /// D592: each unfinished entry's next step from `status` (read at `readAt`, the user's whole list), one entry after
    /// another; each step saved before its send. Fix round 1 (I2, D594): called only from the live charts' one line of
    /// runs; each entry is taken from the book when its turn comes (never a copy from before a send), one sent after
    /// `status` was read waits for a newer one, and its old flow is held in D319's one send guard (`chartFlowsSending`):
    /// one a Refresh now is sending waits for the next read, nothing marked. An account change stops the run.
    func runLiveChartMigrations(_ status: AurralStatus, readAt: Date? = nil) async {
        let readAt = readAt ?? aurralFeeds.now(), scope = aurralFeedsScope
        let othersIds = Set(status.othersPlaylists.map(\.id))
        for id in aurralFeeds.liveChartBook.migration.filter({ $0.value.step != .done }).keys.sorted() {
            guard aurralFeedsScope == scope, liveChartsMayWrite, aurralContract == .v2_3x else { return }
            guard !othersIds.contains(id) else { continue }   // never another user's (D212)
            guard let entry = aurralFeeds.liveChartBook.migration[id], entry.sentAt.map({ $0 <= readAt }) ?? true else { continue }
            guard !chartFlowsSending.contains(id) else { continue }
            chartFlowsSending.insert(id)
            defer { chartFlowsSending.remove(id) }
            let now = aurralFeeds.now()
            let action = LiveChartMigration.next(entry, status: status, user: discover.bootstrap?.user,
                                                 contract: aurralContract, table: liveChartTable, now: now)
            switch action {
            case .remove(let playlistId):
                // D212's rule on the latest read: the user's own, owner named, no delete of it under way.
                guard let item = deletableAurralItem(itemId: playlistId), item.kind == .playlist else { continue }
                guard noteLiveChartMigration(LiveChartMigration.mark(entry, for: action, at: now)) else { continue }   // M6
                aurralFeeds.liveActivity.makeFailed.remove(entry.chartKey)   // tried again: "Making it live…"
                do { _ = try await deleteAurralItem(itemId: playlistId, confirmed: item) } catch {
                    aurralFeeds.liveActivity.makeFailed.insert(entry.chartKey)
                }
            case .add(let deezerPlaylistId):
                guard noteLiveChartMigration(LiveChartMigration.mark(entry, for: action, at: now)) else { continue }   // M6
                aurralFeeds.liveActivity.makeFailed.remove(entry.chartKey)
                do { _ = try await addFlow(deezerPlaylistId: deezerPlaylistId) } catch {
                    aurralFeeds.liveActivity.makeFailed.insert(entry.chartKey)
                    noteAurralError(error)
                }
            case .finish:
                guard noteLiveChartMigration(LiveChartMigration.mark(entry, for: action, at: now)) else { continue }
                aurralFeeds.liveActivity.makeFailed.remove(entry.chartKey)
                if aurralFeeds.chartFlows.flow(for: entry.chartKey)?.playlistId == entry.oldId {
                    aurralFeeds.forgetChartFlow(entry.chartKey, removed: true)   // the old one is gone, never taken back
                }
            case .wait, .nothing:
                break
            }
        }
    }

    /// The entry as it now stands, saved (false: not saved, so its send doesn't go).
    private func noteLiveChartMigration(_ entry: LiveChartMigration.Entry) -> Bool {
        var book = aurralFeeds.liveChartBook
        book.migration[entry.oldId] = entry
        return aurralFeeds.setLiveChartBook(book)
    }
}

/// D593: the owner's answer to "Keep your chart playlists up to date?" on this device.
enum LiveChartConsent: String, Sendable { case accepted, notNow }

/// D593: what the migration sheet lists.
struct LiveChartMigrationOffer: Equatable, Sendable {
    struct Item: Equatable, Sendable {
        /// The old chart playlist (its Aurral id) and its name.
        var playlistId: String
        var name: String
        var chartKey: String
        /// It is replaced by Aurral's import (Aurral 3); else it follows the whole chart here (no server change).
        var replaced: Bool
    }

    var items: [Item]
}
