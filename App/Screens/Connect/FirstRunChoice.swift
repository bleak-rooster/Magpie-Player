import DesignSystem
import MagpieCore
import SwiftUI
import UIKit

/// Round 29 E1 (owner, 2026-11-23, Q1; D377): the first screen asks "Where's your music?": **Navidrome** (today's
/// sign-in, unchanged, shown below by default so nothing moves for it) or **Aurral** (address, username, password: D72's
/// sign-in and D74's consents; Aurral 3 or later). Each choice is one row with its own line and a checkmark when chosen
/// (text plus a symbol), 44 pt or taller, read by VoiceOver as one button with its state.
enum FirstRunSource: String, CaseIterable, Hashable {
    case navidrome, aurral
    case hub   // Round 43 I2 (D658): a Magpie server (identifier `first-run-hub`)

    var title: String {
        switch self {
        case .navidrome: FirstRunCopy.navidrome
        case .aurral: FirstRunCopy.aurral
        case .hub: HubCopy.rowTitle
        }
    }
    var detail: String {
        switch self {
        case .navidrome: FirstRunCopy.navidromeDetail
        case .aurral: FirstRunCopy.aurralDetail
        case .hub: HubCopy.rowDetail
        }
    }
    var symbol: String {
        switch self {
        case .navidrome: "server.rack"
        case .aurral: "sparkles"
        case .hub: UIImage(systemName: HubCopy.symbol) == nil ? HubCopy.fallbackSymbol : HubCopy.symbol
        }
    }
}

struct FirstRunChoiceRows: View {
    @Binding var choice: FirstRunSource
    private let themed = Themed()

