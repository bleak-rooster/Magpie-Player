import SwiftUI
import TVCore

/// Round 32 T1 (owner, 2026-12-06): the TV's typed sign-in (plan §5.3, PD18; D458, D460, D461): Navidrome or the
/// Aurral library (R29 E1), the address, username and password; the phone's words and consent gate. Nothing is saved
/// until the server takes the sign-in; a public plain-http address asks before anything is sent.
struct TVSignInView: View {
    @Environment(TVModel.self) private var model
    @State private var source: TVLibrarySource = .navidrome
    /// Round 43 I4 (D676): the picker's choice; Magpie server swaps the fields for its own form.
    @State private var choice: TVSignInChoice = .navidrome
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isSigningIn = false
    @State private var error: String?
    /// Plain-http public addresses waiting for "Send Anyway".
    @State private var unencrypted: [URL] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                Text(choice == .magpieServer ? TVHubCopy.heading : "Sign in to your music server")
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                row("Your library from") {
                    Picker("Your library from", selection: $choice) {
                        ForEach(TVSignInChoice.allCases, id: \.self) { Text($0.title).tag($0) }   // Round 43 I4
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("tv-sign-in-source")
                }
                .onChange(of: choice) { _, new in if let picked = new.source { source = picked } }
                if choice == .magpieServer {   // Round 43 I4 (D676): the Magpie server's own form
                    Text(TVHubCopy.firstRunLine).font(.headline).foregroundStyle(.secondary)
                    TVHubSignInFields(mode: .firstRun)
                } else {
                    row("Server address") {
                        TextField("https://music.example", text: $address)
                            .textContentType(.URL)
                            .keyboardType(.URL)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .accessibilityLabel("Server address")
                            .accessibilityIdentifier("tv-sign-in-address")
                    }
                    row("Username") {
                        TextField("Username", text: $username)
                            .textContentType(.username)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .accessibilityIdentifier("tv-sign-in-username")
                    }
                    row("Password") {
                        SecureField("Password", text: $password)
                            .textContentType(.password)
                            .accessibilityIdentifier("tv-sign-in-password")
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
                        .accessibilityIdentifier("tv-sign-in-button")
                    }
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .accessibilityIdentifier("tv-sign-in-error")
                    }
                }   // Round 43 I4 end
                Label("Tip: your iPhone can type for you — a prompt appears on it when a field is chosen.",
                      systemImage: "iphone")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 60)
        }
        // Round 32 TV security fix round (H2; D459): a saved sign-in awaiting "Send Anyway" fills in its address and
        // username; the password is typed again, and Sign In asks the plain-http question before anything is sent.
        .onAppear {
            if model.hubState.prefill != nil, model.signInPrefill == nil { choice = .magpieServer }   // Round 43 I4
            guard let prefill = model.signInPrefill, address.isEmpty, username.isEmpty else { return }
            source = prefill.source
            choice = prefill.source == .aurral ? .aurral : .navidrome   // Round 43 I4
            address = prefill.address
            username = prefill.username
        }
        .onChange(of: error) { _, new in
            if let new { AccessibilityNotification.Announcement(new).post() }
        }
        .alert(TVSignInCopy.plainHTTPTitle, isPresented: Binding(
            get: { !unencrypted.isEmpty }, set: { if !$0 { unencrypted = [] } })
        ) {
            Button(TVSignInCopy.plainHTTPConfirm, role: .destructive) {
                model.allowPlainHTTP(unencrypted)
                unencrypted = []
                Task { await signIn() }
            }
            .accessibilityIdentifier("tv-sign-in-plain-http-confirm")
            Button("Cancel", role: .cancel) { unencrypted = [] }
        } message: {
            Text(TVSignInCopy.plainHTTPMessage + "\n\n" + unencrypted.map { $0.host ?? $0.absoluteString }.joined(separator: ", "))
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

    private func signIn() async {
        guard !isSigningIn else { return }
        isSigningIn = true
        defer { isSigningIn = false }
        error = nil
        do {
            try await model.signIn(TVSignInForm(source: source, address: address, username: username, password: password))
        } catch TVSignInError.consentRequired(let urls) {
            unencrypted = urls
        } catch {
            self.error = TVSignInCopy.message(for: error, source: source)
        }
    }
}
