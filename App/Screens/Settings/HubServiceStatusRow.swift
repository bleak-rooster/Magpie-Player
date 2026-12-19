import DesignSystem
import HubKit
import SwiftUI

/// Round 43 I3 (owner, 2026-12-18; plan §5 I3, §6; D668–D671): what Settings decides in Magpie server mode, as plain
/// functions so a test can pin it. In Magpie server mode the sign-ins for the services live on the web (D-P12), so a
/// service page shows a state line (text plus its symbol) instead of its sign-in form.
enum HubSettings {
    /// The service a Settings page is about (nil for the pages that are no service).
    static func kind(of page: SettingsPage) -> HubServiceKind? {
        switch page {
        case .account: .navidrome
        case .lidarr: .lidarr
        case .aurral: .aurral
        case .listenBrainz: .listenbrainz
        case .slskd: .slskd
        case .audioMuse: .audiomuse
        default: nil
        }
    }

    /// The service's name where a settings screen must name it.
    static func name(_ kind: HubServiceKind) -> String {
        switch kind {
        case .navidrome: SettingsCopy.navidrome
        case .lidarr: SettingsCopy.lidarr
        case .aurral: SettingsCopy.aurral
        case .listenbrainz: SettingsCopy.listenBrainz
        case .slskd: SlskdCopy.title
        case .audiomuse: AudioMuseCopy.title
        }
    }

    static func state(_ kind: HubServiceKind, _ hub: HubMode) -> HubServiceState { hub.services[kind] ?? .notSetUp }

    /// Accounts & Servers, top to bottom. Direct: the six services as ever. Magpie server mode: **Magpie server** first,
    /// then each service the server has set up (seven rows at most, D216/D607).
    static func rows(hub: HubMode?) -> [SettingsPage] {
        guard let hub else { return SettingsPage.accountsAndServers }
        return [.magpieServer] + SettingsPage.accountsAndServers.filter { page in
            guard let kind = kind(of: page) else { return true }
            return state(kind, hub) != .notSetUp
        }
    }

    /// "Not set up on your Magpie server: AudioMuse-AI, Soulseek (slskd)." (nil when every service is set up).
    static func notSetUpLine(_ hub: HubMode) -> String? {
        let names = HubServiceKind.allCases.filter { state($0, hub) == .notSetUp }.map(name)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return HubCopy.notSetUp(names)
    }

    /// The sign-in forms, Disconnect and the editors belong to direct mode; the web edits the server's.
    static func showsSignInForm(hub: HubMode?) -> Bool { hub == nil }

    /// A state the owner can fix on the server's own page: "Open Magpie server" goes with it.
    static func offersOpenServer(_ state: HubServiceState) -> Bool { state == .needsSignIn || state == .signInRefused }

    /// What a service's page says (text and symbol): the §6 line, or the not-set-up line for that one service.
    static func line(_ state: HubServiceState, kind: HubServiceKind) -> (text: String, symbol: String) {
        HubCopy.state(state) ?? (text: HubCopy.notSetUp([name(kind)]) ?? "", symbol: "minus.circle")
    }

    /// The top-level row's value: short, so the one-line row never truncates (text plus its symbol, D3). Not in the plan's
    /// words (the full §6 line is on the page); D669.
    static func summary(_ state: HubServiceState) -> SettingsSummary {
        switch state {
        case .ready: SettingsSummary("Ready", symbol: "checkmark.circle")
        case .needsSignIn: SettingsSummary("Needs sign-in", symbol: "person.crop.circle.badge.exclamationmark")
        case .signInRefused: SettingsSummary("Sign-in refused", symbol: "exclamationmark.triangle")
        case .notPermitted: SettingsSummary("Not turned on", symbol: "lock")
        case .notSetUp: SettingsSummary("Not set up")
        }
    }

    /// "Move to a Magpie server" is for a device signed in directly (§4.9).
    static func offersMove(hub: HubMode?, signedInDirectly: Bool) -> Bool { hub == nil && signedInDirectly }

    /// "Sign in directly instead" and "Forget earlier sign-ins" (and the line above them) need the earlier sign-ins.
    static func offersBackRows(hub: HubMode?, hasEarlierSignIns: Bool) -> Bool { hub != nil && hasEarlierSignIns }

    /// Finish setting up never asks for a sign-in the Magpie server holds (nor for one it can't hold).
    static func finishSettingUpAsksForSignIn(hub: HubMode?) -> Bool { hub == nil }
}

/// Round 43 I3 (§6): a service page's state line, with **Open Magpie server** where the owner can fix it there (44 pt,
/// VoiceOver says what it opens). Sections of their own, at the top of the page.
struct HubServiceStatusRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let kind: HubServiceKind

    var body: some View {
        if let hub = model.hubMode {
            let state = HubSettings.state(kind, hub)
            let line = HubSettings.line(state, kind: kind)
            Section {
                Label(line.text, systemImage: line.symbol)
                    .accessibilityIdentifier("hub-state-\(kind.rawValue)")
                if HubSettings.offersOpenServer(state), let page = model.hubAccountPage {
                    Button { openURL(page) } label: {
                        Label(HubCopy.openServer, systemImage: "safari")
                            .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityHint("Opens your Magpie server in Safari")
                    .accessibilityIdentifier("hub-open-server-\(kind.rawValue)")
                }
            } header: {
                Text(HubSettings.name(kind))
            } footer: {
                Text(HubCopy.keepsSignIns)
            }
        }
    }
}