    var body: some View {
        let p = themed.palette
        VStack(spacing: 0) {
            ForEach(FirstRunSource.allCases, id: \.self) { source in
                Button { choice = source } label: {
                    HStack(spacing: Tokens.Spacing.m) {
                        Image(systemName: source.symbol).foregroundStyle(p.accentInkColor).frame(width: 24)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.title).font(.body.weight(.semibold))
                            Text(source.detail).font(.footnote).foregroundStyle(p.ink2Color)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: choice == source ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(choice == source ? p.accentInkColor : p.ink2Color)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, Tokens.Spacing.l)
                    .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize + 12, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(choice == source ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("first-run-\(source.rawValue)")
                if source != FirstRunSource.allCases.last { Divider().overlay(p.sepColor) }
            }
        }
        .background(p.surfaceColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Round 29 E1 (D377): "Where's your music?" › Aurral: Aurral 3's address, username and password. With an older Aurral
/// it says section 8's line and offers Navidrome; nothing is kept.
struct AurralFirstRunForm: View {
    @Environment(AppModel.self) private var model
    @Binding var choice: FirstRunSource
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isConnecting = false
    @State private var error: String?
    @State private var olderAurral = false
    @State private var unencrypted: URL?
    private let themed = Themed()

    var body: some View {
        let p = themed.palette
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            if model.isForcedOffline {
                // Fix round 1 (design H6): as Navidrome's form says it, signing in turns Offline mode off.
                Label(ConnectOfflineCopy.line, systemImage: "wifi.slash")
                    .font(.footnote).foregroundStyle(p.ink2Color)
                    .accessibilityIdentifier("first-run-aurral-offline-mode")
            }
            VStack(spacing: 0) {
                row("Address") {
                    TextField("http://192.168.1.20:3001", text: $address)
                        .keyboardType(.URL).textContentType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel("Aurral address")
                        .accessibilityIdentifier("first-run-aurral-address")
                }
                Divider().overlay(p.sepColor)
                row("Username") {
                    TextField("Username", text: $username)
                        .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("first-run-aurral-username")
                }
                Divider().overlay(p.sepColor)
                row("Password") {
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .accessibilityIdentifier("first-run-aurral-password")
                }
            }
            .background(p.surfaceColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if let warning = AurralCopy.plainHTTPWarning(ServerAddress.check(address).url) {
                Label(warning, systemImage: "lock.open").font(.footnote).foregroundStyle(p.ink2Color)
                    .accessibilityIdentifier("first-run-aurral-plain-http")
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(p.inkColor)
                    .padding(Tokens.Spacing.l)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(p.surfaceColor, in: RoundedRectangle(cornerRadius: Tokens.Radius.card / 2))
                    .accessibilityIdentifier("first-run-aurral-error")
                if olderAurral {
                    Button("Sign in with Navidrome") { choice = .navidrome }
                        .font(.body.weight(.semibold))
                        .frame(minHeight: Tokens.minHitSize)
                        .accessibilityIdentifier("first-run-use-navidrome")
                }
            }
            Button {
                Task { await signIn() }
            } label: {
                HStack(spacing: Tokens.Spacing.s) {
                    if isConnecting { ProgressView().tint(p.onAccentColor) }
                    Text(isConnecting ? "Connecting…" : "Continue").font(.headline)
                }
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(p.onAccentColor)
                .background(p.accentColor, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isConnecting || address.trimmingCharacters(in: .whitespaces).isEmpty
                      || username.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
            .padding(.top, Tokens.Spacing.m)
            .accessibilityIdentifier("first-run-aurral-continue")
        }
        .onChange(of: error) { _, new in if let new { AccessibilityNotification.Announcement(new).post() } }
        .alert(LidarrConnectCopy.plainHTTPTitle, isPresented: Binding(
            get: { unencrypted != nil }, set: { if !$0 { unencrypted = nil } })
        ) {
            Button(LidarrConnectCopy.plainHTTPConfirm, role: .destructive) {
                if let url = unencrypted { model.allowAurralPassword(url) }
                unencrypted = nil
                Task { await signIn() }
            }
            Button("Cancel", role: .cancel) { unencrypted = nil }
        } message: {
            Text(AurralCopy.plainHTTPMessage + "\n\n" + (unencrypted.map { $0.host ?? $0.absoluteString } ?? ""))
        }
    }

    /// Fix round 1 (design M10): the label above the field at accessibility text sizes.
    private func row<C: View>(_ label: String, @ViewBuilder _ content: @escaping () -> C) -> some View {
        SignInField(label: label, field: content)
            .padding(.horizontal, Tokens.Spacing.l)
            .frame(minHeight: Tokens.minHitSize + 4)
    }

    private func signIn() async {
        guard !isConnecting else { return }
        error = nil
        olderAurral = false
        let url: URL
        switch ServerAddress.check(address.trimmingCharacters(in: .whitespacesAndNewlines)) {
        case .url(let parsed): url = parsed
        case .containsCredentials: error = LidarrConnectCopy.credentialsInAddress; return
        case .invalid: error = LidarrConnectCopy.invalidAddress(address); return
        }
        isConnecting = true
        defer { isConnecting = false }
        do {
            try await model.signInWithAurral(base: url, username: username, password: password)
            password = ""
        } catch is PlainHTTPConsentRequired {
            unencrypted = url
        } catch is AurralOnlyNeedsAurral3 {
            olderAurral = true
            error = FirstRunCopy.olderAurral
        } catch {
            self.error = AurralCopy.message(for: error)
        }
    }
}

/// Round 29 E1 (D379): in place of Home while a switch finishes (now, or one a kill left; before first unlock, until
/// the phone is unlocked). Never the old library. Fix round 1: "Changing where your library plays from…" in the app,
/// "Finishing the switch…" at launch (design M1); a failed step says "Couldn't finish changing your library." with Try
/// Again, which runs the steps again (H1); VoiceOver hears the screen change (H7).
struct FinishingSwitchView: View {
    @Environment(AppModel.self) private var model
    @State private var retrying = false

    var body: some View {
        let source = model.librarySource
        VStack(spacing: Tokens.Spacing.m) {
            if source.switchFailed {
                Label(LibrarySwitchCopy.failed, systemImage: "exclamationmark.triangle")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("library-switch-failed")
                Button {
                    Task {
                        retrying = true
                        defer { retrying = false }
                        await model.retryLibrarySwitch()
                    }
                } label: {
                    Text(LibrarySwitchCopy.tryAgain).frame(minWidth: Tokens.minHitSize, minHeight: Tokens.minHitSize)
                }
                .buttonStyle(.borderedProminent)
                .disabled(retrying)
                .accessibilityIdentifier("library-switch-try-again")
            } else {
                ProgressView()
                Text(LibrarySwitchCopy.finishingText(source.finishingKind)).font(.headline)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("library-switch-finishing")
            }
        }
        .padding(Tokens.Spacing.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { AccessibilityNotification.ScreenChanged().post() }
        .onChange(of: source.switchFailed) { AccessibilityNotification.ScreenChanged().post() }
    }
}
