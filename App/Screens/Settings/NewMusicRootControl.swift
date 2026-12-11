import SwiftUI

/// Round 35 L2 (D555, D557): "New music goes to", as `AppModel.newMusicRootRow` works it out. Round 36 F1 (D560): moved
/// out of the Lidarr page so the checklist does the same step in place; `id` keeps each page's identifiers
/// ("settings-root…" on the Lidarr page, "setup-root…" on the checklist).
struct NewMusicRootControl: View {
    @Environment(AppModel.self) private var model
    var id = "settings-root"

    var body: some View {
        switch model.newMusicRootRow {
        case .choose(let roots, let chosen):
            Picker("New music goes to", selection: Binding(
                get: { model.lidarrSetup?.rootFolderPath ?? "" },
                set: { if !$0.isEmpty { model.chooseRoot($0) } })) {
                if chosen == nil { Text("Choose\u{2026}").tag("") }
                ForEach(roots, id: \.self) { Text(model.newMusicRootLabel($0)).tag($0) }   // fix round 1 (M2): marked
            }
            .accessibilityIdentifier(id)
        case .use(let root):   // fix round 1 (D555): the one root left, one deliberate tap
            Button { model.chooseRoot(root) } label: {
                LabeledContent("New music goes to") {
                    Label(NewMusicRootCopy.use(model.newMusicRootLabel(root)), systemImage: "folder.badge.plus")
                }
            }
            .accessibilityIdentifier("\(id)-use")
        case .chosen(let root):
            LabeledContent("New music goes to", value: root)
                .accessibilityIdentifier("\(id)-chosen")
        case .unread(let reach):   // Round 34 L1 (D540): not read here, and why
            LabeledContent("New music goes to") {
                Label(LidarrReachCopy.short(reach), systemImage: LidarrReachCopy.symbol(reach))
            }
            .accessibilityIdentifier("\(id)-unread")
        case .noRoot:   // read, and Lidarr has none: what to do (D540)
            LabeledContent("New music goes to") {
                Label(LidarrPageCopy.noRoot, systemImage: "folder.badge.questionmark")
            }
            .accessibilityIdentifier("\(id)-none")
        case .onlyFinds:   // Round 35 L2 (D557): read, and its only folder is the Finds folder
            LabeledContent("New music goes to") {
                Label(LidarrPageCopy.onlyFinds, systemImage: "folder.badge.questionmark")
            }
            .accessibilityIdentifier("\(id)-none")
        case nil:
            EmptyView()
        }
    }
}
