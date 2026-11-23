import SwiftUI

/// Round 29 E3 (owner, 2026-11-23, Q4; D389): Settings › Navidrome in Aurral only, while favourites wait to be mirrored
/// into Navidrome: "1 favourite isn’t in Navidrome yet. Magpie adds it when Navidrome has the song." (text and symbol;
/// nothing to tap). Hidden when none wait.
struct FavouriteMirrorWaitingSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let line = FavouriteMirrorCopy.waiting(model.favouriteMirrorWaiting) {
            Section {
                Label(line, systemImage: "clock")
                    .accessibilityIdentifier("favourite-mirror-waiting")
            }
        }
    }
}
