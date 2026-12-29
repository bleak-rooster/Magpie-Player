import Foundation
import Testing
@testable import Browse

/// Round 47 A1 (owner, 2026-12-29; D718–D723): names in other alphabets (Cyrillic, Chinese, Japanese, Korean, Greek, emoji)
/// sort after Z in the server's order and now have their own entry on the bar, "~" (drawn as a globe, read "Other
/// alphabets"). "#" stays the numbers and symbols before A. The car's `key` and `sections` are unchanged (D723).
@Suite struct LetterIndexPastZTests {
    @Test func cyrillicAndChineseFileUnderOtherAlphabets() {
        #expect(LetterIndex.barLetters.count == 28)
        #expect(LetterIndex.barLetters.first == "#" && LetterIndex.barLetters.last == "~")
        #expect(Array(LetterIndex.barLetters[1...26]) == Array(LetterIndex.letters[1...26]))
        #expect(LetterIndex.otherAlphabets == "~")
        for name in ["Кино", "周杰伦", "おやすみ", "한국", "Ωmega", "Ёлка"] {
            #expect(LetterIndex.barKey(name) == "~", "\(name)")
            #expect(LetterIndex.key(name) == "#", "the car's key is unchanged (D723): \(name)")
        }
        #expect(LetterIndex.barKey("The Кино", ignoringArticles: LetterIndex.navidromeArticles) == "~")
        #expect(LetterIndex.barKey("Àlbum") == "A" && LetterIndex.barKey("Œuvre") == "O")
        // In the server's order the other alphabets are one run after Z: their own section, labelled.
        let names = ["13 Ghosts", "Abba", "Zed", "Кино", "Кукушка", "周杰伦"]
        let sections = LetterIndex.sections(names, splitPastZ: true) { $0 }
        #expect(sections.map(\.key) == ["#", "A", "Z", "~"])
        #expect(sections.last?.range == 3..<6)
        #expect(sections.last?.isFirstOfKey == true)
    }

    @Test func digitsStayUnderHash() {
        for name in ["13 Ghosts", "9 Lives", "(What's the Story)", "!!!", "", "   ", "'Til Tuesday"] {
            #expect(LetterIndex.barKey(name) == "#", "\(name)")
        }
        let sections = LetterIndex.sections(["13 Ghosts", "9 Lives", "Abba"], splitPastZ: true) { $0 }
        #expect(sections.map(\.key) == ["#", "A"])
        #expect(sections.first?.range == 0..<2 && sections.first?.isFirstOfKey == true)
    }

    /// The car's lists (D64, D65) still see today's sections exactly: both "#" runs under "#".
    @Test func splitPastZFalseIsTodaysSections() {
        let names = ["13 Ghosts", "Abba", "Aha", "The Band", "Bee", "¡Forward, Russia!", "Fox", "Zed", "Кино", "周杰伦"]
        typealias S = LetterIndex.Section
        let fixture: [S] = [
            S(key: "#", range: 0..<1, isFirstOfKey: true),
            S(key: "A", range: 1..<3, isFirstOfKey: true),
            S(key: "T", range: 3..<4, isFirstOfKey: true),
            S(key: "B", range: 4..<5, isFirstOfKey: true),
            S(key: "#", range: 5..<6, isFirstOfKey: false),
            S(key: "F", range: 6..<7, isFirstOfKey: true),
            S(key: "Z", range: 7..<8, isFirstOfKey: true),
            S(key: "#", range: 8..<10, isFirstOfKey: false),
        ]
        #expect(LetterIndex.sections(names, splitPastZ: false) { $0 } == fixture)
        #expect(LetterIndex.sections(names) { $0 } == fixture)
        let articled = LetterIndex.sections(names, ignoringArticles: LetterIndex.navidromeArticles, splitPastZ: false) { $0 }
        #expect(articled == LetterIndex.sections(names, ignoringArticles: LetterIndex.navidromeArticles) { $0 })
        #expect(articled.map(\.key) == ["#", "A", "B", "#", "F", "Z", "#"])
    }

    /// The bottom run is the target; a D425 straggler ("¡Viva!", sorted by the server among the V's) stays a "#" row.
    @Test func targetOtherAlphabetsIsTheBottomRun() {
        let names = ["13 Ghosts", "Abba", "Van", "¡Viva!", "Vox", "Zed", "Кино", "周杰伦"]
        let sections = LetterIndex.sections(names, splitPastZ: true) { $0 }
        #expect(sections.map(\.key) == ["#", "A", "V", "#", "V", "Z", "~"])
        #expect(sections[3].isFirstOfKey == false, "the straggler carries no label")
        #expect(LetterIndex.target("~", in: sections)?.range == 6..<8)
        #expect(LetterIndex.target("#", in: sections)?.range == 0..<1)
        #expect(LetterIndex.target("V", in: sections)?.range == 2..<3)
    }

    @Test func emptyLetterGoesToTheNextWithItems() {
        let sections = LetterIndex.sections(["Abba", "Cat", "Zed", "Кино"], splitPastZ: true) { $0 }
        #expect(LetterIndex.target("B", in: sections)?.key == "C")
        #expect(LetterIndex.target("D", in: sections)?.key == "Z")
        #expect(LetterIndex.target("#", in: sections)?.key == "A")
        #expect(LetterIndex.target("~", in: sections)?.key == "~")
        let noOthers = LetterIndex.sections(["Abba", "Cat"], splitPastZ: true) { $0 }
        #expect(LetterIndex.target("~", in: noOthers)?.key == "C", "nothing after it: the nearest before")
        #expect(LetterIndex.target("Z", in: noOthers)?.key == "C")
        let onlyOthers = LetterIndex.sections(["Zed", "Кино"], splitPastZ: true) { $0 }
        #expect(LetterIndex.target("Y", in: onlyOthers)?.key == "Z")
        #expect(LetterIndex.target("?", in: onlyOthers) == nil)
        #expect(LetterIndex.target("A", in: []) == nil)
    }
}
