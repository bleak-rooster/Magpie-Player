import Foundation
import MagpieCore

public struct LibraryCapabilities: Sendable, Equatable {
    public var multipleLibraries = true
    public var nativeFilters = true
    public var scan = true
    public var bookmarks = true
    public var albumListTypes: Set<String> = []
    public var lyrics = true
    public var transcodeOffset = true
    public static func navidrome(extensions: Set<String>) -> LibraryCapabilities { LibraryCapabilities() }
    public static func aurral(extensions: Set<String>) -> LibraryCapabilities { LibraryCapabilities() }
    public func supports(_ type: AlbumListType) -> Bool { true }
}

extension NavidromeClient { public func capabilities() async throws -> LibraryCapabilities { LibraryCapabilities() } }
