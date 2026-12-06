import DesignSystem
import SwiftUI

/// Round 29 E1 fix round 1 (design H5): the switch's dialogs live in Settings › Aurral's state and are hosted on its
/// Form (a Section's modifiers go to each of its rows, so a dialog there opened once per row). The sections ask; the Form
/// shows one dialog at a time.
@MainActor @Observable final class LibrarySwitchDialogs {
    enum Ask: Equatable {
        /// Play your library from <source> (D376, D379).
        case source(LibrarySource)
        /// Sign out of Aurral in Aurral only with Navidrome signed in: a switch (D378, design H3).
        case signOutSwitch
        /// Sign out of Aurral in Aurral only with no Navidrome: everything goes (design M11).
        case signOutEverything
        /// Another Aurral account in Aurral only: a switch (task I7).
        case account(base: URL, username: String, password: String)
    }

    var asking: Ask?
    var preview = LibrarySwitchPreview()
    /// "Couldn't switch. Nothing was changed." (or the sign-in's error for another account), under Play your library from.
    var error: String?
    var working = false

    func ask(_ ask: Ask, model: AppModel) async {
        error = nil
        preview = await model.librarySwitchPreview()
        asking = ask
    }
}

/// Settings › Aurral's Form hosts the switch's one dialog (design H5).
private struct LibrarySwitchDialogsModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    @Bindable var dialogs: LibrarySwitchDialogs
    /// The page's sign-in form state, cleared only once a sign-out or an account change succeeded (design H3).
    let succeeded: () -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: Binding(get: { dialogs.asking != nil },
                                                              set: { if !$0 { dialogs.asking = nil } }),
                                   titleVisibility: .visible, presenting: dialogs.asking) { ask in
            Button(confirm(ask), role: .destructive) {
                dialogs.asking = nil
                Task { await run(ask) }
            }
            .accessibilityIdentifier("library-switch-confirm")
            Button("Cancel", role: .cancel) { dialogs.asking = nil }
                .accessibilityIdentifier("library-switch-cancel")
        } message: { ask in
            Text(message(ask))
        }
    }

    private var title: String {
        switch dialogs.asking {
        case .source(let target)?: LibrarySwitchCopy.title(to: target)
        case .signOutSwitch?, .signOutEverything?: LibrarySwitchCopy.signOutTitle
        case .account?: LibrarySwitchCopy.accountTitle
        case nil: ""
        }
    }

    private func confirm(_ ask: LibrarySwitchDialogs.Ask) -> String {
        switch ask {
        case .source, .account: LibrarySwitchCopy.confirm(dialogs.preview)
        case .signOutSwitch: LibrarySwitchCopy.signOutConfirm(dialogs.preview)
        case .signOutEverything: AccountCopy.signOutConfirm
        }
    }

    private func message(_ ask: LibrarySwitchDialogs.Ask) -> String {
        let from = model.librarySourceInUse
        return switch ask {
        case .source: LibrarySwitchCopy.message(from: from, dialogs.preview)
        case .account: LibrarySwitchCopy.message(from: .aurralOnly, dialogs.preview)
        case .signOutSwitch: LibrarySwitchCopy.signOutMessage(dialogs.preview)
        case .signOutEverything: LibrarySwitchCopy.signOutEverythingMessage
        }
    }

    private func run(_ ask: LibrarySwitchDialogs.Ask) async {
        dialogs.working = true
        defer { dialogs.working = false }
        switch ask {
        case .source(let target):
            if await model.switchLibrary(to: target) == .couldNotSave { dialogs.error = LibrarySwitchCopy.couldNotSave }
        case .signOutSwitch:
            switch await model.signOutOfAurral() {
            case .couldNotSave?: dialogs.error = LibrarySwitchCopy.couldNotSave
            case .notAllowed?, .stopped?, .failed?: break
            case .switched?, nil: succeeded()
            }
        case .signOutEverything:
            succeeded()
            await model.signOutOfAurral()
        case .account(let base, let username, let password):
            do {
                switch try await model.switchAurralAccount(base: base, username: username, password: password) {
                case .couldNotSave: dialogs.error = LibrarySwitchCopy.couldNotSave
                case .switched: succeeded()
                case .notAllowed, .stopped, .failed: break
                }
            } catch is AurralOnlyNeedsAurral3 {
                dialogs.error = LibrarySourceCopy.needsAurral3
            } catch {
                dialogs.error = AurralCopy.message(for: error)
            }
        }
    }
}

extension View {
    /// Round 29 E1 fix round 1 (design H5): on Settings › Aurral's Form.
    func librarySwitchDialogs(_ dialogs: LibrarySwitchDialogs, succeeded: @escaping () -> Void) -> some View {
        modifier(LibrarySwitchDialogsModifier(dialogs: dialogs, succeeded: succeeded))
    }
}

/// Round 29 E1 (owner, 2026-11-23, item 1; Q1, Q3, Q8; D376, D378, D379): Settings › Aurral › Play your library from:
/// **Navidrome (with Aurral)** / **Aurral only**, shown while Aurral is signed in. One row per choice; the one in use is
/// marked "In use" with a checkmark (text plus a symbol) and does nothing when tapped. A choice that can't be picked is
/// shown, dimmed, with why: Aurral only needs Aurral 3 ("Checking your Aurral…" until its version is read); Navidrome
/// needs an account (with **Connect Navidrome**). Picking the other one opens the switch's warning (Cancel keeps
/// everything). Offline: "Changing this needs a connection." (fix round 1, design M3–M8).
struct LibrarySourceSection: View {
    @Environment(AppModel.self) private var model
    /// Settings › Aurral's sign-in form, for "Sign In Again".
    let signInAgain: () -> Void
    let dialogs: LibrarySwitchDialogs

