import DesignSystem
import HubKit
import SwiftUI

/// Round 43 I3 (owner, 2026-12-18; plan §5 I3, §6; D668–D674): Settings › Accounts & Servers › Magpie server. The address
/// and who is signed in, the line saying the server keeps the sign-ins, **Open Magpie server**, the services it hasn't
/// set up, the way back to the earlier sign-ins (while they are still here), and **Sign out** with its warning.
struct MagpieServerSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var confirmsSignOut = false
    @State private var confirmsForget = false
    @State private var working = false
    /// Closes the Settings sheet (this page's own `dismiss` would only go back).
    let dismissSettings: () -> Void

    var body: some View {
        Form {
            if let hub = model.hubMode {
                Section {
                    LabeledContent(HubCopy.address) { AddressValue(value: hub.address.absoluteString, base: hub.address) }
                        .accessibilityElement(children: .combine)
                    LabeledContent("Signed in as", value: hub.username)
                        .accessibilityIdentifier("hub-signed-in-as")
                } footer: {
                    Text(HubCopy.keepsSignIns)
                }
                if let page = model.hubAccountPage {
                    Section {
                        Button { openURL(page) } label: {
                            Label(HubCopy.openServer, systemImage: "safari")
                                .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .accessibilityHint("Opens your Magpie server in Safari")
                        .accessibilityIdentifier("hub-open-server")
                    }
                }
                if let line = HubSettings.notSetUpLine(hub) {
                    Section {
                        Label(line, systemImage: "minus.circle").accessibilityIdentifier("hub-not-set-up")
                    }
                }
                if HubSettings.offersBackRows(hub: hub, hasEarlierSignIns: model.hasEarlierSignIns) {
                    backSection
                }
                Section {
                    Button(HubCopy.signOut, role: .destructive) { confirmsSignOut = true }
                        .frame(minHeight: Tokens.minHitSize)
                        .accessibilityIdentifier("settings-hub-sign-out")
                }
            }
        }
        .navigationTitle(HubCopy.rowTitle)
        .navigationBarTitleDisplayMode(.inline)
        // §6: with earlier sign-ins kept, signing out also forgets them and the downloads; it points to the way back.
        .confirmationDialog(model.hasEarlierSignIns ? HubCopy.signOutAfterMoveConfirm() : HubCopy.signOutConfirm,
                            isPresented: $confirmsSignOut, titleVisibility: .visible) {
            Button(HubCopy.signOut, role: .destructive) {
                dismissSettings()
                Task { await model.signOutOfHub() }
            }
            .accessibilityIdentifier("settings-hub-sign-out-confirm")
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(HubCopy.forgetEarlierConfirm, isPresented: $confirmsForget, titleVisibility: .visible) {
            Button(HubCopy.forgetEarlier, role: .destructive) { model.forgetEarlierSignIns() }
                .accessibilityIdentifier("settings-hub-forget-confirm")
            Button("Cancel", role: .cancel) {}
        }
    }

    /// §4.9 step 6 and D-P27/D-P28.
    private var backSection: some View {
        Section {
            Button {
                guard !working else { return }
                working = true
                Task {
                    await model.signInDirectlyInstead()
                    working = false
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(HubCopy.signInDirectly)
                    Text(HubCopy.signInDirectlyDetail).font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize, alignment: .leading)
                .contentShape(Rectangle())
            }
            .disabled(working)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings-hub-sign-in-directly")
            Button(HubCopy.forgetEarlier, role: .destructive) { confirmsForget = true }
                .frame(minHeight: Tokens.minHitSize)
                .accessibilityIdentifier("settings-hub-forget-earlier")
        } footer: {
            Text(HubCopy.earlierSignInsKept())
        }
    }
}

/// Round 43 I3 (§6): the Move row, at the foot of Accounts & Servers in direct mode. The sheet it opens hangs on
/// Settings itself (`HubMoveSheet`): the row goes away once moved, and the sheet must stay to say how it went.
struct HubMoveRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(HubCopy.moveRow)
                    Text(HubCopy.moveRowDetail).font(.footnote).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: HubCopy.symbol).accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize, alignment: .leading)
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings-move-to-hub")
    }
}

/// I2's form, moving: each outcome in §6's words. A move that worked stays on screen (its notes) until Done.
struct HubMoveSheet: View {
    let close: () -> Void
    @State private var finished = false

    var body: some View {
        NavigationStack {
            ScrollView {
                HubSignInForm(moves: true, onDone: { finished = true })
                    .padding(Tokens.Spacing.l)
            }
            .navigationTitle(HubCopy.moveRow)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(finished ? "Done" : "Cancel", action: close).accessibilityIdentifier("settings-move-close")
                }
            }
        }
    }
}
