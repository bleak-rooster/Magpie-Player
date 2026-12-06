import DesignSystem
import MagpieCore
import SwiftUI

/// Round 29 E1 (owner, 2026-11-23, D378): Settings › Navidrome in Aurral only. "Not in use. Your library plays from
/// Aurral." above the Navidrome kept signed in (its addresses, who, and Sign out, which removes only Navidrome: the
/// favourite mirror stops); with none, **Connect Navidrome** (address, username, password), which signs in for the
/// mirror only. Nothing else is ever read from Navidrome here (D380).
struct NavidromeBesideAurralOnly: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var error: String?
    @State private var unencrypted: [URL] = []
    @State private var confirmsSignOut = false

    var body: some View {
        Form {
            if model.isOffline {
                Section { OfflineNotice() }   // fix round 1 (design M3)
            }
            Section {
                Label(LibrarySourceCopy.navidromeNotInUse, systemImage: "info.circle")
                    .accessibilityIdentifier("navidrome-not-in-use")
            }
            SignInSharingSection()   // Round 32 K1 ruling c4 (D436): the Aurral sign-in is shared too
            if let saved = model.librarySource.navidromeBeside {
                Section {
                    ForEach(Array(saved.endpoint.bases.enumerated()), id: \.offset) { index, base in
                        LabeledContent(index == 0 ? "Address" : "Also tries") {
                            AddressValue(value: base.absoluteString, base: base)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    LabeledContent("Signed in as", value: saved.credentials.username)
                }
                FavouriteMirrorWaitingSection()   // Round 29 E3 (D389): favourites not in Navidrome yet
                Section {
                    Button("Sign out", role: .destructive) { confirmsSignOut = true }
                        .accessibilityIdentifier("navidrome-beside-sign-out")
                }
            } else {
                connectForm
            }
        }
        .navigationTitle(SettingsCopy.navidrome)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(AccountCopy.signOutTitle, isPresented: $confirmsSignOut, titleVisibility: .visible) {
            Button(AccountCopy.signOutConfirm, role: .destructive) { model.signOutOfNavidrome() }
                .accessibilityIdentifier("navidrome-beside-sign-out-confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            if model.sharesSignIns { Text(SignInSharingCopy.disconnectsOthers) }   // Round 32 K1 fix round 1 (KM6)
        }
        .alert(ConnectErrorCopy.plainHTTPTitle, isPresented: Binding(
            get: { !unencrypted.isEmpty }, set: { if !$0 { unencrypted = [] } })
        ) {
            Button(ConnectErrorCopy.plainHTTPConfirm, role: .destructive) {
                model.allowPlainHTTP(unencrypted)
                unencrypted = []
                Task { await connect() }
            }
            Button("Cancel", role: .cancel) { unencrypted = [] }
        } message: {
            Text(ConnectErrorCopy.plainHTTPMessage + "\n\n" + unencrypted.map { $0.host ?? $0.absoluteString }.joined(separator: ", "))
        }
    }

    @ViewBuilder private var connectForm: some View {
        Section {
            // Fix round 1 (design M10): each field labelled, the label above it at accessibility text sizes.
            SignInField(label: "Address") {
                TextField("http://192.168.1.20:4533", text: $address)
                    .keyboardType(.URL).textContentType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityLabel("Navidrome address")
                    .accessibilityIdentifier("navidrome-beside-address")
            }
            SignInField(label: "Username") {
                TextField("Username", text: $username)
                    .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("navidrome-beside-username")
            }
            SignInField(label: "Password") {
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .accessibilityIdentifier("navidrome-beside-password")
            }
        } footer: {
            Text(LibrarySourceCopy.navidromeBesideFooter)   // fix round 1 (design M9)
        }
        if let error {
            Section {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    .accessibilityIdentifier("navidrome-beside-error")
            }
        }
        Section {
            Button {
                Task { await connect() }
            } label: {
                HStack {
                    Text(LibrarySourceCopy.connectNavidrome)
                    if isWorking { Spacer(); ProgressView() }
                }
            }
            .disabled(isWorking || model.isOffline || address.trimmingCharacters(in: .whitespaces).isEmpty
                      || username.isEmpty || password.isEmpty)
            .accessibilityIdentifier("navidrome-beside-connect")
            if model.isOffline {
                Label(LibrarySourceCopy.needsConnection, systemImage: "wifi.slash")   // fix round 1 (design M3)
            }
        }
    }

    private func connect() async {
        error = nil
        guard case .url(let url) = ServerAddress.check(address.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            error = ConnectErrorCopy.message(for: SignInError.invalidAddress(address))
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            try await model.connectNavidromeBeside(urls: [url], username: username, password: password)
            password = ""
        } catch let consent as PlainHTTPConsentRequired {
            unencrypted = consent.urls
        } catch {
            self.error = ConnectErrorCopy.message(for: error)
        }
    }
}
