import DesignSystem
import SwiftUI

/// Round 29 E1 (owner, 2026-11-23, item 1; Q1, Q3, Q8; D376, D378, D379): Settings › Aurral › Your library › Play your
/// library from: **Navidrome (with Aurral)** / **Aurral only**, shown while Aurral is signed in. One row per choice
/// with a checkmark on the chosen one (text plus a symbol). A choice that can't be picked is shown, dimmed, with why:
/// Aurral only needs Aurral 3; Navidrome needs an account (with **Connect Navidrome**, which opens Settings › Navidrome).
/// Picking the other one opens the switch's warning, naming what this phone deletes (Cancel keeps everything).
struct LibrarySourceSection: View {
    @Environment(AppModel.self) private var model
    /// Settings › Aurral's sign-in form, for "Sign In Again".
    let signInAgain: () -> Void
    @State private var asking: LibrarySource?
    @State private var preview = LibrarySwitchPreview()
    @State private var error: String?
    @State private var switching = false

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
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                        .accessibilityIdentifier("library-source-error")
                }
            } header: {
                Text("Your library")
            } footer: {
                // On the footer, not the Section: a Section's modifiers go to each of its rows (one dialog each).
                Text(LibrarySourceCopy.footer(choice.current)).accessibilityIdentifier("library-source-footer")
                .confirmationDialog(asking.map(LibrarySwitchCopy.title(to:)) ?? "", isPresented: Binding(
                    get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible
                ) {
                    Button(LibrarySwitchCopy.confirm(preview), role: .destructive) {
                        if let target = asking { Task { await switchLibrary(to: target) } }
                        asking = nil
                    }
                    .accessibilityIdentifier("library-switch-confirm")
                    Button("Cancel", role: .cancel) { asking = nil }
                        .accessibilityIdentifier("library-switch-cancel")
                } message: {
                    Text(LibrarySwitchCopy.message(from: choice.current, preview))
                }
            }
        }
    }

    private func row(_ source: LibrarySource, choice: LibraryChoice) -> some View {
        let availability = choice.availability(source), chosen = choice.current == source
        let reason = LibrarySourceCopy.reason(availability)
        return Button {
            Task { await ask(source) }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(LibrarySourceCopy.title(source)).foregroundStyle(reason == nil ? .primary : .secondary)
                    if let reason { Text(reason).font(.footnote).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                if chosen { Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityHidden(true) }
                if switching, asking == nil, !chosen { ProgressView() }
            }
            .frame(minHeight: Tokens.minHitSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(chosen || availability != .selectable || model.isOffline || switching)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityLabel(LibrarySourceCopy.title(source) + (chosen ? ", chosen" : "") + (reason.map { ". " + $0 } ?? ""))
        .accessibilityIdentifier("library-source-\(source.rawValue)")
    }

    /// The warning's counts and size are read when it opens (D379).
    private func ask(_ source: LibrarySource) async {
        error = nil
        preview = await model.librarySwitchPreview()
        asking = source
    }

    private func switchLibrary(to target: LibrarySource) async {
        switching = true
        defer { switching = false }
        switch await model.switchLibrary(to: target) {
        case .couldNotSave: error = LibrarySwitchCopy.couldNotSave
        case .switched, .notAllowed, .stopped: break
        }
    }
}

/// Round 29 E1 (D378): Settings › Aurral › Sign Out of Aurral. In Aurral only with Navidrome signed in it is a switch to
/// Navidrome, so the switch's warning comes first (Cancel keeps everything); in Aurral only with no Navidrome it signs
/// out of everything (back to "Where's your music?"), asked first as Navidrome's sign-out is; otherwise as before.
struct AurralSignOutSection: View {
    @Environment(AppModel.self) private var model
    /// Clears the page's form state (as the old button did).
    let signedOut: () -> Void
    @State private var asksSwitch = false
    @State private var asksEverything = false
    @State private var preview = LibrarySwitchPreview()

    var body: some View {
        Section {
            Button("Sign Out of Aurral", role: .destructive) {
                switch model.aurralSignOutKind {
                case .aurralOnly:
                    signedOut()
                    model.disconnectAurral()
                case .signsOutOfEverything:
                    asksEverything = true
                case .switchesToNavidrome:
                    Task {
                        preview = await model.librarySwitchPreview()
                        asksSwitch = true
                    }
                }
            }
            .accessibilityIdentifier("aurral-disconnect")
        } footer: {
            Text(AurralCopy.signOutFooter)
        }
        .confirmationDialog(LibrarySwitchCopy.title(to: .navidrome), isPresented: $asksSwitch, titleVisibility: .visible) {
            Button(LibrarySwitchCopy.confirm(preview), role: .destructive) {
                signedOut()
                Task { await model.signOutOfAurral() }
            }
            .accessibilityIdentifier("aurral-sign-out-switch-confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(LibrarySwitchCopy.message(from: .aurralOnly, preview))
        }
        .confirmationDialog(AccountCopy.signOutTitle, isPresented: $asksEverything, titleVisibility: .visible) {
            Button(AccountCopy.signOutConfirm, role: .destructive) {
                signedOut()
                Task { await model.signOutOfAurral() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(AccountCopy.signOutMessage)
        }
    }
}
