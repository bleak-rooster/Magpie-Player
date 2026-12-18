import DesignSystem
import HubKit
import MagpieCore
import SwiftUI

/// Round 43 I2 (owner, 2026-12-18; plan §5 I2 item 1, §6; D658): "Where's your music?" › Magpie server: address,
/// username, password, Sign in. Address rules and consent are Navidrome's (`ServerAddress.check`, ATS first, "This
/// address isn't encrypted." for public plain http, the yes kept per address under `hubPassword`); the password is sent
/// only after the address proved to be a Magpie server.
///
/// `moves`: the device has a direct account's data (Connect after a refused password, or Settings' "Move to a Magpie
/// server", I3): the same form moves instead (§4.9), saying "Checking it's the same music…" and each outcome in §6's words.
struct HubSignInForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    var moves = false
    /// Called once moved or signed in (Settings closes its sheet).
    var onDone: () -> Void = {}

    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var working = false
    @State private var error: String?
    @State private var opensServer = false
    @State private var unencrypted: URL?
    @State private var outcome: HubMoveResult?
    @FocusState private var focus: Field?
    private let themed = Themed()

    private enum Field: Hashable { case address, username, password }

    var body: some View {
        let p = themed.palette
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            Text(HubCopy.heading).font(.headline).accessibilityAddTraits(.isHeader)
            if model.hub.signedOutNotice {
                HubSignedOutNotice()
            }
            if model.isForcedOffline {
                Label(ConnectOfflineCopy.line, systemImage: "wifi.slash")
                    .font(.footnote).foregroundStyle(p.ink2Color)
                    .accessibilityIdentifier("hub-sign-in-offline-mode")
            }
            VStack(spacing: 0) {
                row(HubCopy.address) {
                    TextField(HubCopy.addressPlaceholder, text: $address)
                        .keyboardType(.URL).textContentType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focus, equals: .address).submitLabel(.next).onSubmit { focus = .username }
                        .accessibilityLabel("Magpie server address")
                        .accessibilityIdentifier("hub-address")
                }
                Divider().overlay(p.sepColor)
                row(HubCopy.username) {
                    TextField(HubCopy.username, text: $username)
                        .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focus, equals: .username).submitLabel(.next).onSubmit { focus = .password }
                        .accessibilityIdentifier("hub-username")
                }
                Divider().overlay(p.sepColor)
                row(HubCopy.password) {
                    SecureField(HubCopy.password, text: $password)
                        .textContentType(.password)
                        .focused($focus, equals: .password).submitLabel(.go).onSubmit { Task { await go() } }
                        .accessibilityIdentifier("hub-password")
                }
            }
            .background(p.surfaceColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if let url = ServerAddress.check(address.trimmingCharacters(in: .whitespacesAndNewlines)).url,
               ServerAddress.isUnencryptedPublic(url) {
                Label(HubCopy.plainHTTPTitle, systemImage: "lock.open").font(.footnote).foregroundStyle(p.ink2Color)
                    .accessibilityIdentifier("hub-plain-http")
            }
            Text(HubCopy.footer).font(.footnote).foregroundStyle(p.ink2Color)
            if working, moves {
                Label(HubCopy.checking, systemImage: "magnifyingglass")
                    .font(.callout).foregroundStyle(p.inkColor)
                    .accessibilityIdentifier("hub-move-checking")
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(p.inkColor)
                    .padding(Tokens.Spacing.l)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(p.surfaceColor, in: RoundedRectangle(cornerRadius: Tokens.Radius.card / 2))
                    .accessibilityIdentifier("hub-error")
                if opensServer { openServerButton }
            }
            if let outcome { outcomeView(outcome) }
            Button {
                Task { await go() }
            } label: {
                HStack(spacing: Tokens.Spacing.s) {
                    if working { ProgressView().tint(p.onAccentColor) }
                    Text(working ? (moves ? HubCopy.checking : "Signing in…") : (moves ? HubCopy.moveRow : HubCopy.signIn))
                        .font(.headline)
                }
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(p.onAccentColor)
                .background(p.accentColor, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(working || address.trimmingCharacters(in: .whitespaces).isEmpty
                      || username.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty || outcome == .notTheSame)
            .padding(.top, Tokens.Spacing.m)
            .accessibilityIdentifier("hub-sign-in")
        }
        .onAppear(perform: fillSaved)
        .onChange(of: error) { _, new in if let new { AccessibilityNotification.Announcement(new).post() } }
        .alert(HubCopy.plainHTTPTitle, isPresented: Binding(
            get: { unencrypted != nil }, set: { if !$0 { unencrypted = nil } })
        ) {
            Button(HubCopy.plainHTTPConfirm, role: .destructive) {
                if let url = unencrypted { model.allowHubPassword(url) }
                unencrypted = nil
                Task { await go() }
            }
            .accessibilityIdentifier("hub-plain-http-confirm")
            Button("Cancel", role: .cancel) { unencrypted = nil }
        } message: {
            Text(HubCopy.plainHTTPMessage + "\n\n" + (unencrypted.map { $0.host ?? $0.absoluteString } ?? ""))
        }
    }

    /// The label above the field at accessibility text sizes (as Aurral's form).
    private func row<C: View>(_ label: String, @ViewBuilder _ content: @escaping () -> C) -> some View {
        SignInField(label: label, field: content)
            .padding(.horizontal, Tokens.Spacing.l)
            .frame(minHeight: Tokens.minHitSize + 4)
    }

    private var openServerButton: some View {
        Button {
            if let page = model.hubAccountPage ?? ServerAddress.check(address).url { openURL(page) }
        } label: {
            Label(HubCopy.openServer, systemImage: "safari")
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hub-open-server")
    }

    @ViewBuilder private func outcomeView(_ outcome: HubMoveResult) -> some View {
        let p = themed.palette
        switch outcome {
        case .notTheSame:
            VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                Label(HubCopy.notTheSame(), systemImage: "questionmark.circle")
                    .font(.callout).foregroundStyle(p.inkColor)
                    .accessibilityIdentifier("hub-move-not-the-same")
                Button {
                    Task {
                        await model.startFreshWithHub()
                        self.outcome = nil
                        onDone()
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(HubCopy.startFresh).font(.body.weight(.semibold))
                        Text(HubCopy.startFreshDetail).font(.footnote).foregroundStyle(p.ink2Color)
                    }
                    .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("hub-move-start-fresh")
                Button {
                    Task {
                        await model.stayAsIAm()
                        self.outcome = nil
                    }
                } label: {
                    Text(HubCopy.stayAsIAm).font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hub-move-stay")
            }
        case .moved:
            VStack(alignment: .leading, spacing: 4) {
                ForEach((model.hubMoveNotes ?? HubMoveNotes()).lines, id: \.self) { line in
                    Label(line, systemImage: line == HubCopy.moved ? "checkmark.circle" : "info.circle")
                        .font(.callout).foregroundStyle(p.inkColor)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("hub-move-moved")
        default:
            EmptyView()
        }
    }

    /// After `signed_out` (or a sign-out that kept the address): the address and username as they were.
    private func fillSaved() {
        guard address.isEmpty, let saved = model.hubSavedForm else { return }
        address = saved.address.absoluteString
        username = saved.username
    }

    private func go() async {
        guard !working else { return }
        error = nil
        opensServer = false
        outcome = nil
        focus = nil
        let url: URL
        switch ServerAddress.check(address.trimmingCharacters(in: .whitespacesAndNewlines)) {
        case .url(let parsed): url = parsed
        case .containsCredentials: error = ConnectErrorCopy.credentialsInAddress; return
        case .invalid: error = ConnectErrorCopy.invalidAddress(address); return
        }
        working = true
        defer { working = false }
        if moves {
            let result = await model.moveToHub(address: url, username: username, password: password)
            switch result {
            case .needsConsent(let consent): unencrypted = consent
            case .signInFailed(let message, let opens):
                error = message
                opensServer = opens
            case .couldntCheck: error = HubCopy.couldntCheck
            case .busy: error = HubCopy.moveBusy
            case .offline: error = HubCopy.moveOffline
            case .notTheSame:
                outcome = result
                AccessibilityNotification.Announcement(HubCopy.notTheSame()).post()
            case .moved:
                password = ""
                outcome = result
                AccessibilityNotification.Announcement(HubCopy.moved).post()
                onDone()
            }
            return
        }
        do {
            try await model.signInToHub(address: url, username: username, password: password)
            password = ""
            onDone()
        } catch let consent as PlainHTTPConsentRequired {
            unencrypted = consent.urls.first ?? url
        } catch {
            self.error = Self.message(for: error, address: url)
            opensServer = HubCopy.offersOpenServer(for: error)
        }
    }

    static func message(for error: Error, address: URL) -> String {
        if error is HubError { return HubCopy.message(for: error, address: address) }
        return ConnectErrorCopy.message(for: error)
    }
}
