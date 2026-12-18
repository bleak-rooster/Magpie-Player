import SwiftUI
import TVCore

/// Round 43 I4 (owner, 2026-12-18; plan §5 I4, §6; D676, D678): the TV's Magpie server sign-in: §6's fields (Address,
/// Username, Password), "Sign in" and its footer, §6's error lines, and the "This address isn't encrypted." question for
/// a public plain-http address before anything is sent. Used in the source picker (first run) and in Settings' "Move to
/// a Magpie server" (a sheet, so it stays while Settings changes under it), where it shows the move's outcomes in §6's
/// words ("this Apple TV"); Menu closes it. Every control works or isn't there: no "Open Magpie server" (tvOS has no
/// browser, D679).
struct TVHubSignInFields: View {
    enum Mode { case firstRun, move }

    let mode: Mode
    @Environment(TVModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isSigningIn = false
    @State private var error: String?
    @State private var outcome: TVHubOutcome?
    /// Plain-http public addresses waiting for "Send Anyway".
    @State private var unencrypted: [URL] = []

    static let labelWidth: CGFloat = 360

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            if outcome == .notTheSame {
                notTheSame
            } else if outcome != .moved {
                form
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .accessibilityIdentifier("tv-hub-error")
            }
            if let line = outcomeLine {
                Label(line, systemImage: outcome == .moved ? "checkmark.circle" : "info.circle")
                    .font(.callout)
                    .accessibilityIdentifier("tv-hub-outcome")
            }
        }
        .onAppear(perform: fillIn)
        .onChange(of: error) { _, new in
            if let new { AccessibilityNotification.Announcement(new).post() }
        }
        .onChange(of: outcome) { _, new in
            if let line = outcomeLine ?? (new == .notTheSame ? TVHubCopy.notTheSame : nil) {
                AccessibilityNotification.Announcement(line).post()
            }
        }
        .alert(TVSignInCopy.plainHTTPTitle, isPresented: Binding(
            get: { !unencrypted.isEmpty }, set: { if !$0 { unencrypted = [] } })
        ) {
            Button(TVSignInCopy.plainHTTPConfirm, role: .destructive) {
                model.allowHubPlainHTTP(unencrypted)
                unencrypted = []
                Task { await signIn() }
            }
            .accessibilityIdentifier("tv-hub-plain-http-confirm")
            Button("Cancel", role: .cancel) { unencrypted = [] }
        } message: {
            Text(TVSignInCopy.plainHTTPMessage + "\n\n" + unencrypted.map { $0.host ?? $0.absoluteString }.joined(separator: ", "))
        }
    }

    @ViewBuilder
    private var form: some View {
        row(TVHubCopy.address) {
            TextField(TVHubCopy.addressPlaceholder, text: $address)
                .textContentType(.URL)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityLabel(TVHubCopy.address)
                .accessibilityIdentifier("tv-hub-address")
        }
        row(TVHubCopy.username) {
            TextField(TVHubCopy.username, text: $username)
                .textContentType(.username)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("tv-hub-username")
        }
        row(TVHubCopy.password) {
            SecureField(TVHubCopy.password, text: $password)
                .textContentType(.password)
                .accessibilityIdentifier("tv-hub-password")
        }
        HStack {
            Spacer().frame(width: Self.labelWidth)
            Button {
                Task { await signIn() }
            } label: {
                HStack(spacing: 16) {
                    if isSigningIn { ProgressView() }
                    Text(isSigningIn ? (mode == .move ? TVHubCopy.checking : "Signing in…") : TVHubCopy.signIn)
                }
                .frame(minWidth: 300)
            }
            .disabled(isSigningIn || outcome == .moved)
            .accessibilityIdentifier("tv-hub-sign-in")
        }
        Label(TVHubCopy.footer, systemImage: "person.2")
            .font(.callout)
            .foregroundStyle(.secondary)
    }

    /// §6 "Not the same": the line and the two buttons, Start fresh with its line beneath.
    @ViewBuilder
    private var notTheSame: some View {
        Label(TVHubCopy.notTheSame, systemImage: "exclamationmark.triangle")
            .accessibilityIdentifier("tv-hub-not-the-same")
        VStack(alignment: .leading, spacing: 12) {
            Button(TVHubCopy.startFresh) {
                do {
                    try model.startFreshWithHub()
                    outcome = .signedIn
                    if mode == .move { dismiss() }
                } catch {
                    self.error = TVHubCopy.message(for: error, address: address)
                    outcome = nil
                }
            }
            .accessibilityIdentifier("tv-hub-start-fresh")
            Text(TVHubCopy.startFreshLine)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        Button(TVHubCopy.stayAsIAm) {
            model.stayAsIAm()
            outcome = nil
            if mode == .move { dismiss() }
        }
        .accessibilityIdentifier("tv-hub-stay")
    }

    private var outcomeLine: String? {
        switch outcome {
        case .moved: TVHubCopy.moved
        case .couldntCheck: TVHubCopy.couldntCheck
        default: nil
        }
    }

    private func row(_ label: String, @ViewBuilder _ field: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 24) {
            Text(label)
                .font(.headline)
                .frame(width: Self.labelWidth, alignment: .leading)
                .accessibilityHidden(true)
            field()
        }
    }

    /// Signed out by the server (or awaiting "Send Anyway"): its address and username, never the password.
    private func fillIn() {
        guard let prefill = model.hubState.prefill, address.isEmpty, username.isEmpty else { return }
        address = prefill.address
        username = prefill.username
    }

    private func signIn() async {
        guard !isSigningIn else { return }
        isSigningIn = true
        defer { isSigningIn = false }
        error = nil
        outcome = nil
        do {
            outcome = try await model.connectHub(TVHubForm(address: address, username: username, password: password))
            if outcome == .signedIn || outcome == .moved { password = "" }
            if outcome == .signedIn, mode == .move { dismiss() }
        } catch TVSignInError.consentRequired(let urls) {
            unencrypted = urls
        } catch is CancellationError {
            // Signed in meanwhile by another way: nothing to say.
        } catch {
            self.error = TVHubCopy.message(for: error, address: address)
        }
    }
}

/// Round 43 I4 (D678): Settings › Move to a Magpie server: the heading and the form, in move mode.
struct TVHubMoveView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                Text(TVHubCopy.heading)
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text(TVHubCopy.moveLine)
                    .font(.headline)
                    .foregroundStyle(.secondary)
                TVHubSignInFields(mode: .move)
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 60)
        }
        .accessibilityIdentifier("tv-hub-move")
    }
}
