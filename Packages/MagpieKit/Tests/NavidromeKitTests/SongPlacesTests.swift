import Foundation
import MagpieCore
import MagpieTestSupport
import Testing
@testable import NavidromeKit

/// Round 41 A3 (D610): several songs in one native read, with their library and path; a missing one left out, a failure thrown.
@Suite struct SongPlacesTests {
    private func row(_ id: String, library: Int, root: String, path: String, missing: Bool = false) -> [String: Any] {
        ["id": id, "title": "T \(id)", "artist": "A", "album": "B", "libraryId": library, "libraryPath": root, "path": path,
         "missing": missing, "duration": 100]
    }

    private func connected(_ rows: [[String: Any]]?, status: Int = 200) async throws -> (NavidromeClient, MockTransport) {
        let (client, transport) = makeClient()
        let body = try JSONSerialization.data(withJSONObject: rows ?? [])
        transport.stub(pathSuffix: "/api/song", status: status, body: body, headers: ["X-Total-Count": "\(rows?.count ?? 0)"])
        _ = try await client.connect()
        return (client, transport)
    }

    @Test func oneReadForTheWholeSetWithLibrariesNamed() async throws {
        let (client, transport) = try await connected([
            row("a", library: 1, root: "/music/main", path: "X/1.flac"), row("b", library: 2, root: "/music/finds", path: "f.flac"),
            row("m", library: 1, root: "/music/main", path: "gone.flac", missing: true)])
        let found = try await client.songPlaces(ids: ["a", "b", "m", "zzz", "a"], libraries: [1, 2])
        #expect(found.map(\.song.id) == ["a", "b"], "missing and unknown are left out; each id once")
        #expect(found.map(\.song.libraryId) == [1, 2])
        let reads = transport.requests.filter { $0.url?.path.hasSuffix("/api/song") == true }
        #expect(reads.count == 1, "one read, not one per song")
        let items = URLComponents(url: try #require(reads.first?.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.filter { $0.name == "id" }.compactMap(\.value) == ["a", "b", "m", "zzz"])
        #expect(items.filter { $0.name == "library_id" }.compactMap(\.value) == ["1", "2"])
    }

    @Test func aFailureIsThrownNotAMissingSong() async throws {
        let (client, _) = try await connected(nil, status: 503)
        await #expect(throws: (any Error).self) { _ = try await client.songPlaces(ids: ["a"]) }
    }

    @Test func aurralFoldersAreFoundInTheLibraryRootOrThePath() {
        let names: Set<String> = ["_playlists", "_flows", "aurral-weekly-flow"]
        func place(_ root: String?, _ path: String?) -> SongPlace {
            SongPlace(song: Song(id: "x", title: "", artist: "", album: "", duration: 0), path: path, libraryPath: root)
        }
        #expect(place("/music/main", "_flows/Daily/1.mp3").lies(inFolderNamed: names), "inside the main library")
        #expect(place("/music/main", "Aurral-Weekly-Flow/x.mp3").lies(inFolderNamed: names))
        #expect(place("/srv/_playlists", "A/1.mp3").lies(inFolderNamed: names), "its own library")
        #expect(place(#"C:\data\_flows"#, "1.mp3").lies(inFolderNamed: names))
        #expect(!place("/music/main", "Artist/_flows_old/1.mp3").lies(inFolderNamed: names))
        #expect(!place(nil, nil).lies(inFolderNamed: names))
    }

    @Test func aSongWhosePlaceIsNotFullyKnownMayLieInAurralsFolder() {
        let names: Set<String> = ["_flows"]
        func place(_ root: String?, _ path: String?) -> SongPlace {
            SongPlace(song: Song(id: "x", title: "", artist: "", album: "", duration: 0), path: path, libraryPath: root)
        }
        #expect(place("/music", nil).mayLie(inFolderNamed: names), "no path")
        #expect(place("/music", "  ").mayLie(inFolderNamed: names), "a blank path")
        #expect(place(nil, "A/1.mp3").mayLie(inFolderNamed: names), "a relative path and no library folder")
        #expect(place("", "A/1.mp3").mayLie(inFolderNamed: names), "a blank library folder")
        #expect(place(nil, nil).mayLie(inFolderNamed: names))
        // Known, and not in one: fine. Known, and in one: it does.
        #expect(!place("/music", "A/1.mp3").mayLie(inFolderNamed: names))
        #expect(place("/music", "_flows/A/1.mp3").mayLie(inFolderNamed: names))
        // An absolute path with no library folder is what older servers send: fine unless it names the folder.
        #expect(!place(nil, "/music/A/1.mp3").mayLie(inFolderNamed: names))
        #expect(!place(nil, #"\\nas\music\A\1.mp3"#).mayLie(inFolderNamed: names))
        #expect(!place(nil, #"C:\music\A\1.mp3"#).mayLie(inFolderNamed: names))
        #expect(place(nil, "/music/_flows/1.mp3").mayLie(inFolderNamed: names))
    }
}
