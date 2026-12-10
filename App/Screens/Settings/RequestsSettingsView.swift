import DesignSystem
import LidarrKit
import Requests
import SwiftUI

/// Settings › Accounts & Servers › Lidarr (round 13 item 14; was Settings › New music, R20, and before that
/// Requests): the address and API key (Connect Lidarr), the T2 "Allow This Address" step, the G1 switch, Magpie's
/// set-up and the change log, the main root folder, Finds set-up, the stuck-copy limit, Add with my defaults (R18/R20)
/// and the link to Downloads in Lidarr (Y4, no longer a top-level row). Offline (Task 14) every Lidarr action is
/// disabled, under "You're offline". Aurral moved to its own page (Accounts & Servers › Aurral).
struct RequestsSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showsConnect = false
    @State private var provisioning = false
    @State private var provisionMessage: String?
    @State private var asksLidarrConsent = false
    @State private var stuckCopyLimit = StallLimit.standard

    /// Only Soulseek copies are given up on (R17); the footer says so without naming the service (§5).
    static let stuckCopyFooter = "Copies shared by other listeners can stop coming. When one hasn't moved for this long, Magpie drops it and finds another."

    /// Round 34 L1 (D541, D542): the row to bring into view (the set-up steps), from this page or the Finds page.
    @State private var scrollTarget: LidarrPageFocus.Target?

    var body: some View {
        ScrollViewReader { proxy in   // Round 34 L1: the hook for D541/D542's "go to" rows
        Form {
            if model.isOffline {
                Section { OfflineNotice() }   // just above the Lidarr sections it disables
            }
            if model.lidarrStepsAside {   // Round 29 E4 (D391): Lidarr's page steps aside in Aurral only
                StepsAsideNotice(service: .lidarr)
            } else {
                Group { lidarrSections }.disabled(model.isOffline)
            }
            if model.lidarrInUse {   // Round 29 E4 (D391): was `lidarr != nil`
                NewMusicDefaultsSection()   // R18 + R20
                ForEach(Self.pageLinks, id: \.self) { page in
                    Section { pageLink(page) }
                }
            }
        }
        .onChange(of: scrollTarget) { _, target in
            guard let target else { return }
            withAnimation { proxy.scrollTo(target, anchor: .center) }
            scrollTarget = nil
        }
        .onAppear {   // the Finds page's "Go to Settings › Lidarr" (D542)
            guard let target = LidarrPageFocus.shared.target else { return }
            LidarrPageFocus.shared.target = nil
            scrollTarget = target
        }
        }
        .navigationTitle(SettingsCopy.lidarr)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsConnect) { ConnectLidarrView() }
        .alert(LidarrConnectCopy.plainHTTPTitle, isPresented: $asksLidarrConsent) {
            Button(LidarrConnectCopy.plainHTTPConfirm, role: .destructive) {
                model.allowLidarrAddress()
                Task { _ = await model.lidarrAudit() }
            }
            .accessibilityIdentifier("settings-lidarr-allow-confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(LidarrConnectCopy.plainHTTPMessage + "\n\n" + (model.lidarr.map { $0.base.host ?? $0.base.absoluteString } ?? ""))
        }
    }

    /// The pages this one opens while Lidarr is connected. Round 24 (D216): slskd left for its own row under Accounts &
    /// Servers.
    static let pageLinks: [SettingsPage] = [.lidarrDownloads]

    @ViewBuilder private func pageLink(_ page: SettingsPage) -> some View {
        if page == .lidarrDownloads {   // Y4: was a top-level row while Lidarr is connected
            NavigationLink(value: SettingsPage.lidarrDownloads) {
                LabeledContent(LidarrDownloadsCopy.title, value: model.lidarrDownloadsAttention.map { LidarrDownloadsCopy.attention($0).text } ?? "")
            }
            .accessibilityIdentifier("settings-lidarr-downloads")
        }
    }

    @ViewBuilder private var lidarrSections: some View {
        if model.lidarr == nil {
            Section {
                Button("Connect Lidarr") { showsConnect = true }
                    .accessibilityIdentifier("settings-connect-lidarr")
            } header: {
                Text("Lidarr")
            } footer: {
                Text("Lidarr finds music you don't have yet.")
            }
        } else {
            Section {
                Button {
                    showsConnect = true
                } label: {
                    LabeledContent("Lidarr") {
                        AddressValue(value: summary, base: model.lidarr?.base)
                    }
                    .accessibilityElement(children: .combine)
                }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("settings-lidarr")
                // Round 34 L1 (D540): Lidarr not read here: why, and the fix (the address has its own section below;
                // offline has its notice above; still reading is said by the rows themselves, fix round 1 M4).
                if let reach = model.lidarrReach, ![.read, .needsAllow, .offline, .reading].contains(reach) {
                    LidarrReachNotice(reach: reach)
                }
                rootPicker
                LabeledContent("Speed", value: model.speedTier.title)
                    .accessibilityIdentifier("settings-speed")
                NavigationLink(value: SettingsPage.findsSetup) {   // a page Finish setting up can open directly
                    LabeledContent("Finds") { findsValue }
                }
                .accessibilityIdentifier("settings-finds")
            } header: {
                Text("Lidarr")
            } footer: {
                Text(model.speedTier == .patient
                     ? "Patient: plain Lidarr can take a few hours, so Try becomes \u{201C}Ask for it\u{201D}."
                     : "Standard: Tubifarry found, so most songs arrive in a few minutes.")
            }
            if model.lidarrAwaitingConsent {   // T2 fix round 2: nothing goes to Lidarr until allowed
                Section {
                    Button {
                        asksLidarrConsent = true
                    } label: {
                        Label(LidarrConnectCopy.allowAddress, systemImage: "lock.open")
                    }
                    .accessibilityIdentifier("settings-lidarr-allow")
                } footer: {
                    Text(LidarrConnectCopy.needsConsent)
                }
            }
            Section {
                Toggle("Allow Magpie to change your library", isOn: Binding(
                    get: { model.changesAllowed },
                    set: { on in Task { await model.setChangesAllowed(on) } }))
                    .accessibilityIdentifier("settings-allow-changes")
                    .id(LidarrPageFocus.Target.allowChanges)   // Round 34 L1 (D541)
            } footer: {
                Text("Turn on to bring songs home. Every change is logged.")
            }
            LidarrMonitoringToggle()   // Round 24 (Q10, D237): what Lidarr monitors for the owner's artists
            MissingAlbumsSection()   // Round 27 R (D290–D292): search for missing albums; clear all and search again
            Section {   // R17 (R20's words)
                Picker(RequestCopy.stuckCopySetting, selection: Binding(
                    get: { stuckCopyLimit },
                    set: { stuckCopyLimit = $0; model.setStallLimit($0) })) {
                    ForEach(StallLimit.allCases) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier("settings-stuck-copy")
                .onAppear { stuckCopyLimit = model.stallLimit }
            } footer: {
                Text(Self.stuckCopyFooter)
            }
            Section {
                Button {
                    Task { await provision() }
                } label: {
                    HStack {
                        Text("Set up Magpie in Lidarr")
                        Spacer()
                        if provisioning {
                            ProgressView()
                        } else if model.lidarrSetup?.isProvisioned == true {
                            Image(systemName: "checkmark.circle").accessibilityLabel("Done")
                        }
                    }
                }
                .disabled(!model.changesAllowed || provisioning)
                .accessibilityIdentifier("settings-provision")
                .id(LidarrPageFocus.Target.setUp)   // Round 34 L1 (D542)
                if !model.changesAllowed {   // Round 34 L1 (D541): why it's greyed, beside it, and a way to the switch
                    Button {
                        scrollTarget = .allowChanges
                    } label: {
                        Label(LidarrPageCopy.provisionNeedsAllow, systemImage: "arrow.up.circle")
                    }
                    .accessibilityIdentifier("settings-provision-needs-allow")
                }
                if let provisionMessage {
                    Text(provisionMessage).font(.footnote).accessibilityIdentifier("settings-provision-message")
                }
                NavigationLink("Lidarr change log") { ChangeLogView() }
                    .accessibilityIdentifier("settings-change-log")
            } footer: {
                Text(model.changesAllowed
                     ? "Adds Magpie's profiles (Magpie Fast Start, Magpie Finds…) and the magpie tag if they're missing. Nothing you already have is changed."
                     : "Turn on \u{201C}Allow Magpie to change your library\u{201D} first.")
            }
        }
    }

    private var summary: String { LidarrSummary.status(model.lidarrStatus) }

    private var findsSummary: String { model.findsStatus.summary }

    /// Round 34 L1 (D540): while Lidarr hasn't been read here and Finds isn't on, the row says why (text and symbol).
    @ViewBuilder private var findsValue: some View {
        // Fix round 1 (M4): not while it's only reading (the Finds page's folder list says so).
        if let reach = model.lidarrReach, ![.read, .reading].contains(reach), model.findsStatus != .on {
            Label(LidarrReachCopy.short(reach), systemImage: LidarrReachCopy.symbol(reach))
        } else {
            Text(findsSummary)
        }
    }

    /// Round 35 L2 (D555, D557): what the row shows is `AppModel.newMusicRootRow` (the confirmed Finds folder is never
    /// also where new music goes, G2).
    @ViewBuilder private var rootPicker: some View {
        switch model.newMusicRootRow {
        case .choose(let roots, let chosen):
            Picker("New music goes to", selection: Binding(
                get: { model.lidarrSetup?.rootFolderPath ?? "" },
                set: { if !$0.isEmpty { model.chooseRoot($0) } })) {
                if chosen == nil { Text("Choose…").tag("") }
                ForEach(roots, id: \.self) { Text(model.newMusicRootLabel($0)).tag($0) }   // fix round 1 (M2): marked
            }
            .accessibilityIdentifier("settings-root")
        case .use(let root):   // fix round 1 (D555): the one root left, one deliberate tap
            Button { model.chooseRoot(root) } label: {
                LabeledContent("New music goes to") {
                    Label(NewMusicRootCopy.use(model.newMusicRootLabel(root)), systemImage: "folder.badge.plus")
                }
            }
            .accessibilityIdentifier("settings-root-use")
        case .chosen(let root):
            LabeledContent("New music goes to", value: root)
        case .unread(let reach):   // Round 34 L1 (D540): not read here, and why
            LabeledContent("New music goes to") {
                Label(LidarrReachCopy.short(reach), systemImage: LidarrReachCopy.symbol(reach))
            }
            .accessibilityIdentifier("settings-root-unread")
        case .noRoot:   // read, and Lidarr has none: what to do (D540)
            LabeledContent("New music goes to") {
                Label(LidarrPageCopy.noRoot, systemImage: "folder.badge.questionmark")
            }
            .accessibilityIdentifier("settings-root-none")
        case .onlyFinds:   // Round 35 L2 (D557): read, and its only folder is the Finds folder
            LabeledContent("New music goes to") {
                Label(LidarrPageCopy.onlyFinds, systemImage: "folder.badge.questionmark")
            }
            .accessibilityIdentifier("settings-root-none")
        case nil:
            EmptyView()
        }
    }

    private func provision() async {
        provisioning = true
        defer { provisioning = false }
        do {
            let result = try await model.provisionLidarr()
            provisionMessage = result.created.isEmpty
                ? "Already set up. Nothing needed changing."
                : "Added " + result.created.joined(separator: ", ") + "."
        } catch {
            provisionMessage = Self.provisionError(error)
        }
    }

    nonisolated static func provisionError(_ error: Error) -> String {
        switch error {
        case WriteGateError.disabled: "Turn on \u{201C}Allow Magpie to change your library\u{201D} first."
        case ProvisionError.conflict(let name):
            "Lidarr already has a profile called \u{201C}\(name)\u{201D} set up differently. Magpie won't change it; rename it in Lidarr, then try again."
        case ProvisionError.schemaMissing(let what): "This Lidarr doesn't offer \(what), which Magpie needs."
        case LidarrError.unauthorized: LidarrConnectCopy.badKey
        default: "Couldn't reach Lidarr. Try again in a moment."
        }
    }
}

