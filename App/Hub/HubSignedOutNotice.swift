import DesignSystem
import HubKit
import SwiftUI

/// Round 43 I2 (owner, 2026-12-18; plan §5 I2 item 5, §6; D663): the Magpie server signed this device out
/// (`signed_out`): "Your Magpie server signed this iPhone out. Sign in again to carry on." Text and a symbol (D3), read
/// out when it appears.
struct HubSignedOutNotice: View {
    private let themed = Themed()

    var body: some View {
        let p = themed.palette
        Label(HubCopy.signedOut(), systemImage: "person.crop.circle.badge.xmark")
            .font(.callout).foregroundStyle(p.inkColor)
            .padding(Tokens.Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(p.surfaceColor, in: RoundedRectangle(cornerRadius: Tokens.Radius.card / 2))
            .accessibilityIdentifier("hub-signed-out")
            .onAppear { AccessibilityNotification.Announcement(HubCopy.signedOut()).post() }
    }
}

/// Round 43 I2 (D660; no dead buttons): signed in to a Magpie server whose library isn't ready for this user (no sign-in
/// saved there, or refused): the state in §6's words with its symbol, the server's page, and Sign out. In place of the
/// sign-in, which has nothing to ask.
struct HubNoLibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var confirmSignOut = false
    private let themed = Themed()

    var body: some View {
        let p = themed.palette
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            Text(HubCopy.rowTitle).magpieDisplay(.largeTitle).accessibilityAddTraits(.isHeader)
            if let username = model.hubMode?.username {
                Text(HubCopy.signedInAs(username)).font(.body).foregroundStyle(p.ink2Color)
            }
            if let line = HubCopy.state(libraryState) {
                Label(line.text, systemImage: line.symbol).font(.body)
                    .accessibilityIdentifier("hub-library-state")
            }
            Text(HubCopy.keepsSignIns).font(.footnote).foregroundStyle(p.ink2Color)
            if let page = model.hubAccountPage {
                Button { openURL(page) } label: {
                    Label(HubCopy.openServer, systemImage: "safari").font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hub-open-server")
            }
            Button(role: .destructive) { confirmSignOut = true } label: {
                Text(HubCopy.signOut).font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("hub-sign-out")
        }
        .padding(.horizontal, Tokens.Spacing.largeTitleMargin)
        .padding(.top, Tokens.Spacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .confirmationDialog(HubCopy.signOutConfirm, isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button(HubCopy.signOut, role: .destructive) { Task { await model.signOutOfHub() } }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// The library's state: Navidrome's, or Aurral's when Navidrome isn't set up.
    private var libraryState: HubServiceState {
        let services = model.hubMode?.services ?? [:]
        let navidrome = services[.navidrome] ?? .notSetUp
        if navidrome == .notSetUp, let aurral = services[.aurral], aurral != .notSetUp { return aurral }
        return navidrome == .notSetUp ? .needsSignIn : navidrome
    }
}
