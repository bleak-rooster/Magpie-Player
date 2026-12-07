import SwiftUI
import TVCore

/// Round 33 A1 (owner, 2026-12-08, R4): Settings › Aurral on the TV (D514, D518), as the phone's `AurralSettingsView`:
/// signed out, the address, username and password with Sign In (the TV's address rules; a public plain-http address
/// asks "This address isn't encrypted." first); signed in, the address, who and Aurral's version, and Sign Out, which
/// asks first. Asked to sign in again (Aurral refused the saved password), the form is filled in with the address and
/// username. The one screen that names the service.
struct TVAurralScreen: View {
    @Environment(TVModel.self) private var model
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isSigningIn = false
    @State private var error: String?
    @State private var unencrypted: [URL] = []
    @State private var askingSignOut = false

    var body: some View {
        let aurral = model.aurral
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                if aurral.state == .signedIn {
                    signedIn(aurral)
                } else {
                    if aurral.state == .needsSignIn {
                        Label(TVDiscoverCopy.signedOut, systemImage: "person.crop.circle.badge.exclamationmark")
                            .accessibilityIdentifier("tv-aurral-sign-in-again")
                    }
                    form
                }
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 60)
        }
        .navigationTitle(TVDiscoverCopy.settingsTitle)
        .accessibilityIdentifier("tv-settings-aurral-screen")
        .onAppear(perform: fillIn)
        .task(id: aurral.generation) { if aurral.state == .signedIn { await aurral.readVersion() } }
        .onChange(of: error) { _, new in
            if let new { AccessibilityNotification.Announcement(new).post() }
        }
        .alert(TVSignInCopy.plainHTTPTitle, isPresented: Binding(
            get: { !unencrypted.isEmpty }, set: { if !$0 { unencrypted = [] } })
        ) {
            Button(TVSignInCopy.plainHTTPConfirm, role: .destructive) {
                model.aurral.allowPlainHTTP(unencrypted)
                unencrypted = []
                Task { await signIn() }
            }
            .accessibilityIdentifier("tv-aurral-plain-http-confirm")
            Button("Cancel", role: .cancel) { unencrypted = [] }
        } message: {
            Text(TVDiscoverCopy.plainHTTPMessage + "\n\n" + unencrypted.map { $0.host ?? $0.absoluteString }.joined(separator: ", "))
        }
        .alert(TVDiscoverCopy.signOutTitle, isPresented: $askingSignOut) {
            Button("Sign Out", role: .destructive) { model.aurral.signOut(); model.discover.sessionChanged() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(TVDiscoverCopy.signOutFooter)
        }
    }

    @ViewBuilder
    private func signedIn(_ aurral: TVAurral) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            TVSettingsRow(title: "Address", value: aurral.base?.absoluteString ?? "")
                .accessibilityElement(children: .combine)
            TVSettingsRow(title: "Signed in as", value: aurral.username ?? "")
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("tv-aurral-signed-in-as")
            TVSettingsRow(title: "Version", value: aurral.version ?? "Unknown")
                .accessibilityElement(children: .combine)
        }
        Button("Sign Out", role: .destructive) { askingSignOut = true }
            .accessibilityIdentifier("tv-aurral-sign-out")
        Text(TVDiscoverCopy.signOutFooter).font(.callout).foregroundStyle(.secondary)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 32) {
            row("Server address") {
                TextField("https://music.example", text: $address)
                    .textContentType(.URL)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityLabel("Aurral address")
                    .accessibilityIdentifier("tv-aurral-address")
            }
            row("Username") {
                TextField("Username", text: $username)
                    .textContentType(.username)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("tv-aurral-username")
            }
            row("Password") {
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .accessibilityIdentifier("tv-aurral-password")
            }
            HStack {
                Spacer().frame(width: Self.labelWidth)
                Button {
                    Task { await signIn() }
                } label: {
                    HStack(spacing: 16) {
                        if isSigningIn { ProgressView() }
                        Text(isSigningIn ? "Signing In…" : "Sign In")
                    }
                    .frame(minWidth: 300)
                }
                .disabled(isSigningIn)
                .accessibilityIdentifier("tv-aurral-sign-in")
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .accessibilityIdentifier("tv-aurral-error")
            }
            Text(TVDiscoverCopy.signInFooter).font(.callout).foregroundStyle(.secondary)
        }
    }

    private static let labelWidth: CGFloat = 360

    private func row(_ label: String, @ViewBuilder _ field: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 24) {
            Text(label)
                .font(.headline)
                .frame(width: Self.labelWidth, alignment: .leading)
                .accessibilityHidden(true)
            field()
        }
    }

    /// Asked to sign in again, or a saved sign-in awaiting "Send Anyway": the address and username, never the password.
    private func fillIn() {
        guard address.isEmpty, username.isEmpty else { return }
        let aurral = model.aurral
        if let prefill = aurral.prefill {
            address = prefill.address
            username = prefill.username
        } else if aurral.state == .needsSignIn {
            address = aurral.base?.absoluteString ?? ""
            username = aurral.username ?? ""
        }
    }

    private func signIn() async {
        guard !isSigningIn else { return }
        isSigningIn = true
        defer { isSigningIn = false }
        error = nil
        do {
            try await model.aurral.signIn(address: address, username: username, password: password)
            password = ""
            model.discover.sessionChanged()
        } catch TVSignInError.consentRequired(let urls) {
            unencrypted = urls
        } catch {
            self.error = TVDiscoverCopy.message(for: error)
        }
    }
}
