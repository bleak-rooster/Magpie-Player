import AudioMuseKit
import SwiftUI

/// Round 41 A3 (owner, 2026-12-16: "its length set in settings"; plan decision 15; D613): Settings › AudioMuse-AI ›
/// "Smart playlist length", 10 to 100 in steps of 5. Read from the model's observed state (which writes through to
/// `magpie.smartPlaylist.length`), never from `UserDefaults` in the body, which SwiftUI doesn't see change.
struct SmartPlaylistLengthSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // Nothing shows for a feature that isn't there: with no connection, or no Navidrome library, there is no length.
        if model.audioMuseState.connection != nil, !model.isAurralOnly {
            @Bindable var state = model.suggestionsState
            Section {
                Picker(SmartPlaylistCopy.lengthLabel, selection: $state.smartLength) {
                    ForEach(Array(SimilarMix.lengths), id: \.self) { Text(SmartPlaylistCopy.lengthValue($0)).tag($0) }
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("smart-playlist-length")
            }
        }
    }
}
