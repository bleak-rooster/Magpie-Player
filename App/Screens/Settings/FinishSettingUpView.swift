import LidarrKit
import SwiftUI

/// Round 36 F1 (owner, 2026-12-12; D560, D562–D564): Home's "Finish setting up" › Review. One checklist of exactly what
/// keeps the card (`AppModel.setUpChecklist`), in the order it's done, each step with its state in words and a symbol
/// (Done, To do, Didn't work) and its control right here: Allow This Address (the same question), the Allow changes
/// switch, Set Up Magpie in Lidarr (through the write gate, `provisionLidarr`), "New music goes to" (the Lidarr page's
/// own control), and the Finds folder and library (the Finds page, pushed). Lidarr not read here is said above the steps
/// with its fix (D540). Every row updates as the model does; when nothing is left it says "All set" and offers Done,
/// which closes Settings, and Home's card has gone.
struct FinishSettingUpView: View {
    @Environment(AppModel.self) private var model
    /// Closes Settings (the sheet this page is pushed in).
    let dismissSettings: () -> Void
    @State private var settingUp = false
    @State private var setUpOutcome: SetUpOutcome?
    @State private var asksConsent = false

    var body: some View {
        Form {
            if model.isOffline {
                Section { OfflineNotice() }
            }
            if let list = model.setUpChecklist {
                checklist(list)
            } else {
                // Disconnected meanwhile, or Aurral only: nothing here to do (Home's card opens Connect, or is gone).
                if HubSettings.finishSettingUpAsksForSignIn(hub: model.hubMode) {
                    Section {
                        Label(FinishSettingUpCopy.noLidarr, systemImage: "tray.and.arrow.down")
                        NavigationLink(value: SettingsPage.lidarr) { Text(FinishSettingUpCopy.goToLidarr) }
                            .accessibilityIdentifier("setup-go-lidarr")
                    }
                } else {
                    // Round 43 I3 (D671): through a Magpie server the sign-in is the server's: say its state, ask for nothing.
                    HubServiceStatusRow(kind: .lidarr)
                }
            }
        }
        .disabled(model.isOffline)
        .navigationTitle(FinishSettingUpCopy.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { _ = await model.lidarrAudit() }   // a read only; it also finds another device's set-up (D561)
        .task { if model.lidarrStatus == nil, !model.isOffline { _ = await model.lidarrAudit() } }
        .alert(LidarrConnectCopy.plainHTTPTitle, isPresented: $asksConsent) {
            Button(LidarrConnectCopy.plainHTTPConfirm, role: .destructive) { model.allowLidarrAddress() }   // reads Lidarr
                .accessibilityIdentifier("setup-allow-address-confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(LidarrConnectCopy.plainHTTPMessage + "\n\n" + (model.lidarr.map { $0.base.host ?? $0.base.absoluteString } ?? ""))
        }
    }

    @ViewBuilder private func checklist(_ list: SetUpChecklist) -> some View {
        if list.allSet {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(FinishSettingUpCopy.allSet).font(.headline)
                        Text(FinishSettingUpCopy.allSetDetail).font(.subheadline).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("setup-all-set")
                Button(FinishSettingUpCopy.done) { dismissSettings() }
                    .bold()
                    .accessibilityIdentifier("setup-done")
            }
        } else {
            Section {
                Text(FinishSettingUpCopy.intro(left: list.left.count))
                    .accessibilityIdentifier("setup-intro")
            }
        }
        if let blocker = list.blocker {   // D540: why Lidarr isn't read here, and its fix, before the steps needing it
            Section { LidarrReachNotice(reach: blocker) }
        }
        ForEach(list.steps, id: \.self) { step in
            Section { stepRows(step, done: list.isDone(step)) }
        }
        if model.findsSetup?.useFindsFolder != true, model.findsSetup != nil {   // a choice, not a step (B-M2)
            Section {
                NavigationLink { FindsSetupView(fromChecklist: true) } label: {
                    LabeledContent(FinishSettingUpCopy.findsOptional, value: model.findsStatus.summary)
                }
                .accessibilityIdentifier("setup-finds-optional")
            } header: {
                Text(FinishSettingUpCopy.optional)
            } footer: {
                Text(FinishSettingUpCopy.findsOff)
            }
        }
    }

    // MARK: - One step

    @ViewBuilder private func stepRows(_ step: SetUpStep, done: Bool) -> some View {
        switch step {
        case .allowAddress:
            StepLabel(step: step, state: done ? .done : .toDo,
                      detail: done ? FinishSettingUpCopy.addressAllowed : FinishSettingUpCopy.toDo(step, changesAllowed: model.changesAllowed))
            if !done {
                Button { asksConsent = true } label: { Label(LidarrConnectCopy.allowAddress, systemImage: "lock.open") }
                    .accessibilityIdentifier("setup-allow-address")
            }
        case .allowChanges:
            Toggle(isOn: Binding(get: { model.changesAllowed }, set: { on in Task { await model.setChangesAllowed(on) } })) {
                StepLabel(step: step, state: done ? .done : .toDo,
                          detail: done ? FinishSettingUpCopy.changesOn : FinishSettingUpCopy.toDo(step, changesAllowed: false))
            }
            .accessibilityIdentifier("setup-allow-changes")
        case .setUpLidarr:
            let failed: String? = if case .failed(let why) = setUpOutcome, !done { why } else { nil }
            StepLabel(step: step, state: done ? .done : failed != nil ? .failed : .toDo,
                      detail: done ? doneDetail : failed ?? FinishSettingUpCopy.toDo(step, changesAllowed: model.changesAllowed))
            if !done {
                Button { Task { await setUp() } } label: {
                    HStack {
                        Text(failed == nil ? FinishSettingUpCopy.setUpAction : FinishSettingUpCopy.tryAgain)
                        Spacer()
                        if settingUp { ProgressView() }
                    }
                }
                .disabled(settingUp || !model.setUpCanRun)   // review M3: never with changes off, failed or not
                .accessibilityIdentifier("setup-run-setup")
            }
        case .newMusicRoot:
            StepLabel(step: step, state: done ? .done : .toDo,
                      detail: model.lidarrSetup?.rootFolderPath ?? FinishSettingUpCopy.toDo(step, changesAllowed: model.changesAllowed))
            if case .chosen = model.newMusicRootRow {} else {   // chosen with nothing else to change to: the row says it
                NewMusicRootControl(id: "setup-root", title: NewMusicRootControl.checklistTitle)   // review M1
            }
        case .findsFolder:
            NavigationLink { FindsSetupView(fromChecklist: true) } label: {
                StepLabel(step: step, state: done ? .done : .toDo,
                          detail: model.findsSetup?.findsRoot ?? FinishSettingUpCopy.toDo(step, changesAllowed: model.changesAllowed))
            }
            .accessibilityIdentifier("setup-finds-folder")
        case .findsLibrary:
            let library = model.findsSetup?.library.map { $0.name.isEmpty ? $0.path : $0.name }
            NavigationLink { FindsSetupView(fromChecklist: true) } label: {
                StepLabel(step: step, state: done ? .done : .toDo,
                          detail: library ?? (model.findsSetup?.findsRoot == nil
                              ? FinishSettingUpCopy.findsFolderFirst : FinishSettingUpCopy.toDo(step, changesAllowed: model.changesAllowed)))
            }
            .accessibilityIdentifier("setup-finds-library")
        }
    }

    private var doneDetail: String {
        if case .done(let what) = setUpOutcome { return what }
        return FinishSettingUpCopy.setUpDone
    }

    private func setUp() async {
        settingUp = true
        defer { settingUp = false }
        setUpOutcome = await model.setUpMagpieInLidarr()
    }
}

/// The Lidarr page's way to the checklist while steps are left (Round 36 F1, D560).
struct FinishSettingUpLink: View {
    let left: Int

