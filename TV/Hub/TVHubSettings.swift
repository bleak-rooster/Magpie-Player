import HubKit
import SwiftUI
import TVCore

/// Round 43 I4 (owner, 2026-12-18; plan §5 I4, §6; D679, D680): Settings › Magpie server on the TV: the address, who is
/// signed in, §6's line that the server keeps the sign-ins, and Sign out (asks first; a full sign-out). While the
/// direct sign-in is still on this TV (after a move): "Sign in directly instead" with its line (D-P27, D-P28). No "Open
/// Magpie server": tvOS has no browser to open it in, so it isn't offered (no dead buttons).
struct TVHubAccountScreen: View {
    @Environment(TVModel.self) private var model
    @State private var askingSignOut = false

    var body: some View {
        List {
            if let hub = model.hubMode {
                Section(TVHubCopy.address) {
                    Text(hub.base.absoluteString).accessibilityLabel("\(TVHubCopy.address) \(hub.base.absoluteString)")
                }
                Section {
                    TVSettingsRow(title: TVHubCopy.signedInAsLabel, value: hub.username)
                        .accessibilityElement(children: .combine)
                    Button(TVHubCopy.signOut, role: .destructive) { askingSignOut = true }
                        .accessibilityIdentifier("tv-hub-sign-out")
                } footer: {
                    Label(TVHubCopy.keepsSignIns, systemImage: "person.2")
                }
                if model.hasEarlierSignIns {
                    Section {
                        Button(TVHubCopy.signInDirectly) { model.signInDirectlyInstead() }
                            .accessibilityIdentifier("tv-hub-sign-in-directly")
                    } header: {
                        Text(TVHubCopy.earlierKept)
                    } footer: {
                        Text(TVHubCopy.signInDirectlyLine)
                    }
                }
            }
        }
        .navigationTitle(TVHubCopy.settingsTitle)
        .accessibilityIdentifier("tv-hub-account")
        .alert(model.hasEarlierSignIns ? TVHubCopy.signOutConfirmWithEarlier : TVHubCopy.signOutConfirm,
               isPresented: $askingSignOut) {
            Button(TVHubCopy.signOut, role: .destructive) { model.signOut() }
            Button("Cancel", role: .cancel) {}
        }
    }
}

/// Round 43 I4 (D680): a service the TV uses, through the Magpie server: its state as text and a symbol, never a shape
/// alone. Ready: "Through your Magpie server"; anything else: "Set this up on your Magpie server." (§6's TV line). Not
/// a button: there is nothing to do on the TV.
struct TVHubServiceRow: View {
    let title: String
    let state: HubServiceState?

    var body: some View {
        let ready = state == .ready
        HStack {
            Text(title)
            Spacer()
            Label(ready ? TVHubCopy.throughServer : TVHubCopy.setUpThere,
                  systemImage: ready ? "checkmark.circle" : "person.crop.circle.badge.exclamationmark")
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
