import Foundation
import MagpieCore
import NavidromeKit

// RED stubs (round 29 E2): the API only, no behaviour.
extension AppModel {
    var libraryGates: LibraryCapabilities { .navidrome(extensions: []) }
    var hidesFindsAndTries: Bool { false }
    var libraryOffersLetterIndex: Bool { true }
    var libraryOffersGenreSort: Bool { true }
    var libraryOffersRecentlyAdded: Bool { true }
    var libraryListsLibraries: Bool { true }
    var navidromeLibrariesHidden: Bool { false }
    var homeShowsFinishSettingUp: Bool { showsFinishSettingUp }
}

enum AurralModeCopy {
    static let oneLibrary = ""
}
