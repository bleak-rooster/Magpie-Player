import AudioMuseKit
import SwiftUI

/// Round 41 A4 (owner, 2026-12-16; plan decision 17; D615): Settings › AudioMuse-AI › "Keep playing" and, while it is on,
/// "Songs to line up", 5 to 25. Read from the keeper's observed state, which writes through to `UserDefaults` (SwiftUI
/// doesn't see that change). Nothing shows without a connection or with an Aurral-only library: it couldn't work.
struct KeepPlayingSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.audioMuseConnection != nil, !model.isAurralOnly {
            @Bindable var keeper = model.keepPlaying
            Section {
                Toggle(KeepPlayingCopy.title, isOn: $keeper.isOn)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("keep-playing")
                if keeper.isOn {
                    Picker(KeepPlayingCopy.countLabel, selection: $keeper.count) {
                        ForEach(Array(KeepPlayingPlan.counts), id: \.self) { Text("\($0)").tag($0) }
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("keep-playing-count")
                }
            } footer: {
                Text(KeepPlayingCopy.footer)
            }
        }
    }
}
