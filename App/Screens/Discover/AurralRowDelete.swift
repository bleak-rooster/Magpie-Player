import AurralKit
import DesignSystem
import SwiftUI

/// Round 37 A (owner, 2026-12-13): "Aurral playlists/flows should be able to be deleted with the swipe options" (D574–
/// D576). A Library › Discover row's swipe and long press offer D212's Delete flow / Delete playlist (only where
/// `deletableAurralItem(row:)` does), with D212's confirmation, words and one send. Once Aurral takes it the row leaves
/// Discover, Home and Quick access at once (D575); its follow-up reads Aurral every 5 s while the list is in front until
/// Aurral has run it ("Deleted “…”."), or says "Aurral is still removing it." and lists it again. A refusal says why, with
/// a symbol, and changes nothing.
struct AurralRowDeleteTarget: Identifiable, Equatable {
    var row: DiscoverRow
    var item: AurralItemToDelete
    var id: String { row.id }
}

extension View {
    /// The row's Delete (swipe and long press) for `row`, when it is offered; `pending` is the list's one confirmation.
    func aurralRowDelete(_ row: DiscoverRow, pending: Binding<AurralRowDeleteTarget?>) -> some View {
        modifier(AurralRowDeleteActions(row: row, pending: pending))
    }

    /// The list's confirmation and follow-up for every row's Delete.
    func aurralRowDeleteDialog(_ pending: Binding<AurralRowDeleteTarget?>) -> some View {
        modifier(AurralRowDeleteDialog(pending: pending))
    }
}

/// Delete flow / Delete playlist: asks for the confirmation (never deletes by itself, even on a full swipe).
struct AurralRowDeleteButton: View {
    let row: DiscoverRow
    let item: AurralItemToDelete
    @Binding var pending: AurralRowDeleteTarget?

    var body: some View {
        Button(AurralDeleteCopy.menuItem(item.kind), systemImage: "trash", role: .destructive) {
            pending = AurralRowDeleteTarget(row: row, item: item)
        }
        .accessibilityIdentifier("discover-swipe-delete")
    }
}

private struct AurralRowDeleteActions: ViewModifier {
    @Environment(AppModel.self) private var model
    let row: DiscoverRow
    @Binding var pending: AurralRowDeleteTarget?

    func body(content: Content) -> some View {
        let item = model.deletableAurralItem(row: row)
        content
            .swipeActions {
                if let item { AurralRowDeleteButton(row: row, item: item, pending: $pending) }
            }
            .contextMenu {
                if let item { AurralRowDeleteButton(row: row, item: item, pending: $pending) }
            }
            .accessibilityActions {   // D15: VoiceOver reaches it from the actions rotor
                if let item {
                    Button(AurralDeleteCopy.menuItem(item.kind)) { pending = AurralRowDeleteTarget(row: row, item: item) }
                }
            }
    }
}

private struct AurralRowDeleteDialog: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Binding var pending: AurralRowDeleteTarget?
    @State private var sending = false
    /// The deletes this list sent (Aurral ids), followed until Aurral has run them.
    @State private var started: Set<String> = []

    /// The deletes to follow, and whether the app is in front (the loop pauses in the background, as the page's).
    private var follow: String {
        "\(started.intersection(model.discover.removing.keys).sorted().joined(separator: ","))|\(scenePhase == .active)"
    }

    func body(content: Content) -> some View {
        content
            .confirmationDialog(pending.map { AurralDeleteCopy.title($0.item.name) } ?? "",
                                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                                titleVisibility: .visible, presenting: pending) { target in
                Button(AurralDeleteCopy.confirm, role: .destructive) { Task { await delete(target) } }
                    .disabled(sending)
                    .accessibilityIdentifier("discover-delete-confirm")
                Button(AurralDeleteCopy.keep, role: .cancel) {}
            } message: { target in
                Text(AurralDeleteCopy.message(target.item))
            }
            .task(id: follow) {
                guard scenePhase == .active else { return }
                // Only the deletes this list started (a page's ⋯ follows its own, D212).
                while !Task.isCancelled, model.discover.removing.keys.contains(where: started.contains) {
                    for (id, removal) in model.discover.removing where started.contains(id) {
                        switch await model.checkAurralRemoval(itemId: id) {
                        case .deleted?: notify(AurralDeleteCopy.deleted(removal.item.name), AurralDeleteCopy.doneSymbol)
                        case .stillRemoving?: notify(AurralDeleteCopy.stillRemoving, "clock")
                        default: break
                        }
                    }
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                }
            }
    }

    private func delete(_ target: AurralRowDeleteTarget) async {
        guard !sending else { return }
        sending = true
        defer { sending = false }
        do {
            switch try await model.deleteAurralItem(row: target.row, confirmed: target.item) {
            case .alreadyGone: notify(AurralDeleteCopy.alreadyGone, AurralDeleteCopy.doneSymbol)
            case .unheard:
                started.insert(target.item.id)
                notify(AurralDeleteCopy.unheard, "questionmark.circle")
            default: started.insert(target.item.id)   // queued: it has left the lists; followed above
            }
        } catch {
            notify(AurralDeleteCopy.message(for: error), AurralDeleteCopy.failedSymbol)
        }
    }

    private func notify(_ text: String, _ symbol: String) {
        model.libraryEdits.notify(text, symbol: symbol, shown: .seconds(5))
    }
}
