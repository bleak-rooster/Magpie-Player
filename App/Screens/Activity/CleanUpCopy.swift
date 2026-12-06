import DesignSystem
import SwiftUI

/// Round 30 E (owner, 2026-11-30, item 9; D420, D421): the clean-up's words (plan §5.5, verbatim). About the music, never
/// the services.
enum CleanUpCopy {
    static let menuItem = "Clean up Requests and Finds\u{2026}"
    static let aurralMenuItem = "Clean up Requests\u{2026}"
    static let symbol = "sparkles"
    static let title = "Clean up Requests and Finds?"
    static let aurralTitle = "Clean up Requests?"
    static let confirm = "Clean up"
    static let cancel = "Cancel"
    static let permanent = " Finds you let go can\u{2019}t be brought back."
    static let changesOff = "Your finds stay until changes are allowed in Settings. This clears the requests that are finished."
    static let allDone = "All cleaned up."

    static func songs(_ n: Int) -> String { n == 1 ? "1 song" : "\(n) songs" }
    static func finds(_ n: Int) -> String { n == 1 ? "1 find" : "\(n) finds" }
    static func requests(_ n: Int) -> String { n == 1 ? "1 request" : "\(n) requests" }

    static func menuItem(_ variant: CleanUpVariant) -> String {
        variant == .aurralRequests ? aurralMenuItem : menuItem
    }

    static func title(_ plan: CleanUpPlan) -> String {
        plan.kind == .aurralOnly ? aurralTitle : title
    }

    /// Controller ruling (fix round 1, c4): a clause whose count is zero is left out; with nothing to stop or let go it
    /// reads "This clears the list." (Aurral only: "This clears the list on this iPhone.").
    static let clearsTheList = "This clears the list."
    static let clearsTheListHere = "This clears the list on \(DeviceCopy.thisIPhone)."

    static func message(_ plan: CleanUpPlan) -> String {
        switch plan.kind {
        case .aurralOnly:
            let n = plan.aurralStopping.count
            return n == 0 ? clearsTheListHere
                : "This stops the \(requests(n)) still going and clears the list on \(DeviceCopy.thisIPhone)."
        case .lidarr(changesAllowed: false):
            return changesOff
        case .lidarr(changesAllowed: true):
            let n = plan.stopping.count, m = plan.lettingGo.count
            let kept = " Music you\u{2019}ve kept stays in your library." + (m > 0 && plan.permanent ? permanent : "")
            switch (n > 0, m > 0) {
            case (false, false): return clearsTheList
            case (true, false): return "This stops the \(songs(n)) still on their way and clears the list." + kept
            case (false, true): return "This lets go of the \(finds(m)) you haven\u{2019}t kept and clears the list." + kept
            case (true, true):
                return "This stops the \(songs(n)) still on their way, lets go of the \(finds(m)) you haven\u{2019}t kept, "
                    + "and clears the list." + kept
            }
        }
    }

    /// The summary once it has run.
    static func result(couldNot k: Int) -> String {
        k == 0 ? allDone : "Cleaned up. \(k) couldn\u{2019}t be done right now; they\u{2019}re still listed."
    }
}

/// The ⋯ menu of Library › Requests and Finds with the clean-up (only when `cleanUpOffered`; no empty menu), its one
/// confirmation and the summary. Text and a symbol, 44 pt, VoiceOver "More".
struct CleanUpMenu: ViewModifier {
    @Environment(AppModel.self) private var model
    let identifier: String
    /// The variants this screen offers (Finds: only Requests and Finds; it has no Aurral-only version).
    var variants: [CleanUpVariant] = [.requestsAndFinds, .aurralRequests]
    @State private var plan: CleanUpPlan?
    @State private var result: String?
    @State private var working = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                if let variant = model.cleanUpOffered, variants.contains(variant) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button(CleanUpCopy.menuItem(variant), systemImage: CleanUpCopy.symbol) { prepare() }
                                .disabled(working || model.cleanUpRunning)
                                .accessibilityIdentifier("clean-up")
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .frame(minWidth: Tokens.minHitSize, minHeight: Tokens.minHitSize)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("More")
                        .accessibilityIdentifier(identifier)
                    }
                }
            }
            .confirmationDialog(plan.map(CleanUpCopy.title) ?? "",
                                isPresented: Binding(get: { plan != nil }, set: { if !$0 { plan = nil } }),
                                titleVisibility: .visible, presenting: plan) { shown in
                Button(CleanUpCopy.confirm, role: .destructive) { run(shown) }
                    .accessibilityIdentifier("clean-up-confirm")
                Button(CleanUpCopy.cancel, role: .cancel) {}
            } message: { shown in
                Text(CleanUpCopy.message(shown))
            }
            .alert(result ?? "", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
                Button("OK", role: .cancel) {}
            }
    }

    /// Reads what there is (nothing written) so the dialog can say it.
    private func prepare() {
        working = true
        Task {
            plan = await model.cleanUpPlan()
            working = false
        }
    }

    private func run(_ confirmed: CleanUpPlan) {
        plan = nil
        working = true
        Task {
            result = await model.runCleanUp(confirmed)
            working = false
        }
    }
}

extension View {
    /// Round 30 E (D420): Library › Requests' and Finds' ⋯ with "Clean up Requests and Finds…".
    func cleanUpMenu(_ identifier: String, variants: [CleanUpVariant] = [.requestsAndFinds, .aurralRequests]) -> some View {
        modifier(CleanUpMenu(identifier: identifier, variants: variants))
    }
}
