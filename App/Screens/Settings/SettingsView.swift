import SwiftUI

/// A Settings page: the top-level rows, and the pages entry points elsewhere open directly (T21b).
enum SettingsPage: Hashable {
    /// Round 13 item 14, Accounts & Servers: Navidrome (was Account & Server), Lidarr (was New music), Aurral (was
    /// New music âº Aurral), ListenBrainz (was Scrobbling).
    case account, lidarr, aurral, listenBrainz
    case playback, downloads, homeAndLibrary, appearance, about
    /// Y4 (round 12 item 6): Downloads in Lidarr. Round 13: opened from the Lidarr page, no longer a top-level row.
    case lidarrDownloads
    /// Lidarr âº Finds.
    case findsSetup
    /// Round 36 F1 (D560): Home's "Finish setting up" › Review: every step left on this device, each done in place.
    case setUpChecklist
    /// Round 23 (D192): the optional slskd connection, Soulseek (slskd). Round 24 (D216): its own row, the fifth under
    /// Accounts & Servers (it was a page of Lidarr's).
    case slskd
    /// Round 41 A2 (D605): the optional AudioMuse-AI connection, the sixth under Accounts & Servers.
    case audioMuse
    /// Round 13 (Z3): Settings âº CarPlay, the third tab and the car's Home. A top-level row since Z1's Accounts &
    /// Servers rework made room (it first opened from Home & Library).
    case carPlay
    /// Round 43 I3 (D668): Accounts & Servers › Magpie server, the first row in Magpie server mode (never in the
    /// direct list, `accountsAndServers`).
    case magpieServer

    /// Round 13 item 14: the Accounts & Servers section, near the top, in this order. Round 24 (D216): slskd fifth.
    static let accountsAndServers: [SettingsPage] = [.account, .lidarr, .aurral, .listenBrainz, .slskd, .audioMuse]
    /// The pages under it, on this device.
    static var preferences: [SettingsPage] { preferences(on: DeviceCopy.current) }

    /// Round 32 I2 (owner, 2026-12-06: "without the carplay features"; PD7, D452): an iPad never connects to a car, so
    /// it has no CarPlay row.
    static func preferences(on device: DeviceCopy.Device) -> [SettingsPage] {
        let all: [SettingsPage] = [.playback, .downloads, .homeAndLibrary, .carPlay, .appearance, .about]
        return device == .pad ? all.filter { $0 != .carPlay } : all
    }

    /// The top level, in order, on this device.
    static var topLevel: [SettingsPage] { topLevel(on: DeviceCopy.current) }

    static func topLevel(on device: DeviceCopy.Device) -> [SettingsPage] { accountsAndServers + preferences(on: device) }

    /// Home's "Finish setting up" › Review. Round 36 F1 (D560): always the checklist of the steps left on this device
    /// (it was the Lidarr page, or Finds set-up on top of it, where the steps left were further down and unnamed).
    static func finishSettingUp(_ availability: TryAvailability) -> [SettingsPage] { [.setUpChecklist] }
}