    var body: some View {
        if let choice = model.libraryChoice {
            Section {
                ForEach(LibrarySource.allCases, id: \.self) { source in
                    row(source, choice: choice)
                    if source == .navidrome, choice.navidrome == .needsNavidromeAccount {
                        NavigationLink(value: SettingsPage.account) {
                            Text(LibrarySourceCopy.connectNavidrome).frame(minHeight: Tokens.minHitSize)
                        }
                        .accessibilityIdentifier("library-source-connect-navidrome")
                    }
                }
                if model.libraryBlock == .signedOut {
                    Label(LibrarySourceCopy.signedOut, systemImage: "person.crop.circle.badge.exclamationmark")
                        .accessibilityIdentifier("library-source-signed-out")
                    Button(LibrarySourceCopy.signInAgain, action: signInAgain)
                        .frame(minHeight: Tokens.minHitSize)
                        .accessibilityIdentifier("library-source-sign-in-again")
                }
                if model.isOffline {
                    Label(LibrarySourceCopy.needsConnection, systemImage: "wifi.slash")
                        .accessibilityIdentifier("library-source-offline")
                }
                if let error = dialogs.error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                        .accessibilityIdentifier("library-source-error")
                }
            } header: {
                Text(LibrarySourceCopy.rowTitle)
            } footer: {
                // Round 29 E2 fix round 1 (M1, D386): E1's line, then, in Aurral only, "Aurral keeps one library."
                // Round 29 P (E2 m1): no lines, no footer block (never an empty one).
                let lines = model.librarySourceFooterLines
                if !lines.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        if let first = lines.first { Text(first).accessibilityIdentifier("library-source-footer") }
                        if lines.count > 1 { Text(lines[1]).accessibilityIdentifier("library-source-one-library") }
                    }
                }
                // Round 29 E2 end
            }
            .task(id: model.discover.connection?.account.username) {
                // Design M6: the version decides whether Aurral only can be picked; read it when the page opens.
                await model.refreshAurralCapabilities(force: model.discover.bootstrap == nil)
            }
        }
    }

    private func row(_ source: LibrarySource, choice: LibraryChoice) -> some View {
        let availability = choice.availability(source), chosen = choice.current == source
        let reason = LibrarySourceCopy.reason(availability)
        return Button {
            guard !chosen else { return }   // design M4: the one in use does nothing
            Task { await dialogs.ask(.source(source), model: model) }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LibrarySourceCopy.title(source)).foregroundStyle(reason == nil ? .primary : .secondary)
                    if chosen { Text(LibrarySourceCopy.inUse).font(.footnote).foregroundStyle(.secondary) }
                    if let reason { Text(reason).font(.footnote).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                if chosen { Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityHidden(true) }
                if dialogs.working, !chosen { ProgressView() }
            }
            .frame(minHeight: Tokens.minHitSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!chosen && (availability != .selectable || model.isOffline || dialogs.working))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("library-source-\(source.rawValue)")
    }
}

/// Round 29 E1 (D378): Settings › Aurral › Sign Out of Aurral. In Aurral only with Navidrome signed in it is a switch to
/// Navidrome, so its warning comes first ("Sign out of Aurral?", design H3); in Aurral only with no Navidrome it signs
/// out of everything (design M11); otherwise as before. The dialogs are the Form's (design H5).
struct AurralSignOutSection: View {
    @Environment(AppModel.self) private var model
    let dialogs: LibrarySwitchDialogs
    /// Clears the page's form state when Aurral alone signs out (as before).
    let signedOut: () -> Void

    var body: some View {
        Section {
            Button("Sign Out of Aurral", role: .destructive) {
                switch model.aurralSignOutKind {
                case .aurralOnly:
                    signedOut()
                    model.disconnectAurral()
                case .signsOutOfEverything:
                    Task { await dialogs.ask(.signOutEverything, model: model) }
                case .switchesToNavidrome:
                    Task { await dialogs.ask(.signOutSwitch, model: model) }
                }
            }
            .accessibilityIdentifier("aurral-disconnect")
            if model.isOffline {
                Label(LibrarySourceCopy.needsConnection, systemImage: "wifi.slash")
            }
        } footer: {
            Text(AurralCopy.signOutFooter + (model.sharesSignIns ? " " + SignInSharingCopy.disconnectsOthers : ""))   // Round 32 K1 fix round 1 (KM6)
        }
    }
}

/// Round 29 E1 fix round 1 (task I5): a page whose library signed out offers Sign In Again, which opens Settings › Aurral.
struct SignInAgainAction: View {
    @State private var showsSettings = false

    var body: some View {
        Button(LibrarySourceCopy.signInAgain) { showsSettings = true }
            .accessibilityIdentifier("page-sign-in-again")
            .sheet(isPresented: $showsSettings) { SettingsView(opening: [.aurral]) }
    }
}

/// Round 29 E1 fix round 1 (design M10): a sign-in field's label beside it, or above it at accessibility text sizes.
struct SignInField<Field: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    let label: String
    @ViewBuilder let field: () -> Field

    var body: some View {
        if size.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.body).accessibilityHidden(true)
                field()
            }
            .padding(.vertical, 4)
        } else {
            HStack {
                Text(label).font(.body).frame(width: 96, alignment: .leading).accessibilityHidden(true)
                field()
            }
        }
    }
}
