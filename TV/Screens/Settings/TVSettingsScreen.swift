import SwiftUI

/// Round 32 T1: Settings' placeholder: who is signed in, where. Round 32 T4 owns this file and the folder (plan §5.10:
/// Navidrome or Aurral library with Sign Out, Libraries, Streaming quality, Count plays, Your settings, About;
/// D478–D482).
struct TVSettingsScreen: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        // Round 32 T4 hook: the settings list.
        TVPlaceholder(title: "Settings", line: signedInLine, symbol: "gearshape")
            .accessibilityIdentifier("tv-settings")
    }

    /// "Signed in as jordan · music.example" (plan §5.10's row).
    private var signedInLine: String {
        guard let session = model.session else { return "" }
        let host = session.endpoint.bases.first?.host(percentEncoded: false) ?? ""
        return "Signed in as \(session.credentials.username) · \(host)"
    }
}
