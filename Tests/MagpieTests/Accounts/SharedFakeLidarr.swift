import Foundation
import LidarrKit
import MagpieTestSupport
import os

/// Round 36 F1 (D560–D569): one fake Lidarr the owner's iPhone and iPad both talk to (fakes only, never a network). It
/// answers status, two root folders, the recycle bin and the profile and tag lists, and keeps what a "Set up Magpie in
/// Lidarr" posts, so what the iPhone made is there when the iPad reads. It can stop answering, refuse the key, lose a
/// tag or hold a same-named profile set up differently: the error paths of the iPad's checklist.
final class SharedFakeLidarr: Sendable {
    struct State {
        var quality: [JSONValue] = []
        var metadata: [JSONValue] = []
        var tags: [JSONValue] = []
        var nextId = 100
        /// False: every request fails with no answer (timed out).
        var answering = true
        /// True: every request answers 401 (the key refused).
        var refusesKey = false
        var roots = #"[{"id":1,"path":"/music/library"},{"id":2,"path":"/music/samples"}]"#

        subscript(_ list: List) -> [JSONValue] {
            get { switch list { case .quality: quality; case .metadata: metadata; case .tags: tags } }
            set {
                switch list {
                case .quality: quality = newValue
                case .metadata: metadata = newValue
                case .tags: tags = newValue
                }
            }
        }
    }

    enum List: Sendable { case quality, metadata, tags }

    let state = OSAllocatedUnfairLock(initialState: State())

    /// The smallest schemas `Provisioner` builds its bodies from: the qualities and album types it allows, and one other.
    static let qualitySchema = #"""
    {"name":"","upgradeAllowed":false,"cutoff":0,"items":[
     {"quality":{"id":1,"name":"MP3-192"},"items":[],"allowed":false},
     {"quality":{"id":2,"name":"MP3-VBR-V0"},"items":[],"allowed":false},
     {"quality":{"id":4,"name":"MP3-320"},"items":[],"allowed":false},
     {"quality":{"id":6,"name":"FLAC"},"items":[],"allowed":false}]}
    """#
    static let metadataSchema = #"""
    {"name":"",
     "primaryAlbumTypes":[{"albumType":{"id":0,"name":"Album"},"allowed":false},{"albumType":{"id":2,"name":"EP"},"allowed":false},
      {"albumType":{"id":1,"name":"Single"},"allowed":false},{"albumType":{"id":4,"name":"Other"},"allowed":false}],
     "secondaryAlbumTypes":[{"albumType":{"id":0,"name":"Studio"},"allowed":false},{"albumType":{"id":6,"name":"Live"},"allowed":false}],
     "releaseStatuses":[{"releaseStatus":{"id":1,"name":"Official"},"allowed":false},{"releaseStatus":{"id":2,"name":"Bootleg"},"allowed":false}]}
    """#

    /// What the fake answers, on this device's transport.
    func serve(_ t: MockTransport) {
        let state = self.state
        @Sendable func guarded(_ answer: @escaping @Sendable (URLRequest) throws -> MockTransport.Response)
            -> @Sendable (URLRequest) throws -> MockTransport.Response {
            { request in
                let (answering, refuses) = state.withLock { ($0.answering, $0.refusesKey) }
                guard answering else { throw URLError(.timedOut) }
                if refuses { return .init(status: 401) }
                return try answer(request)
            }
        }
        t.stub(pathSuffix: "/api/v1/system/status", handler: guarded { _ in
            .init(status: 200, body: Data(#"{"version":"3.2.0.5144","instanceName":"Lidarr","authentication":"forms"}"#.utf8))
        })
        t.stub(pathSuffix: "/api/v1/rootfolder", handler: guarded { _ in .init(status: 200, body: Data(state.withLock { $0.roots }.utf8)) })
        t.stub(pathSuffix: "/api/v1/config/mediamanagement", handler: guarded { _ in
            .init(status: 200, body: Data(#"{"recycleBin":"/recycle"}"#.utf8))
        })
        t.stub(pathSuffix: "/api/v1/qualityprofile/schema", handler: guarded { _ in .init(status: 200, body: Data(Self.qualitySchema.utf8)) })
        t.stub(pathSuffix: "/api/v1/metadataprofile/schema", handler: guarded { _ in .init(status: 200, body: Data(Self.metadataSchema.utf8)) })
        for (path, list) in [("/api/v1/qualityprofile", List.quality), ("/api/v1/metadataprofile", .metadata), ("/api/v1/tag", .tags)] {
            t.stub(pathSuffix: path, handler: guarded { _ in
                .init(status: 200, body: try JSONEncoder().encode(state.withLock { $0[list] }))
            })
            t.stub(method: "POST", pathSuffix: path, handler: guarded { request in
                guard case .object(let body) = Self.decode(request.httpBody ?? Data()) else { return .init(status: 400) }
                let created: JSONValue = state.withLock { s in
                    var o = body
                    o["id"] = .int(s.nextId)
                    s.nextId += 1
                    s[list].append(.object(o))
                    return .object(o)
                }
                return .init(status: 201, body: try JSONEncoder().encode(created))
            })
        }
    }

    var answering: Bool {
        get { state.withLock { $0.answering } }
        set { state.withLock { $0.answering = newValue } }
    }

    var refusesKey: Bool {
        get { state.withLock { $0.refusesKey } }
        set { state.withLock { $0.refusesKey = newValue } }
    }

    /// Removes a tag (the owner deleted it in Lidarr).
    func removeTag(_ label: String) {
        state.withLock { $0.tags.removeAll { $0["label"]?.stringValue == label } }
    }

    /// Renames a quality profile (the owner's fix for a same-named profile set up differently).
    func renameQualityProfile(_ name: String, to newName: String) {
        state.withLock { s in
            s.quality = s.quality.map { profile in
                guard profile["name"]?.stringValue == name, case .object(var o) = profile else { return profile }
                o["name"] = .string(newName)
                return .object(o)
            }
        }
    }

    /// A profile the owner made by hand with one of Magpie's names (MP3 only, not FLAC).
    func addOwnersProfile(named name: String) {
        let profile = Self.decode(Data(#"""
        {"name":"\#(name)","upgradeAllowed":false,"cutoff":4,"items":[
         {"quality":{"id":4,"name":"MP3-320"},"items":[],"allowed":true},{"quality":{"id":6,"name":"FLAC"},"items":[],"allowed":false}]}
        """#.utf8))
        state.withLock { s in
            guard case .object(var o) = profile else { return }
            o["id"] = .int(s.nextId)
            s.nextId += 1
            s.quality.append(.object(o))
        }
    }

    var qualityNames: [String] { state.withLock { $0.quality.compactMap { $0["name"]?.stringValue } } }
    var tagLabels: [String] { state.withLock { $0.tags.compactMap { $0["label"]?.stringValue } } }

    static func decode(_ data: Data) -> JSONValue { (try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .null }
}
