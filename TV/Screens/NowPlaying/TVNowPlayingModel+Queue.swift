import Foundation
import MagpieCore
import Playback

/// Round 33 N1 (owner, 2026-12-08; R5, D509): the Queue view's rows: the current song first (marked "Now Playing"),
/// then up to `upNextShown` songs to come. Select on a coming song plays it (`Player.jump(to:)`: the songs before it
/// count as played, the order stays, as Up Next did, D477); Select on the current song changes nothing.
struct TVQueueRow: Identifiable, Equatable {
    let entry: QueueEntry
    let isCurrent: Bool
    var id: UUID { entry.id }
}

extension TVNowPlayingModel {
    var queueRows: [TVQueueRow] {
        let current = player.queue.current.map { [TVQueueRow(entry: $0, isCurrent: true)] } ?? []
        return current + upNext.map { TVQueueRow(entry: $0, isCurrent: false) }
    }

    func playFromQueue(_ id: UUID) {
        guard id != player.queue.current?.id else { return }
        playFromUpNext(id)
    }
}
