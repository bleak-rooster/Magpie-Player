import AudioMuseKit
import SwiftUI

/// Round 41 A2 (owner, 2026-12-16; D605–D607): the words of Settings › AudioMuse-AI (final, plan §4). Named only here and
/// on the row (a settings screen naming the connection it sets up).
enum AudioMuseCopy {
    static let title = "AudioMuse-AI"
    static let symbol = "waveform.badge.magnifyingglass"
    static let intro = "Finds songs that sound alike in your own library, for suggestions under playlists, smart playlists and music that keeps playing."
    static let footer = "An ordinary account is enough; it doesn't need to be an administrator. Leave the username and password empty if yours has no sign-in."
    static let connectButton = "Test and connect"
    static let testing = "Testing…"
    static let disconnect = "Disconnect"
    static let connected = "Connected"
    static let notListenedYet = "Connected, but it hasn't listened to your music yet. Suggestions appear once it has."
    static let unknownSongs = "Connected, but it doesn't know the songs we tried. It may still be listening, or be set up for another music server."
    static let aurralOnly = "This works with a Navidrome library. You're playing from Aurral."
    /// Not in the plan's list: offline and not yet connected, the form is hidden and this says why.
    static let offline = "You're offline. Connect when you're back online."
    static let rowNotConnected = "Not connected"
    static let rowSignInAgain = "Sign in again"
    static let badLogin = "That username or password didn't work."
    static let needsLogin = "Add your username and password."
    static let notThere = "AudioMuse-AI isn't there. Check the address."
    static let needsSetup = "AudioMuse-AI needs its own setup finished first."
    static let plainHTTPMessage = "Your AudioMuse-AI password will be sent in the clear. Use an https:// address when you can."

    static func rowSummary(connected: Bool, needsSignIn: Bool) -> SettingsSummary {
        if connected && needsSignIn { return SettingsSummary(rowSignInAgain, symbol: "key") }
        return SettingsSummary(connected ? Self.connected : rowNotConnected)
    }

    @MainActor static func rowSummary(_ model: AppModel) -> SettingsSummary {
        rowSummary(connected: model.audioMuseState.connection != nil, needsSignIn: model.audioMuseNeedsSignIn)
    }

    /// What the page says about a connection that works.
    static func connectedWords(_ finding: AudioMuseFinding) -> String {
        switch finding {
        case .listening: connected
        case .notListenedYet: notListenedYet
        case .unknownSongs: unknownSongs
        }
    }

    /// `filledIn`: a username and password were typed (a refused one reads differently from a missing one).
    static func message(for error: Error, url: URL, filledIn: Bool) -> String {
        switch error {
        case AudioMuseError.needsSignIn: return filledIn ? badLogin : needsLogin
        case AudioMuseError.notAudioMuse, AudioMuseError.unknownSong: return notThere
        case AudioMuseError.notSetUp: return needsSetup
        case _ where ConnectErrorCopy.isPlainHTTPAnswer(error, url: url): return ConnectErrorCopy.httpsNotAnswering
        case let e as URLError where e.code == .appTransportSecurityRequiresSecureConnection: return ConnectErrorCopy.needsHTTPS
        default: return "Couldn't reach \(ConnectErrorCopy.hostAndPort(url) ?? url.absoluteString)."
        }
    }
}

