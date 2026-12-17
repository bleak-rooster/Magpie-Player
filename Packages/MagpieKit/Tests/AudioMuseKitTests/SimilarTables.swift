import Foundation
import Testing
@testable import AudioMuseKit

/// The tables the web player's rules are tested with too (its `rules/similar/__fixtures__`), copied unchanged: both
/// platforms give the same answers. A change to a rule changes its table first, in both repos.
enum Tables {
    static let random: RandomTable = load("random32")
    static let suggestions: SuggestionTable = load("suggestionSets")
    static let mix: MixTable = load("similarMix")
    static let keepPlaying: KeepPlayingTable = load("keepPlayingPlan")

    private static func load<T: Decodable>(_ name: String) -> T {
        do {
            let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Tables"))
            return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
        } catch {
            fatalError("\(name).json: \(error)")
        }
    }
}

struct Song: Decodable, Sendable {
    var id, title, artist: String
    var barred: Bool?
    var chosen: Bool?
    var similar: SimilarSong { SimilarSong(id: id, title: title, artist: artist) }
}

/// A saved setting as JSON has it: a number, a text or nothing.
struct Saved: Decodable, Sendable {
    var number: Double?
    var text: String?

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        number = try? value.decode(Double.self)
        text = try? value.decode(String.self)
    }

    var any: Any? { number ?? text }
}

struct SavedRow: Decodable, Sendable { var saved: Saved; var expect: Int }

struct RandomTable: Decodable, Sendable {
    struct Next: Decodable, Sendable { var seed: UInt32; var expect: [UInt32] }
    struct Below: Decodable, Sendable { var seed: UInt32; var bounds: [Int]; var expect: [Int] }
    var next: [Next]
    var below: [Below]
}

struct SuggestionTable: Decodable, Sendable {
    struct Seeds: Decodable, Sendable { var name: String; var songs: [Song]; var seed: UInt32; var used: [String]?; var expect: [String] }
    struct PerSeed: Decodable, Sendable { var seeds: Int; var n: Int }
    struct Shape: Decodable, Sendable { var sets: [[String]]; var reserve: [String]; var wantsMore: Bool?; var shown: Int? }
    struct Sets: Decodable, Sendable { var name: String; var playlist: [Song]; var answers: [[Song]]; var barred: [String]?; var expect: Shape }
    enum Step: Decodable, Sendable {
        case next
        case takeOut(String)

        init(from decoder: any Decoder) throws {
            if let word = try? decoder.singleValueContainer().decode(String.self) {
                guard word == "next" else { throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: word)) }
                self = .next
            } else {
                self = .takeOut(try decoder.container(keyedBy: Key.self).decode(String.self, forKey: .takeOut))
            }
        }
        enum Key: CodingKey { case takeOut }
    }
    struct Cycle: Decodable, Sendable { var name: String; var songs: [Song]; var steps: [Step]; var expect: Shape }
    var seeds: [Seeds]
    var perSeed: [PerSeed]
    var sets: [Sets]
    var cycle: [Cycle]
}

struct MixTable: Decodable, Sendable {
    struct Request: Decodable, Sendable { var length: Int; var n: Int }
    struct Mix: Decodable, Sendable { var name: String; var seed: Song; var answer: [Song]; var barred: [String]?; var length: Int; var expect: [String] }
    var length: [SavedRow]
    var request: [Request]
    var mix: [Mix]
}

struct KeepPlayingTable: Decodable, Sendable {
    struct Wanted: Decodable, Sendable { var count: Int; var upcoming: Int; var expect: Int }
    struct Ask: Decodable, Sendable { var id: String; var weight: Double }
    struct SeedsWanted: Decodable, Sendable { var asks: [Ask]; var earlier: [String] }
    struct Seeds: Decodable, Sendable {
        var name: String; var queue: [Song]; var heard: [String]; var skipped: [String]; var barred: [String]?; var expect: SeedsWanted
    }
    struct Answer: Decodable, Sendable { var weight: Double; var songs: [Song] }
    struct Play: Decodable, Sendable { var id: String; var at: Double }
    struct Picks: Decodable, Sendable {
        var name: String; var answers: [Answer]; var queue: [Song]; var recent: [Play]; var now: Double
        var skippedArtists: [String]; var barred: [String]?; var wanted: Int; var expect: [String]
    }
    var count: [SavedRow]
    var wanted: [Wanted]
    var seeds: [Seeds]
    var picks: [Picks]
}
