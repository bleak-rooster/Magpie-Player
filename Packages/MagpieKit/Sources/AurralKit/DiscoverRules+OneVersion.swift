import Foundation

/// Round 34 D1 (owner, 2026-12-08): "make sure that there is no double up of playlists and flows based on who the
/// playlists/flow is named under. In Discover, it should only show one version." Added for the Apple TV's Discover
/// (proposed D526); nothing on the phone calls it.
extension DiscoverRules {
    /// D181's older prefixes, longest first (folded).
    static let legacyPrefixes = ["aurral shared ", "[as] ", "aurral ", "[a] "]

    /// The name one version stands for: folded (`normalised`: case, diacritics, spaces), without Aurral's " (n)" copy
    /// number, without one of D181's older prefixes ("[A] ", "Aurral ", "[AS] ", "Aurral Shared "), in Aurral's file-name
    /// form (`<>:"/\|?*` as "_"). An owner's "<owner> - <name>" isn't taken off here (a name may hold " - "): a playlist
    /// is grouped through the items it is named as.
    public static func versionKey(_ name: String) -> String {
        var folded = normalised(name)
        if let base = withoutCopyNumber(folded) { folded = base }
        if let prefix = legacyPrefixes.first(where: { folded.hasPrefix($0) && folded.count > $0.count }) {
            folded = String(folded.dropFirst(prefix.count))
        }
        return fileName(folded)
    }
}

/// Round 34 D1: the Apple TV asks whether a bootstrap names Aurral 3 without spelling `.contract` (an `AurralClient`
/// member's name, which the TV's read-only pin refuses wherever it appears, D519).
extension AurralBootstrap {
    /// App contract 2 (Aurral 3), as the phone's `discoverOnAurral3` reads it.
    public var isAurral3: Bool { capabilities.contract == .v2_3x }
}