/// G1: everything Magpie asked Lidarr to change, newest first. The owner's undo map.
struct ChangeLogView: View {
    @Environment(AppModel.self) private var model
    @State private var entries: [ChangeLogEntry]?
    @State private var undoMessage: String?
    /// Artists whose finished singles switch can be undone (the journal's, not the capped log's).
    @State private var undoable: Set<Int> = []
    /// Re-review m3: artists whose switch journal was lost: their newest line offers "Put back".
    @State private var lost: Set<Int> = []
    @State private var scope: String?

    /// The artist of a singles-switch note (`LidarrWriteGate.singlesNote`).
    static func singlesArtist(_ entry: ChangeLogEntry) -> Int? {
        guard entry.method == "NOTE", entry.bodySummary.hasPrefix("singles switch: artist ") else { return nil }
        return entry.bodySummary.dropFirst("singles switch: artist ".count).split(separator: " ").first.flatMap { Int($0) }
    }

    /// Re-review m3: what a singles-switch line saved ("singles switch: artist N metadataProfileId P monitorNewItems V").
    static func singlesSaved(_ entry: ChangeLogEntry) -> (artistId: Int, profileId: Int, follow: String, instance: String?)? {
        guard let artist = singlesArtist(entry) else { return nil }
        let words = entry.bodySummary.split(separator: " ").map(String.init)
        func after(_ key: String) -> String? { words.firstIndex(of: key).flatMap { $0 + 1 < words.count ? words[$0 + 1] : nil } }
        guard let profile = after("metadataProfileId").flatMap(Int.init), let follow = after("monitorNewItems"), follow != "-" else {
            return nil
        }
        return (artist, profile, follow, after("instance"))
    }

