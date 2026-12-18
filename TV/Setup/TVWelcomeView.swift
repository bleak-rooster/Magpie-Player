import SwiftUI

/// Round 32 T1 (owner, 2026-12-06): the TV's welcome (plan §5.3; D464). Typed sign-in only this round: "Copy sign-in
/// from your iPhone" (Q4) is deferred, so its button isn't shown (no dead buttons). The Magpie mark is a placeholder
/// symbol until Round 32 T5 renders the TV's artwork.
struct TVWelcomeView: View {
    @Environment(TVModel.self) private var model   // Round 43 I4

    var body: some View {
        NavigationStack {
            VStack(spacing: 40) {
                // Round 32 T5 hook (D491): the Magpie mark, 240 pt: the green cover (scripts/render-tv-icons.swift).
                Image("MagpieMark")
                    .resizable()
                    .frame(width: 240, height: 240)
                    .clipShape(.rect(cornerRadius: 40))
                    .accessibilityHidden(true)
                Text("Welcome to Magpie")
                    .font(.title.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Play the music from your own server, right here on your TV.")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                // Round 43 I4 (D677): signed out by the Magpie server: §6's notice, text and a symbol.
                if let notice = model.hubState.notice {
                    Label(notice, systemImage: "person.crop.circle.badge.exclamationmark")
                        .font(.headline)
                        .accessibilityIdentifier("tv-hub-signed-out")
                }
                NavigationLink {
                    TVSignInView()
                } label: {
                    Label("Sign in to your music server", systemImage: "keyboard")
                        .frame(minWidth: 600)
                }
                .accessibilityIdentifier("tv-welcome-sign-in")
                // Round 32 P1 hook (Q4, deferred): "Copy sign-in from your iPhone" goes here (TV/Setup/CopySignIn*).
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 60)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
