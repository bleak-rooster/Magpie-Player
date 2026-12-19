import SwiftUI

/// Round 32 K1 (owner, 2026-12-06, Q3; D436): "Share sign-ins with your other devices" and its footer, on Settings ›
/// Navidrome (signed in) and, ruling c4, on the same page in Aurral only (the Aurral sign-in is shared too). The switch
/// moves the sign-ins at once; a move that fails leaves it as it was and says so (text and symbol).
struct SignInSharingSection: View {
    @Environment(AppModel.self) private var model
    @State private var sharingError: String?

    var body: some View {
        if model.hubMode != nil {   // Round 43 I3 (D671): each device signs in to the Magpie server itself
            Section {
                Text(HubCopy.sharingLine).accessibilityIdentifier("settings-share-sign-ins-hub")
            }
        } else {
            switchSection
        }
    }

    private var switchSection: some View {
        Section {
            Toggle(SignInSharingCopy.toggle, isOn: Binding(
                get: { model.sharesSignIns },
                set: { sharingError = model.setSharesSignIns($0) }))
                .accessibilityIdentifier("settings-share-sign-ins")
            if let sharingError {
                Label(sharingError, systemImage: "exclamationmark.triangle.fill")
                    .accessibilityIdentifier("settings-share-sign-ins-error")
            }
        } footer: {
            Text(SignInSharingCopy.footer(sharing: model.sharesSignIns))   // fix round 1 (KL3)
        }
        .onAppear { model.refreshSharesSignIns() }
    }
}
