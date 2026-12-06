import SwiftUI

/// Round 32 T1: Search's placeholder. Round 32 T2 owns this file (plan §5.8: your library only; D465–D471).
struct TVSearchScreen: View {
    var body: some View {
        // Round 32 T2 hook: search within your library.
        TVPlaceholder(title: "Search", line: "Search your library here.", symbol: "magnifyingglass")
            .accessibilityIdentifier("tv-search")
    }
}
