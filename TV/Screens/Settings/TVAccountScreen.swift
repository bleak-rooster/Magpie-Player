import SwiftUI
import TVCore

/// Round 32 T4 (owner, 2026-12-06): Settings › Navidrome (or Aurral library) on the TV (plan §5.10; D482): the addresses,
/// who is signed in, and Sign Out, which asks first and calls `TVModel.signOut()` (the sign-in leaves this TV's Keychain;
/// nothing changes on the server).
struct TVAccountScreen: View {
    @Environment(TVModel.self) private var model
    @State private var askingSignOut = false

    var body: some View {
        List {
            if let session = model.session {
                Section("Addresses") {
                    ForEach(session.endpoint.bases, id: \.self) { base in
                        Text(base.absoluteString).accessibilityLabel("Address \(base.absoluteString)")
                    }
                }
                Section {
                    TVSettingsRow(title: "Signed in as", value: session.credentials.username)
                        .accessibilityElement(children: .combine)
                    Button("Sign Out", role: .destructive) { askingSignOut = true }
                        .accessibilityIdentifier("tv-settings-sign-out")
                }
            }
        }
        .navigationTitle(model.session?.source == .aurral ? "Aurral library" : "Navidrome")
        .alert(TVCopy.signOutTitle, isPresented: $askingSignOut) {
            Button("Sign Out", role: .destructive) { model.signOut() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(TVCopy.signOutMessage)
        }
    }
}

/// Round 32 T4 (owner, 2026-12-06): plan §5.11's refused sign-in. "Sign In Again" forgets the refused sign-in, so the
/// typed sign-in opens (the TV never retries a password the server refused).
struct TVSignInAgainView: View {
    @Environment(TVModel.self) private var model

    static let line = "Your music server didn’t accept the saved sign-in."

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(Self.line, systemImage: "person.crop.circle.badge.exclamationmark")
            Button("Sign In Again") { model.signOut() }
                .accessibilityIdentifier("tv-sign-in-again")
        }
    }
}
