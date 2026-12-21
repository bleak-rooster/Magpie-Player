import MagpieCore
import SwiftUI
import TVCore

/// Round 32 T1: Settings' placeholder. Round 32 T4 (owner, 2026-12-06): Settings on the TV (plan §5.10; D480–D482):
/// the account (Navidrome or Aurral library, with Sign Out), Libraries, Streaming quality, Count plays, Your settings
/// and About. A refused saved sign-in shows "Sign In Again" first (§5.11). Every row either works or says why; nothing
/// focusable is dead.
struct TVSettingsScreen: View {
    @Environment(TVModel.self) private var model
    @State private var offering: TVSnapshotOffer?
    @State private var moving = false   // Round 43 I4 (D678): Move to a Magpie server

    var body: some View {
        let settings = model.settings
        NavigationStack {
            List {
                // Round 43 I4 (D680): through a Magpie server, a refused library sign-in is the server's to fix.
                if let hub = model.hubMode, settings.signInRefused || model.hubState.libraryMissing {
                    Section {
                        Label(TVHubCopy.setUpThere, systemImage: "person.crop.circle.badge.exclamationmark")
                            .accessibilityIdentifier("tv-hub-set-up-there")
                    } header: { Text(TVHubCopy.signedInAs(hub.username)) }
                } else if settings.signInRefused {
                    Section { TVSignInAgainView() }
                }
                Section {
                    if let hub = model.hubMode {   // Round 43 I4 (D679): Magpie server first, in its place
                        NavigationLink { TVHubAccountScreen() } label: {
                            TVSettingsRow(title: TVHubCopy.settingsTitle, value: TVHubCopy.signedInAs(hub.username))
                        }
                        .accessibilityIdentifier("tv-settings-hub")
                    } else {
                        NavigationLink { TVAccountScreen() } label: {
                            TVSettingsRow(title: accountTitle, value: signedInLine)
                        }
                        .accessibilityIdentifier("tv-settings-account")
                    }
                    // Round 33 A1 (owner, 2026-12-08, R4; D514): Aurral beside Navidrome (an Aurral library isn't on
                    // the TV this round: no row there, so nothing is dead).
                    if model.hubMode != nil, model.session?.source == .navidrome {   // Round 43 I4 (D680)
                        TVHubServiceRow(title: TVDiscoverCopy.settingsTitle, state: model.hubAurralRowState)   // Round 44 T1
                            .accessibilityIdentifier("tv-settings-aurral-hub")
                    } else if model.session?.source == .navidrome {
                        NavigationLink { TVAurralScreen() } label: {
                            TVSettingsRow(title: TVDiscoverCopy.settingsTitle, value: aurralValue)
                        }
                        .accessibilityIdentifier("tv-settings-aurral")
                    }
                    if settings.libraries != nil {
                        NavigationLink { TVLibrariesScreen() } label: {
                            TVSettingsRow(title: "Libraries", value: librariesValue)
                        }
                        .accessibilityIdentifier("tv-settings-libraries")
                    }
                    NavigationLink { TVQualityScreen() } label: {
                        TVSettingsRow(title: "Streaming quality", value: settings.streamingQuality.title)
                    }
                    .accessibilityIdentifier("tv-settings-quality")
                }
                countPlaysSection(settings)
                yourSettingsSection(settings)
                // Round 43 I4 (owner answer 7, D678): signed in directly, the move to a Magpie server.
                if model.hubMode == nil {
                    Section {
                        Button { moving = true } label: {
                            Label(TVHubCopy.moveRow, systemImage: "arrow.right.circle")
                        }
                        .accessibilityIdentifier("tv-settings-move-to-hub")
                    } footer: {
                        Text(TVHubCopy.moveLine)
                    }
                }
                Section {
                    TVSettingsRow(title: "About", value: TVSettingsScreen.version)
                        .accessibilityElement(children: .combine)
                }
            }
            .navigationTitle("Settings")
        }
        .accessibilityIdentifier("tv-settings")
        .task { await settings.refreshCopyRow() }
        .sheet(item: $offering) { found in
            TVSettingsOfferView(offer: found)
        }
        .sheet(isPresented: $moving) { TVHubMoveView() }   // Round 43 I4
    }

    @ViewBuilder
    private func countPlaysSection(_ settings: TVSettingsModel) -> some View {
        let row = settings.countPlaysRow
        Section {
            // tvOS shows a switch's state as "On" / "Off" text beside it (never shape alone).
            Toggle("Count plays", isOn: Binding(get: { row.isOn }, set: { settings.countPlays = $0 }))
                .disabled(!row.isEnabled)
                .accessibilityIdentifier("tv-settings-count-plays")
        } footer: {
            if let line = row.line, let symbol = row.symbol {
                Label(line, systemImage: symbol)
                    .accessibilityIdentifier("tv-settings-count-plays-line")
            }
        }
    }

    @ViewBuilder
    private func yourSettingsSection(_ settings: TVSettingsModel) -> some View {
        let row = settings.copyRow
        Section {
            if row.canCopy, let found = row.offer {
                Button { offering = found } label: {
                    TVSettingsRow(title: "Your settings", value: row.title)
                }
                .accessibilityIdentifier("tv-settings-copy")
            } else {
                TVSettingsRow(title: "Your settings", value: row.title)
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
            }
        } footer: {
            if settings.copied {
                Label(TVCopy.copied, systemImage: "checkmark.circle")
            } else if let line = row.line {
                Label(line, systemImage: "info.circle")
                    .accessibilityIdentifier("tv-settings-copy-line")
            }
        }
    }

    /// "Navidrome" or "Aurral library": the one place the service is named (plan §5.10).
    private var accountTitle: String {
        model.session?.source == .aurral ? "Aurral library" : "Navidrome"
    }

    /// "Signed in as jordan · music.example" (plan §5.10's row).
    private var signedInLine: String {
        guard let session = model.session else { return "" }
        let host = session.endpoint.bases.first?.host(percentEncoded: false) ?? ""
        return "Signed in as \(session.credentials.username) · \(host)"
    }

    /// Round 33 A1 (D518): Settings › Aurral's value, as the phone's Accounts row: "Off", "Sign in again", or
    /// "jordan · 3.0.1" (text, never a shape alone).
    private var aurralValue: String {
        let aurral = model.aurral
        switch aurral.state {
        case .signedOut: return "Off"
        case .needsSignIn: return "Sign in again"
        case .signedIn: return TVDiscoverCopy.signedInValue(username: aurral.username ?? "", version: aurral.version)
        }
    }

    /// "Finds: Finds" when a Finds library is chosen.
    private var librariesValue: String {
        guard let roles = model.settings.libraries?.roles else { return "" }
        guard let finds = roles.findsLibrary else { return roles.libraryCount.map { $0 > 1 ? "Finds not chosen" : "" } ?? "" }
        let name = roles.libraries?.first { $0.id == finds }?.name ?? ""
        return name.isEmpty ? "Finds chosen" : "Finds: \(name)"
    }

    /// "Magpie 0.0.1 (1)".
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "Magpie \(short) (\(build))"
    }
}

/// Round 32 T4: one Settings row: its name, and its value as text (state is never shape alone).
struct TVSettingsRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
    }
}

extension TVSnapshotOffer: @retroactive Identifiable {
    public var id: Date { at }
}