    var body: some View {
        List {
            if let entries {
                if entries.isEmpty {
                    ContentUnavailableView("No changes yet", systemImage: "list.bullet.rectangle",
                                           description: Text("Every change Magpie makes in Lidarr is listed here."))
                        .accessibilityIdentifier("change-log-empty")
                }
                ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                    // Review I3: Undo only on the newest switch line of an artist whose switch can be undone.
                    // Re-review 2 N1: only this Lidarr's lines get actions.
                    let artist = ChangeLogView.singlesSaved(entry).flatMap { $0.instance == scope ? $0.artistId : nil }
                    let newest = artist.map { a in !entries.prefix(index).contains { ChangeLogView.singlesArtist($0) == a } } ?? false
                    ChangeLogRow(entry: entry, showsUndo: newest && artist.map(undoable.contains) == true,
                                 showsPutBack: newest && artist.map(lost.contains) == true) { artistId in
                        undoMessage = await model.undoSingles(artistId: artistId)
                        await reload()
                    } putBack: {
                        undoMessage = await model.restoreSinglesFromNote(entry)
                        await reload()
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .alert(undoMessage ?? "", isPresented: Binding(get: { undoMessage != nil }, set: { if !$0 { undoMessage = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .navigationTitle("Lidarr change log")
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func reload() async {
        entries = await model.changeLog()
        undoable = await model.undoableSinglesSwitches()
        lost = await model.singlesPutBackArtists(entries ?? [])
        scope = model.lidarrScope
    }
}

/// One change-log line; a singles switch's saved line offers its undo (round 15 C3, D146: the profile back).
private struct ChangeLogRow: View {
    let entry: ChangeLogEntry
    let showsUndo: Bool
    var showsPutBack = false
    let undo: (Int) async -> Void
    var putBack: () async -> Void = {}

    var body: some View {
        let answered = entry.status.map { "answered \($0)" } ?? "no answer"
        let when = entry.date.formatted(date: .abbreviated, time: .standard)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(entry.method).font(.caption.monospaced().weight(.semibold))
                Text(entry.path).font(.caption.monospaced()).lineLimit(2)
            }
            Text("\(when) \u{00B7} \(answered)").font(.caption2).foregroundStyle(.secondary)
            if !entry.bodySummary.isEmpty {
                Text(entry.bodySummary).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(4)
            }
            if showsUndo, let artistId = ChangeLogView.singlesArtist(entry) {
                Button(LibraryFindsCopy.undo) { Task { await undo(artistId) } }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("change-log-undo-singles")
            }
            if showsPutBack {
                Button(LibraryFindsCopy.putBack) { Task { await putBack() } }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("change-log-put-back-singles")
            }
        }
    }
}
