import Foundation
import Testing
@testable import MagpieCore

/// Round 43 I1, at I2's request (D650; plan D-P22): MagpieCore carries the outside-art host table as a package resource
/// (a copy of the web's `outsideArtHosts.json`; I2 owns its content and reads it).
@Suite struct OutsideArtHostsResourceTests {
    @Test func theHostTableLoads() throws {
        let url = try #require(Bundle.module.url(forResource: "outsideArtHosts", withExtension: "json"))
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: [String]])
        let hosts = try #require(object["hosts"])
        #expect(hosts == ["assets.fanart.tv", "images.lidarr.audio", "lastfm.freetls.fastly.net", "r2.theaudiodb.com",
                         "www.theaudiodb.com"])
        #expect(hosts.allSatisfy { !RefusedMediaHosts.refuses(host: $0) })
    }
}