    var body: some View {
        NavigationLink(value: SettingsPage.setUpChecklist) {
            LabeledContent {
                Text(FinishSettingUpCopy.stepsLeft(left))
            } label: {
                Label(FinishSettingUpCopy.title, systemImage: "checklist")
            }
        }
        .accessibilityIdentifier("settings-finish-setting-up")
    }
}

/// A step's title, its state in words beside a symbol (never colour alone, D3), and one line of detail.
private struct StepLabel: View {
    enum State { case done, toDo, failed }
    let step: SetUpStep
    let state: State
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .font(.title3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(FinishSettingUpCopy.title(step))
                Text(word).font(.footnote.weight(.semibold)).foregroundStyle(tint)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("setup-step-\(Self.name(step))")
        .accessibilityValue(word)
    }

    private var symbol: String {
        switch state {
        case .done: "checkmark.circle.fill"
        case .toDo: "circle"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    private var word: String {
        switch state {
        case .done: FinishSettingUpCopy.done
        case .toDo: FinishSettingUpCopy.toDo
        case .failed: FinishSettingUpCopy.failed
        }
    }

    private var tint: Color {
        switch state {
        case .done: .green
        case .toDo: .secondary
        case .failed: .orange
        }
    }

    static func name(_ step: SetUpStep) -> String {
        switch step {
        case .allowAddress: "address"
        case .allowChanges: "changes"
        case .setUpLidarr: "setup"
        case .newMusicRoot: "root"
        case .findsFolder: "finds-folder"
        case .findsLibrary: "finds-library"
        }
    }
}
