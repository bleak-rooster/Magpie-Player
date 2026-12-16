import AurralKit
import Foundation
import MagpieCore

struct LiveChartMigrationOffer: Equatable, Sendable {
    struct Item: Equatable, Sendable {
        var playlistId: String
        var name: String
        var chartKey: String
        var replaced: Bool
    }
    var items: [Item]
}

extension AppModel {
    var liveChartMigrationOffer: LiveChartMigrationOffer? { nil }
    func acceptLiveChartMigration() async {}
    func declineLiveChartMigration() {}
}
