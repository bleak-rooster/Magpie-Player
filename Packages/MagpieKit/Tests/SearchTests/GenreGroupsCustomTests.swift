import Foundation
import MagpieCore
import Testing
@testable import Search

/// Round 30 D (owner, 2026-11-30): "You should be able to create a "custom grouped genre" where you set the name and
/// then select the genres you want to include" (D415; Q2: a genre you pick stays in its usual group too).
struct GenreGroupsCustomTests {
    private let genres = [Genre(name: "Indie Rock", songCount: 10, albumCount: 1),
                          Genre(name: "Ambient", songCount: 12, albumCount: 2),
                          Genre(name: "Chanson", songCount: 6, albumCount: 3),
                          Genre(name: "Polka", songCount: 0, albumCount: 0)]   // known to be empty

    private func made(_ members: [String], id: String = "custom.late", name: String = "Late nights") -> GenrePreferences {
        var p = GenrePreferences.defaultValue
        p.customGroups = [id]
        p.groupNames[id] = name
        p.customMembers[id] = members.map(GenreGroups.key)
        return p
    }

    @Test func pickedGenreInBothGroups() {
        let p = made(["Ambient", "Indie Rock", "Polka"])
        let sections = GenreGroups.grouped(genres, preferences: p)
        let late = sections.first { $0.group.id == "custom.late" }
        #expect(late?.group.name == "Late nights")
        #expect(late?.genres.map(\.name) == ["Ambient", "Indie Rock"], "A to Z; a genre known to be empty isn't shown")
        #expect(late?.albumCount == 3 && late?.songCount == 22)
        #expect(sections.first { $0.group.id == "rock" }?.genres.map(\.name) == ["Indie Rock"], "still in its usual group")
        #expect(sections.first { $0.group.id == "electronic" }?.genres.map(\.name) == ["Ambient"])
        #expect(sections.map(\.group.id).last == "custom.late", "the owner's groups after the built-in ones")
        // A moved genre picked too: in the group it was moved to, and in the one made with it.
        var moved = p
        moved.assignments[GenreGroups.key("Ambient")] = "jazz"
        let again = GenreGroups.grouped(genres, preferences: moved)
        #expect(again.first { $0.group.id == "jazz" }?.genres.map(\.name) == ["Ambient"])
        #expect(again.first { $0.group.id == "custom.late" }?.genres.map(\.name) == ["Ambient", "Indie Rock"])
        // Picked by its folded name: another spelling of the same genre is the same genre.
        let spelled = GenreGroups.grouped([Genre(name: "indie-rock", songCount: 1, albumCount: 1)], preferences: p)
        #expect(spelled.first { $0.group.id == "custom.late" }?.genres.map(\.name) == ["indie-rock"])
        // Hidden, it isn't listed; with none of its genres on the server, it isn't either.
        var hidden = p
        hidden.hidden = ["custom.late"]
        #expect(!GenreGroups.grouped(genres, preferences: hidden).contains { $0.group.id == "custom.late" })
        #expect(!GenreGroups.grouped([genres[2]], preferences: p).contains { $0.group.id == "custom.late" })
    }

    /// At most 64 genres a group and 256 in all, each name as long as Preferences keeps; members of a group that isn't
    /// one of the owner's are dropped, and so are repeats.
    @Test func caps() {
        #expect(GenrePreferences.maxMembersPerGroup == 64 && GenrePreferences.maxMembers == 256)
        var p = GenrePreferences.defaultValue
        let ids = (0..<6).map { "custom.\($0)" }
        p.customGroups = ids
        for id in ids { p.customMembers[id] = (0..<70).map { "\(id) genre \($0)" } }
        p.customMembers["custom.gone"] = ["jazz"]
        p.customMembers["custom.0"]?.insert("custom.0 genre 1", at: 0)
        p.customMembers["custom.1"]?.append(String(repeating: "x", count: GenrePreferences.maxTextLength + 1))
        let n = p.normalised()
        #expect(n.customMembers["custom.gone"] == nil, "not one of the owner's groups")
        #expect(n.customMembers["custom.0"]?.count == 64)
        #expect(n.customMembers["custom.0"]?.prefix(2) == ["custom.0 genre 1", "custom.0 genre 0"], "repeats dropped, order kept")
        #expect(n.customMembers.values.map(\.count).reduce(0, +) == 256)
        #expect(n.customMembers["custom.4"] == nil && n.customMembers["custom.3"]?.count == 64, "the first groups keep theirs")
        #expect(n.customMembers.values.joined().allSatisfy { $0.count <= GenrePreferences.maxTextLength })
        // A group the caps let go takes its members with it.
        var many = GenrePreferences.defaultValue
        many.customGroups = (0..<20).map { "custom.\($0)" }
        many.customMembers["custom.19"] = ["jazz"]
        #expect(many.normalised().customMembers.isEmpty)
        // An empty list is no list.
        var empty = made([])
        empty.customMembers["custom.late"] = []
        #expect(empty.normalised().customMembers.isEmpty)
    }

    /// Preferences saved before round 30 have no members: everything else is read as it was. A members entry that
    /// isn't a list of names reads as none, and the rest is kept.
    @Test func oldPreferencesDecode() throws {
        let old = Data(#"""
        {"version":1,"mode":"all","assignments":{"chanson":"custom.a"},"groupNames":{"custom.a":"Dinner"},"hidden":["pop"],
         "customGroups":["custom.a"],"groupSort":"newest","genreSort":"artist"}
        """#.utf8)
        let read = GenrePreferences.decode(old)
        #expect(read.mode == .all && read.assignments == ["chanson": "custom.a"] && read.groupNames == ["custom.a": "Dinner"])
        #expect(read.hidden == ["pop"] && read.customGroups == ["custom.a"] && read.groupSort == .newest && read.genreSort == .artist)
        #expect(read.customMembers.isEmpty)
        let odd = Data(#"{"version":1,"mode":"all","customGroups":["custom.a"],"customMembers":{"custom.a":5}}"#.utf8)
        #expect(GenrePreferences.decode(odd).customMembers.isEmpty && GenrePreferences.decode(odd).mode == .all)
        var saved = made(["Ambient", "Chanson"])
        saved.mode = .all
        let back = GenrePreferences.decode(saved.encoded())
        #expect(back.customMembers == ["custom.late": ["ambient", "chanson"]] && back.groupNames["custom.late"] == "Late nights")
    }
    /// Fix round 1 (M2): one malformed members entry is dropped on its own; the other groups keep their genres.
    @Test func malformedMemberEntryDropsOnlyItself() {
        let stored = Data(#"""
        {"version":1,"mode":"all","customGroups":["custom.a","custom.b","custom.c"],
         "customMembers":{"custom.a":["ambient"],"custom.b":5,"custom.c":["chanson",7]}}
        """#.utf8)
        let read = GenrePreferences.decode(stored)
        #expect(read.customMembers == ["custom.a": ["ambient"]], "\(read.customMembers)")
        #expect(read.mode == .all && read.customGroups == ["custom.a", "custom.b", "custom.c"])
    }
}