/// Settings (replaces the Library account menu): one short list of pages that fits one screen at the default text
/// size (T21b), each row with its one-line summary. Round 13 item 14: "Accounts & Servers" first, one row per service
/// (named, as the owner's plan names them), each opening that service's page with all of its settings; then the
/// preferences, whose row titles name no service (Â§5).
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var path: [SettingsPage]
    /// Round 43 I3 (§4.9): the Move sheet hangs here, not on its row (the row goes once moved).
    @State private var showsMove = false

    /// `opening`: pages to show on top of the list, for entry points about one of them.
    init(opening pages: [SettingsPage] = []) {
        _path = State(initialValue: pages)
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                OfflineModeSection()   // Round 28 O1 (D323): first, above Accounts & Servers
                Section {
                    // Round 43 I3 (D668): Magpie server first, then the services it has set up (seven rows at most).
                    ForEach(HubSettings.rows(hub: model.hubMode), id: \.self, content: link)
                } header: {
                    Text(SettingsCopy.accountsAndServers)
                        .accessibilityIdentifier("settings-accounts-header")
                }
                if HubSettings.offersMove(hub: model.hubMode, signedInDirectly: model.session != nil) {   // §4.9
                    Section { HubMoveRow { showsMove = true } }
                }
                Section {
                    ForEach(SettingsPage.preferences, id: \.self, content: link)
                }
                YourSettingsSection()   // Round 32 C1 (D432, D433): Settings › Your settings
            }
            .listSectionSpacing(.compact)
            .environment(\.defaultMinListRowHeight, 44)   // one-line service rows stay 44 pt (D15), not the default 52
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("settings-done")
                }
            }
            .navigationDestination(for: SettingsPage.self) { destination($0) }
            // Round 43 I3: back in direct mode (Sign in directly instead), the Magpie server page has nothing to show.
            .onChange(of: model.hubMode == nil) { _, direct in if direct { path.removeAll { $0 == .magpieServer } } }
            .sheet(isPresented: $showsMove) {
                HubMoveSheet {
                    showsMove = false
                    if model.hubPendingMove != nil { Task { await model.stayAsIAm() } }   // "Stay as I am" by closing
                }
            }
            .task(id: model.lidarr) { if model.lidarr != nil, !model.isOffline { _ = await model.lidarrAudit() } }
            .task(id: model.slskd) { await model.refreshSlskdState() }   // R24 (D216): the row says whether slskd answers
        }
        // R24 fix round 1 M6: the slskd notification tapped while Settings is open opens the page here (on the stack, not
        // its root list, which disappears when a page is pushed).
        .onAppear { model.slskdKeep.settingsShown += 1 }
        .onDisappear { model.slskdKeep.settingsShown -= 1 }
        .onChange(of: model.slskdKeep.opensPage, initial: true) { _, opens in
            guard opens, SlskdPageRoute.route(settingsShown: model.slskdKeep.settingsShown) == .navigate else { return }
            model.slskdKeep.opensPage = false
            path = [.slskd]
        }
        .tallSheet()   // Round 32 I3 (D496): page-sized in a regular-width window, wherever Settings opens from
    }

    private func link(_ page: SettingsPage) -> some View {
        NavigationLink(value: page) { row(page) }
            // Two-line rows 50 pt, one-line rows 44 pt (D15), so the whole list fits 375 Ã 667 with room for one more
            // two-line row.
            .listRowInsets(.vertical, 3)
            .accessibilityIdentifier(Self.identifier(page))
    }

    @ViewBuilder private func row(_ page: SettingsPage) -> some View {
        if let hub = model.hubMode, let kind = HubSettings.kind(of: page) {
            // Round 43 I3 (D669): in Magpie server mode a service's row says its state, not a sign-in.
            SettingsServiceRow(title: HubSettings.name(kind), symbol: Self.symbol(page),
                               summary: HubSettings.summary(HubSettings.state(kind, hub)))
        } else {
            directRow(page)
        }
    }

    private static func symbol(_ page: SettingsPage) -> String {
        switch page {
        case .account: "server.rack"
        case .lidarr: "tray.and.arrow.down"
        case .aurral: "sparkles"
        case .listenBrainz: "chart.bar"
        case .slskd: "point.3.connected.trianglepath.dotted"
        case .audioMuse: AudioMuseCopy.symbol
        default: "circle"
        }
    }

    @ViewBuilder private func directRow(_ page: SettingsPage) -> some View {
        switch page {
        case .magpieServer:   // Round 43 I3 (D668): "Signed in as jordan"
            SettingsServiceRow(title: HubCopy.rowTitle, symbol: HubCopy.symbol,
                               summary: SettingsSummary(model.hubMode.map { HubCopy.signedInAs($0.username) } ?? ""))
        case .account:
            // Round 29 E1 (D378): in Aurral only, Navidrome isn't the library: "Not in use" or "Not connected".
            SettingsServiceRow(title: SettingsCopy.navidrome, symbol: "server.rack",
                               summary: model.isAurralOnly
                                   ? SettingsSummary(model.librarySource.navidromeBeside == nil ? "Not connected" : "Not in use")
                                   : SettingsSummaries.account(model))
        case .lidarr:
            SettingsServiceRow(title: SettingsCopy.lidarr, symbol: "tray.and.arrow.down", summary: SettingsSummaries.requests(model))
        case .aurral:
            SettingsServiceRow(title: SettingsCopy.aurral, symbol: "sparkles", summary: SettingsSummary(AurralCopy.summary(model)))
        case .listenBrainz:
            SettingsServiceRow(title: SettingsCopy.listenBrainz, symbol: "chart.bar", summary: SettingsSummaries.listenBrainz(model))
        case .slskd:   // Round 24 (D216)
            SettingsServiceRow(title: SlskdCopy.title, symbol: "point.3.connected.trianglepath.dotted", summary: SlskdCopy.rowSummary(model))
        case .audioMuse:   // Round 41 A2 (D605)
            SettingsServiceRow(title: AudioMuseCopy.title, symbol: AudioMuseCopy.symbol, summary: AudioMuseCopy.rowSummary(model))
        case .playback:
            SettingsRow(title: "Playback", symbol: "play.circle",
                        summary: SettingsSummary(PlaybackSettingsView.summary(model.preferences.playback)))
        case .downloads:
            SettingsRow(title: "Downloads & Storage", symbol: "arrow.down.circle",
                        summary: SettingsSummary(DownloadsSettingsView.summary(model.preferences.downloads)))
        case .homeAndLibrary:
            SettingsRow(title: "Home & Library", symbol: "square.grid.2x2",
                        summary: SettingsSummary(HomeAndLibraryView.summary(model)))
        case .carPlay:
            SettingsRow(title: "CarPlay", symbol: "car", summary: SettingsSummary(
                CarPlaySettingsView.summary(model.preferences.carPlay, discoverSetUp: model.aurralSetUp)))
        case .appearance:
            SettingsRow(title: "Appearance", symbol: "paintpalette", summary: SettingsSummary(SettingsSummaries.appearance(model.theme)))
        case .about:
            SettingsRow(title: "About", symbol: "info.circle", summary: SettingsSummary(AboutView.summary))
        case .lidarrDownloads, .findsSetup, .setUpChecklist:
            EmptyView()   // not top-level rows
        }
    }

    @ViewBuilder private func destination(_ page: SettingsPage) -> some View {
        switch page {
        case .account: AccountSettingsView(dismissSettings: { dismiss() })
        case .lidarr: RequestsSettingsView()
        case .aurral: AurralSettingsView()
        case .listenBrainz: ScrobblingSettingsView()
        case .playback: PlaybackSettingsView()
        case .downloads: DownloadsSettingsView()
        case .homeAndLibrary: HomeAndLibraryView()
        case .carPlay: CarPlaySettingsView()
        case .appearance: AppearanceView()
        case .lidarrDownloads: LidarrDownloadsView()
        case .about: AboutView()
        case .findsSetup: FindsSetupView()
        case .setUpChecklist: FinishSettingUpView(dismissSettings: { dismiss() })   // Round 36 F1 (D560)
        case .slskd: SlskdSettingsView()
        case .audioMuse: AudioMuseSettingsView()
        case .magpieServer: MagpieServerSettingsView(dismissSettings: { dismiss() })   // Round 43 I3
        }
    }

    /// The rows that were already there keep their identifiers (UI tests use them).
    static func identifier(_ page: SettingsPage) -> String {
        switch page {
        case .account: "settings-account"
        case .lidarr: "settings-lidarr-account"
        case .aurral: "settings-aurral"
        case .listenBrainz: "settings-listenbrainz"
        case .playback: "settings-playback"
        case .downloads: "settings-downloads"
        case .homeAndLibrary: "settings-home-library"
        case .carPlay: "settings-carplay"
        case .appearance: "settings-appearance"
        case .lidarrDownloads: "settings-lidarr-downloads"
        case .about: "settings-about"
        case .findsSetup: "settings-finds"
        case .setUpChecklist: "settings-finish-setting-up"
        case .slskd: "settings-slskd"
        case .audioMuse: "settings-audiomuse"
        case .magpieServer: "settings-magpie-server"
        }
    }
}

/// Round 13 item 14: the Accounts & Servers words. The rows name their service (the owner's plan names them).
enum SettingsCopy {
    static let accountsAndServers = "Accounts & Servers"
    static let navidrome = "Navidrome"
    static let lidarr = "Lidarr"
    static let aurral = "Aurral"
    static let listenBrainz = "ListenBrainz"
}