struct AudioMuseSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isWorking = false
    @State private var error: String?
    @State private var unencrypted: URL?

    private var page: AudioMuseAccess.Page {
        AudioMuseAccess.page(connected: model.audioMuseState.connection != nil, needsSignIn: model.audioMuseNeedsSignIn,
                             aurralOnly: model.isAurralOnly, online: !model.isOffline)
    }

    var body: some View {
        Form {
            Section { Text(AudioMuseCopy.intro).font(.footnote) }
            if model.hubMode != nil {   // Round 43 I3 (D670): the sign-in is on the Magpie server
                HubServiceStatusRow(kind: .audiomuse)
            } else {
            switch page {
            case .aurralOnly:
                Section {
                    Label(AudioMuseCopy.aurralOnly, systemImage: "info.circle").accessibilityIdentifier("audiomuse-aurral-only")
                }
                if model.audioMuseState.connection != nil { disconnectSection }
            case .offline:
                Section { Label(AudioMuseCopy.offline, systemImage: "wifi.slash").accessibilityIdentifier("audiomuse-offline") }
            case .form:
                connectForm
            case .connected:
                connectedSection
                disconnectSection
            }
            }
            // A3 and A4 fill these (smart playlist length; keep playing). Nothing shows for a feature that isn't there.
            SettingsSlots.audioMuseFirst
            SettingsSlots.audioMuseSecond
        }
        .navigationTitle(AudioMuseCopy.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: fillFromSaved)
        .alert(LidarrConnectCopy.plainHTTPTitle, isPresented: Binding(
            get: { unencrypted != nil }, set: { if !$0 { unencrypted = nil } })
        ) {
            Button(LidarrConnectCopy.plainHTTPConfirm, role: .destructive) {
                if let url = unencrypted { model.allowPlainHTTP([url]) }
                unencrypted = nil
                Task { await connect() }
            }
            Button("Cancel", role: .cancel) { unencrypted = nil }
        } message: {
            Text(AudioMuseCopy.plainHTTPMessage + "\n\n" + (unencrypted.map { $0.host ?? $0.absoluteString } ?? ""))
        }
    }

    /// "Sign in again" starts from the saved address and name.
    private func fillFromSaved() {
        guard address.isEmpty, let saved = model.audioMuseState.connection else { return }
        address = saved.base.absoluteString
        username = saved.username
    }

    @ViewBuilder private var connectForm: some View {
        Section {
            if model.audioMuseNeedsSignIn {
                Label(AudioMuseCopy.rowSignInAgain, systemImage: "key").accessibilityIdentifier("audiomuse-sign-in-again")
            }
            TextField("Address", text: $address, prompt: Text("http://192.168.1.20:8000"))
                .textContentType(.URL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityLabel("Address")
                .accessibilityIdentifier("audiomuse-address")
            TextField("Username", text: $username)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("audiomuse-username")
            SecureField("Password", text: $password)
                .textContentType(.password)
                .accessibilityIdentifier("audiomuse-password")
        } footer: {
            Text(AudioMuseCopy.footer)
        }
        if let error {
            Section {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    .accessibilityIdentifier("audiomuse-error")
            }
        }
        Section {
            Button {
                Task { await connect() }
            } label: {
                HStack {
                    Text(isWorking ? AudioMuseCopy.testing : AudioMuseCopy.connectButton)
                    if isWorking { Spacer(); ProgressView() }
                }
            }
            .frame(minHeight: 44)
            .disabled(isWorking || address.trimmingCharacters(in: .whitespaces).isEmpty)
            .accessibilityIdentifier("audiomuse-connect")
        }
    }

    @ViewBuilder private var connectedSection: some View {
        Section {
            if let connection = model.audioMuseState.connection {
                LabeledContent("Address", value: connection.base.absoluteString)
            }
            Label(AudioMuseCopy.connectedWords(model.audioMuseState.finding), systemImage: "checkmark.circle")
                .accessibilityIdentifier("audiomuse-state")
        }
    }

    @ViewBuilder private var disconnectSection: some View {
        Section {
            Button(AudioMuseCopy.disconnect, role: .destructive) { model.disconnectAudioMuse() }
                .frame(minHeight: 44)
                .accessibilityIdentifier("audiomuse-disconnect")
        } footer: {
            Text("Forgets the address and password on \(DeviceCopy.thisIPhone). Nothing in AudioMuse-AI changes."
                 + (model.sharesSignIns ? " " + SignInSharingCopy.disconnectsOthers : ""))
        }
    }

    private func connect() async {
        let url: URL
        switch ServerAddress.check(address) {
        case .url(let parsed): url = parsed
        case .containsCredentials:
            error = LidarrConnectCopy.credentialsInAddress
            return
        case .invalid:
            error = LidarrConnectCopy.invalidAddress(address)
            return
        }
        error = nil
        isWorking = true
        defer { isWorking = false }
        do {
            try await model.connectAudioMuse(base: url, username: username, password: password)
            password = ""
        } catch is PlainHTTPConsentRequired {
            unencrypted = url
        } catch is CancellationError {
            // The owner left: not a failure, nothing to say.
        } catch {
            self.error = AudioMuseCopy.message(for: error, url: url, filledIn: !username.isEmpty && !password.isEmpty)
        }
    }
}

/// Two empty places on the page, for A3 (smart playlist length) and A4 (keep playing). Each shows nothing until its
/// feature exists.
enum SettingsSlots {
    @ViewBuilder static var audioMuseFirst: some View { SmartPlaylistLengthSection() }   // Round 41 A3 (D613)
    @ViewBuilder static var audioMuseSecond: some View { KeepPlayingSection() }   // Round 41 A4 (D615)
}
