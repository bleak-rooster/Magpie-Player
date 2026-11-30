import Foundation
import MagpieCore
import MagpieTestSupport
import NavidromeKit
import os
import Search
import Testing
@testable import CarPlayUI
@testable import Magpie

private let ok = Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1"}}"#.utf8)
private let loginJSON = Data(#"""
{"id":"u1","isAdmin":true,"name":"Admin","subsonicSalt":"salt","subsonicToken":"tok","token":"jwt","username":"jordan"}
"""#.utf8)

private func subsonic(_ body: String) -> Data {
    Data(#"{"subsonic-response":{"status":"ok","version":"1.16.1",\#(body)}}"#.utf8)
}

/// Round 30 D (owner, 2026-11-30): "You should be able to create a "custom grouped genre" where you set the name and
/// then select the genres you want to include" (D415; Q2: a genre you pick stays in its usual group too). The model
/// behind Library › Genres › New group, the group page's Edit group… and Delete group…, and the car's Genres, against a
/// mock Navidrome.
@MainActor @Suite(.serialized) final class GenreGroupEditorAppTests {
    let tmp = FileManager.default.temporaryDirectory.appending(path: "GenreGroupEditorAppTests-\(UUID().uuidString)")
    let store = SessionStore(keychain: KeychainStore(service: "com.bleak-rooster.magpie.tests.\(UUID().uuidString)"))
    let suite = "GenreGroupEditorAppTests.\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suite)!
    let transport = HostSwitchTransport()
    let retagged = OSAllocatedUnfairLock(initialState: false)

    init() {
        transport.inner.stub(pathSuffix: "/rest/ping", body: ok)
        transport.inner.stub(method: "POST", pathSuffix: "/auth/login", body: loginJSON)
        transport.inner.stub(pathSuffix: "/api/song", body: Data("[]".utf8), headers: ["X-Total-Count": "0"])
        // Fix round 1 (I1): with `retagged` on, Ambient and Indie Rock are gone from the server.
        transport.inner.stub(pathSuffix: "/rest/getGenres") { [retagged] _ in
            let body = retagged.withLock { $0 } ? subsonic(#"""
            "genres":{"genre":[{"value":"Alt Rock","songCount":20,"albumCount":2},{"value":"Chanson","songCount":6,"albumCount":1}]}
            """#) : subsonic(#"""
            "genres":{"genre":[{"value":"Indie Rock","songCount":10,"albumCount":1},{"value":"Alt Rock","songCount":20,"albumCount":2},
            {"value":"Ambient","songCount":12,"albumCount":2},{"value":"Chanson","songCount":6,"albumCount":1}]}
            """#)
            return MockTransport.Response(status: 200, body: body)
        }
    }

    deinit {
        store.clear()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    private func signedIn() async throws -> AppModel {
        let model = AppModel(store: store, lidarrStore: MemoryLidarrStore(), tokenStore: MemoryTokenStore(),
                             matchIndexDirectory: nil, dataDirectory: tmp, transport: transport, probeTransport: transport,
                             engine: FakeEngine(), defaults: defaults, systemNowPlaying: false, notifications: false,
                             network: FakeNetwork(.wifi), audioFetcher: FakeFetcher())
        try await model.signIn(urls: [URL(string: "http://nas.local:4533")!], username: "jordan", password: "pw")
        return model
    }

    private func section(_ id: String, _ model: AppModel) async throws -> GenreGroupSection? {
        try await model.genreSections().first { $0.group.id == id }
    }

    /// New group: a name and genres; they show in it and stay in their usual groups. Edit renames and changes the
    /// genres; Delete takes the group away and leaves every genre where it was. Kept across a relaunch.
    @Test func createEditDelete() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        #expect(model.genreGroupRefusal(name: "  ", genres: ["Ambient"]) == .noName)
        #expect(model.genreGroupRefusal(name: "Late nights", genres: []) == .noGenres)
        #expect(GenreGroupEditorCopy.create == "Create" && GenreGroupEditorCopy.newTitle == "New genre group")
        let id = try model.createGenreGroup(named: " Late nights ", genres: ["Chanson", "Ambient"]).get()
        #expect(id.hasPrefix("custom."))
        #expect(model.isMadeGroup(id) && !model.isMadeGroup("rock"))
        let late = try #require(try await section(id, model))
        #expect(late.group.name == "Late nights" && late.genres.map(\.name) == ["Ambient", "Chanson"])
        #expect(try await section("electronic", model)?.genres.map(\.name) == ["Ambient"], "Ambient stays in its group")
        #expect(try await section("world", model)?.genres.map(\.name) == ["Chanson"])
        #expect(model.madeGroupGenres(id) == Set(["ambient", "chanson"]))
        let home = try await model.homeShelves(for: [.genres]).first { $0.section == .genres }?.items ?? []
        #expect(home.contains { if case .genreGroup(let g) = $0 { g.group.id == id } else { false } }, "Home's Genres too")

        // Edit: another name, Indie Rock in, Chanson out.
        #expect(model.saveGenreGroup(id, named: "After hours", genres: ["Ambient", "Indie Rock"]) == nil)
        let edited = try #require(try await section(id, model))
        #expect(edited.group.name == "After hours" && edited.genres.map(\.name) == ["Ambient", "Indie Rock"])
        #expect(try await section("rock", model)?.genres.map(\.name) == ["Alt Rock", "Indie Rock"])
        #expect(model.saveGenreGroup(id, named: "After hours", genres: []) == .noGenres, "a group keeps one genre")

        // A move elsewhere doesn't let a made group go (it has no moved genre in it).
        model.moveGenre("Chanson", toGroup: "jazz")
        #expect(model.preferences.genres.customGroups.contains(id))

        // Kept across a relaunch (same defaults).
        let again = try await signedIn()
        #expect(try await section(id, again)?.genres.map(\.name) == ["Ambient", "Indie Rock"])

        // Delete: the group goes, its name and members with it; every genre stays where it was.
        model.moveGenre("Alt Rock", toGroup: id)
        #expect(try await section(id, model)?.genres.map(\.name) == ["Alt Rock", "Ambient", "Indie Rock"])
        model.deleteGenreGroup(id)
        #expect(try await section(id, model) == nil)
        let genres = model.preferences.genres
        #expect(!genres.customGroups.contains(id) && genres.groupNames[id] == nil && genres.customMembers[id] == nil)
        #expect(!genres.assignments.values.contains(id), "a genre moved into it goes back to its usual group")
        #expect(try await section("rock", model)?.genres.map(\.name) == ["Alt Rock", "Indie Rock"])
        #expect(try await section("electronic", model)?.genres.map(\.name) == ["Ambient"])
        #expect(GenreGroupEditorCopy.deleteTitle("Late nights") == "Delete \u{201C}Late nights\u{201D}?")
        #expect(GenreGroupEditorCopy.deleteMessage == "The genres in it stay where they are.")
    }

    /// The limits say why: as many groups as Magpie keeps (16, the existing words), at most 64 genres in one.
    @Test func limits() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let many = (0..<65).map { "Genre \($0)" }
        #expect(model.genreGroupRefusal(name: "Big", genres: many) == .tooManyInGroup)
        #expect(AppModel.GenreGroupRefusal.tooManyInGroup.message == "A group can hold up to 64 genres.")
        if case .failure(let refusal) = model.createGenreGroup(named: "Big", genres: many) {
            #expect(refusal == .tooManyInGroup)
        } else {
            Issue.record("65 genres were kept")
        }
        for n in 0..<GenrePreferences.maxCustomGroups { _ = model.createGenreGroup(named: "G\(n)", genres: ["Ambient"]) }
        #expect(model.preferences.genres.customGroups.count == GenrePreferences.maxCustomGroups)
        #expect(model.genreGroupRefusal(name: "One more", genres: ["Ambient"]) == .tooManyGroups)
        #expect(AppModel.GenreGroupRefusal.tooManyGroups.message
                == "You have as many groups as Magpie keeps. Rename one instead.")
        let first = try #require(model.preferences.genres.customGroups.first)
        #expect(model.genreGroupRefusal(name: "Renamed", genres: ["Chanson"], editing: first) == nil, "editing is no new group")
    }

    /// The car lists a made group with the others (its Genres tab reads `genreSections`), with its genres.
    @Test func carListsTheGroup() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let id = try model.createGenreGroup(named: "Late nights", genres: ["Ambient", "Indie Rock"]).get()
        let adapter = CarPlayLibraryAdapter(model: model)
        let groups = try await adapter.genreGroups()
        let late = try #require(groups.first { $0.id == id })
        #expect(late.name == "Late nights" && late.albumCount == 3)
        #expect(groups.last?.id == id, "after the built-in groups")
        #expect(try await adapter.genreSubgenres(id).map(\.name).sorted() == ["Ambient", "Indie Rock"])
        #expect(groups.contains { $0.id == "rock" } && groups.contains { $0.id == "electronic" })
    }
    /// Fix round 1 (I1): a made group whose genres are all gone (a retag; offline, none on the phone) is still listed
    /// in Genres' Edit, still opens as a page with no genres (its ⋯ offers Edit and Delete), and can be deleted, which
    /// frees its slot. It isn't on the plain lists (Home, the car) while empty.
    @Test func emptyMadeGroupCanBeDeleted() async throws {
        let model = try await signedIn()
        defer { model.signOut() }
        let id = try model.createGenreGroup(named: "Late nights", genres: ["Ambient", "Indie Rock"]).get()
        retagged.withLock { $0 = true }
        #expect(try await section(id, model) == nil, "nothing to list on the plain lists")
        let edit = try await model.genreSectionsIncludingHidden()
        let listed = try #require(edit.first { $0.group.id == id }, "Edit lists it")
        #expect(listed.group.name == "Late nights" && listed.genres.isEmpty && listed.albumCount == 0)
        let page = try #require(try await model.genreGroup(id), "its page opens")
        #expect(page.genres.isEmpty && page.section.group.name == "Late nights")
        #expect(try await model.groupAlbums(in: page.genres).isEmpty && model.isMadeGroup(id))
        #expect(try await CarPlayLibraryAdapter(model: model).genreSubgenres(id).isEmpty)
        #expect(try await model.genreGroup("custom.never") == nil, "a group that isn't there still isn't")
        model.deleteGenreGroup(id)
        #expect(!(try await model.genreSectionsIncludingHidden()).contains { $0.group.id == id })
        #expect(try await model.genreGroup(id) == nil)
        #expect(model.preferences.genres.customGroups.isEmpty, "its slot is free again")
    }
}
