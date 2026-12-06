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

    var body: some View {
        let settings = model.settings
        NavigationStack {
            List {
                if settings.signInRefused {
                    Section { TVSignInAgainView() }
                }
                Section {
                    NavigationLink { TVAccountScreen() } label: {
                        TVSettingsRow(title: accountTitle, value: signedInLine)
                    }
                    .accessibilityIdentifier("tv-settings-account")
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
    }

    @ViewBuilder
    private func countPlaysSection(_ settings: TVSettingsModel) -> some View {
        let row = settings.countPlaysRow
        Section {
            Toggle(isOn: Binding(get: { row.isOn }, set: { settings.countPlays = $0 })) {
                TVSettingsRow(title: "Count plays", value: row.value)
            }
            .disabled(!row.isEnabled)
            .accessibilityIdentifier("tv-settings-count-plays")
            .accessibilityValue(row.value)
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
