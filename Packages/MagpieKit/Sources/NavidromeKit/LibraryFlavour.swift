import Foundation

public enum LibraryFlavour: Sendable, Equatable {
    case navidrome
    case aurral(username: String, password: String)
    public var isAurral: Bool { if case .aurral = self { true } else { false } }
    public static let olderAurral = ""
}
