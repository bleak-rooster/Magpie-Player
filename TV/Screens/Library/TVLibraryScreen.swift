import SwiftUI

/// Round 32 T1: Library's placeholder. Round 32 T2 owns this file and the folder (plan §5.6, §5.7: Artists, Albums,
/// Songs, Genres, Favourites, Finds; D465–D471).
struct TVLibraryScreen: View {
    var body: some View {
        // Round 32 T2 hook: Artists, Albums, Songs, Genres, Favourites, Finds.
        TVPlaceholder(title: "Library", line: "Your artists, albums and songs will show here.", symbol: "square.stack")
            .accessibilityIdentifier("tv-library")
    }
}
