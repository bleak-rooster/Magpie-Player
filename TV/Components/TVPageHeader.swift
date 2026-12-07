import SwiftUI
import TVCore

/// Round 33 P1 (owner, 2026-12-08; R3, D506): "Play or Shuffle as separate buttons for Artists, Playlists and Albums."
/// Two buttons, each its own focus target: Play filled (the main thing a page does), Shuffle bordered beside it, both
/// with a word and a symbol. They sit in a plain stack, never inside a `List` row (on tvOS a row with two buttons
/// focuses as one row, so only the row's first action could ever be pressed). Album, playlist, artist and Discover
/// pages (Round 33 A1) all use this.
struct TVPlayShuffleButtons: View {
    let play: () -> Void
    let shuffle: () -> Void

    var body: some View {
        HStack(spacing: 32) {
            Button(TVBrowseCopy.play, systemImage: "play.fill", action: play)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("tv-page-play")
            Button(TVBrowseCopy.shuffle, systemImage: "shuffle", action: shuffle)
                .buttonStyle(.bordered)
                .accessibilityIdentifier("tv-page-shuffle")
        }
        .font(.headline)
        .focusSection()
    }
}

/// Round 33 P1 (D506): the top of an album's, playlist's or Discover page: the cover beside its title, line, and Play
/// and Shuffle (left out when there is nothing to play: no dead buttons). Its own focus section, so Up from the songs
/// lands on the buttons.
struct TVPageHeader: View {
    let coverId: String?
    let title: String
    let line: String
    var symbol = "music.note"
    var coverSize: CGFloat = 480
    /// Nil: nothing to play, no buttons.
    let actions: (play: () -> Void, shuffle: () -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 48) {
            TVArtwork(coverId: coverId, size: coverSize, symbol: symbol)
            VStack(alignment: .leading, spacing: 20) {
                Text(title).font(.title2.weight(.semibold)).lineLimit(2).accessibilityAddTraits(.isHeader)
                Text(line).foregroundStyle(.secondary)
                if let actions {
                    TVPlayShuffleButtons(play: actions.play, shuffle: actions.shuffle)
                        .padding(.top, 12)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .focusSection()
    }
}
