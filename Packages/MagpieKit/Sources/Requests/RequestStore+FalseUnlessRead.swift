import Foundation

/// Round 37 R37B (D580): a saved flag that claims something Magpie did (`addSent`: "the artist is Magpie's add") reads
/// as false unless it reads as a real `true`. A missing, null or damaged value never decodes as true, and never costs
/// the rest of the request (the whole file used to be set aside). Saved as a plain Bool, so the file format is unchanged.
@propertyWrapper
public struct FalseUnlessRead: Sendable, Equatable, Codable {
    public var wrappedValue: Bool

    public init(wrappedValue: Bool = false) { self.wrappedValue = wrappedValue }

    public init(from decoder: Decoder) throws {
        wrappedValue = (try? decoder.singleValueContainer().decode(Bool.self)) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(wrappedValue)
    }
}

extension KeyedDecodingContainer {
    /// A missing key (or one that can't be read) is false.
    func decode(_ type: FalseUnlessRead.Type, forKey key: Key) throws -> FalseUnlessRead {
        (try? decodeIfPresent(FalseUnlessRead.self, forKey: key)) ?? FalseUnlessRead()
    }
}
