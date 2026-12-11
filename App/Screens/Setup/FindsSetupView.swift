import LidarrKit
import NavidromeKit
import SwiftUI

/// Settings › Finds (Task 6.1): "Use a Finds folder" (off by default), the owner confirms which Lidarr root
/// folder is the Finds folder (G2, never guessed from a name), picks the Navidrome library that is the same
/// folder, and says how the paths match when they differ (B6). Nothing here writes to Lidarr (G5).
struct FindsSetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var pendingRoot: String?
    /// Round 35 L2 fix round 1 (I2): the pending root is where new music goes now (a swap).
    @State private var pendingReplacesMain = false
    @State private var rootError: String?
    @State private var libraries: [NavidromeLibrary]?
    @State private var librariesError: String?
    @State private var libraryError: String?
    @State private var mappingFor: NavidromeLibrary?
    @State private var lidarrPrefix = ""
    @State private var navidromePrefix = ""

    private var setup: FindsSetup? { model.findsSetup }
    /// Round 36 F1 (D560): opened from the checklist, whose steps are what's left: its button goes back there.
    var fromChecklist = false

    var body: some View {
        Form {
            // Round 34 L1 (D540): Lidarr not read on this device: why, and the fix, before anything that needs it.
            if let reach = model.lidarrReach, reach != .read {
                Section { LidarrReachNotice(reach: reach) }
            }
            Section {
                Toggle("Use a Finds folder", isOn: Binding(
                    get: { setup?.useFindsFolder ?? false }, set: { model.setUseFindsFolder($0) }))
                    .accessibilityIdentifier("finds-toggle")
                    .disabled(setup == nil)
            } footer: {
                Text("Finds are songs you're trying out. They live in a folder of their own, so you can keep them or let them go. "
                     + model.findsFooter)   // Round 34 L1 (D542): this device's steps, named
                    .accessibilityIdentifier("finds-status")
            }
            if !model.findsSetUpSteps.isEmpty {   // Round 34 L1 (D542): and a way to them
                Section {
                    Button {
                        if !fromChecklist {
                            LidarrPageFocus.shared.target = model.findsSetUpSteps.contains(.allowChanges) ? .allowChanges : .setUp
                        }
                        dismiss()   // back to the Lidarr page (Finds opens on top of it), or to the checklist
                    } label: {
                        Label(fromChecklist ? FindsCopy.backToChecklist : FindsCopy.goToSetUp, systemImage: "arrow.uturn.backward")
                    }
                    .accessibilityIdentifier("finds-go-set-up")
                }
            }
            if setup?.useFindsFolder == true {
                rootSection
                if setup?.findsRoot != nil { librarySection }
                if setup?.library != nil {   // R18's main library: round 13 moved it to Accounts & Servers › Navidrome
                    Section {
                        NavigationLink(value: SettingsPage.account) {
                            LabeledContent(NewMusicCopy.mainLibrary, value: setup?.mainLibrary.map { $0.name.isEmpty ? $0.path : $0.name } ?? "Choose\u{2026}")
                        }
                        .accessibilityIdentifier("finds-main-library-link")
                    } footer: {
                        Text(NewMusicCopy.mainLibraryFooter)
                    }
                }
                if mappingFor != nil { mappingSection }
                if model.findsNeedsRecycleBinWarning {
                    Section {
                        Label(FindsCopy.recycleBinOff, systemImage: "exclamationmark.triangle")
                            .accessibilityIdentifier("finds-recycle-warning")
                    }
                }
            }
        }
        .navigationTitle("Finds")
        .confirmationDialog(pendingRoot.map(FindsCopy.confirmTitle) ?? "", isPresented: Binding(
            get: { pendingRoot != nil }, set: { if !$0 { pendingRoot = nil } }), titleVisibility: .visible) {
            Button("Use for Finds") {
                if let root = pendingRoot { confirm(root) }
                pendingRoot = nil
            }
            .accessibilityIdentifier("finds-confirm")
            Button("Cancel", role: .cancel) { pendingRoot = nil }
        } message: {
            Text(pendingReplacesMain ? FindsCopy.confirmReplacesMain + "\n\n" + FindsCopy.confirmMessage : FindsCopy.confirmMessage)
        }
        .task(id: setup?.findsRoot) { if setup?.findsRoot != nil, libraries == nil { await loadLibraries() } }
    }

    // MARK: - Finds folder (Lidarr root)

    @ViewBuilder private var rootSection: some View {
        let roots = model.lidarrStatus?.roots.map(\.path) ?? []
        Section {
            if roots.isEmpty {   // Round 34 L1 (D540): what to do, or why the folders aren't known yet
                if model.lidarrReach == .read {
                    Label(FindsCopy.noRootFolder, systemImage: "folder.badge.questionmark").foregroundStyle(.secondary)
                        .accessibilityIdentifier("finds-no-root")
                } else {
                    Label(LidarrReachCopy.foldersWait, systemImage: "hourglass").foregroundStyle(.secondary)
                        .accessibilityIdentifier("finds-roots-wait")
                }
            }
            ForEach(roots, id: \.self) { root in
                let problem = model.findsRootProblem(root)
                let chosen = setup?.findsRoot == root
                // Round 35 L2 fix round 1 (I2): where new music goes now can still be chosen, as a swap the owner confirms.
                let swaps = model.findsRootCanReplaceMainRoot(root)
                Button {
                    rootError = nil
                    pendingReplacesMain = swaps
                    pendingRoot = root
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(root)
                            if let problem, !chosen {
                                Text(swaps ? FindsCopy.mainRootSwap : problem.message).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if chosen { Image(systemName: "checkmark").accessibilityLabel("Finds folder") }
                    }
                }
                .foregroundStyle(.primary)
                .disabled((problem != nil && !swaps) || chosen)
                .accessibilityIdentifier("finds-root-\(root)")
            }
            if let rootError { Text(rootError).font(.footnote) }
        } header: {
            Text("Finds folder")
        } footer: {
            Text("Choose the Lidarr root folder for finds. Magpie never picks it for you.")
        }
    }

    private func confirm(_ root: String) {
        do {
            try model.confirmFindsRoot(root, replacingMainRoot: pendingReplacesMain)
            mappingFor = nil
            libraryError = nil
        } catch {
            rootError = error.message
        }
    }

    // MARK: - Library (Navidrome)

    @ViewBuilder private var librarySection: some View {
        Section {
            if let libraries {
                ForEach(libraries) { library in
                    Button { choose(library, mapping: nil) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(library.name.isEmpty ? library.path : library.name)
                                Text(library.path).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if setup?.library?.id == library.id {
                                Image(systemName: "checkmark").accessibilityLabel("Finds library")
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("finds-library-\(library.id)")
                }
                if libraries.isEmpty { Text("No libraries found").foregroundStyle(.secondary) }
                // Round 36 F1 (D564): none at the Finds folder's path: missing in Navidrome, or another path. Say both.
                if model.findsLibraryMissing(in: libraries), let root = setup?.findsRoot {
                    Label(FindsCopy.libraryMissing(root), systemImage: "questionmark.folder")
                        .font(.footnote)
                        .accessibilityIdentifier("finds-library-missing")
                    Button(FinishSettingUpCopy.tryAgain) { Task { await loadLibraries() } }
                        .accessibilityIdentifier("finds-library-reload")
                }
            } else if let librariesError {
                Text(librariesError).font(.footnote)
                Button("Try again") { Task { await loadLibraries() } }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            if let libraryError { Text(libraryError).font(.footnote).accessibilityIdentifier("finds-library-error") }
        } header: {
            Text("In Navidrome")
        } footer: {
            Text("Choose the Navidrome library that is this same folder, so finds show up when they arrive.")
        }
    }

    private func loadLibraries() async {
        librariesError = nil
        do {
            libraries = try await model.navidromeLibraries()
        } catch NavidromeError.http(status: 403) {
            librariesError = FindsCopy.librariesForbidden
        } catch {
            librariesError = FindsCopy.librariesFailed
        }
    }

    private func choose(_ library: NavidromeLibrary, mapping: PathMapping?) {
        do {
            try model.chooseFindsLibrary(library, among: libraries ?? [], mapping: mapping)
            libraryError = nil
            mappingFor = nil
        } catch {
            libraryError = error.message
            if error == .pathsDiffer || error == .mappingMismatch || error == .mainRootNotMapped,
               mappingFor?.id != library.id {
                mappingFor = library
                // A mount-prefix guess (shared trailing folders dropped), not a root-to-root swap.
                let guess = setup?.findsRoot.flatMap { PathMapping.suggested(lidarr: $0, navidrome: library.path) }
                lidarrPrefix = guess?.lidarrPrefix ?? setup?.findsRoot ?? ""
                navidromePrefix = guess?.navidromePrefix ?? library.path
            }
        }
    }

    // MARK: - Path mapping (B6)

    @ViewBuilder private var mappingSection: some View {
        Section {
            LabeledContent("Lidarr sees") {
                TextField("/data/music", text: $lidarrPrefix).multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("finds-map-lidarr")
            }
            LabeledContent("Navidrome sees") {
                TextField("/music", text: $navidromePrefix).multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("finds-map-navidrome")
            }
            Button("Use these paths") {
                if let library = mappingFor {
                    choose(library, mapping: PathMapping(lidarrPrefix: lidarrPrefix, navidromePrefix: navidromePrefix))
                }
            }
            .accessibilityIdentifier("finds-map-save")
        } header: {
            Text("Paths")
        } footer: {
            Text("Lidarr and Navidrome can see the same folder under different paths. Give the start of each path that means the same place.")
        }
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
    }
}
