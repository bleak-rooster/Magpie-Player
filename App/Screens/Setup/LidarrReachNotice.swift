import SwiftUI

/// Round 34 L1 (D540): why the connected Lidarr hasn't been read on this device, in text with a symbol, and the fix's
/// button where there is one: Allow This Address (the same question as the Lidarr page's), the Navidrome page (its Local
/// Network rows), Connect Lidarr again, or Try Again. Shown on the Finds page and the Lidarr page.
struct LidarrReachNotice: View {
    @Environment(AppModel.self) private var model
    let reach: LidarrReach
    @State private var asksConsent = false
    @State private var showsConnect = false

    var body: some View {
        Label(LidarrReachCopy.line(reach), systemImage: LidarrReachCopy.symbol(reach))
            .accessibilityIdentifier("lidarr-reach-notice")
        if let action = LidarrReachCopy.action(reach) {
            switch reach {
            case .localNetworkOff:
                NavigationLink(value: SettingsPage.account) { Text(action) }
                    .accessibilityIdentifier("lidarr-reach-action")
            default:
                // Fix round 1 (M5): Try Again says it's reading, and can't be tapped again, while its read runs.
                let retrying = reach.retries && model.isRetryingLidarr
                Button(retrying ? LidarrReachCopy.retrying : action) { act() }
                    .disabled(retrying)
                    .accessibilityIdentifier("lidarr-reach-action")
                    .alert(LidarrConnectCopy.plainHTTPTitle, isPresented: $asksConsent) {
                        Button(LidarrConnectCopy.plainHTTPConfirm, role: .destructive) {
                            model.allowLidarrAddress()   // rebuilds the runner, which reads Lidarr
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(LidarrConnectCopy.plainHTTPMessage + "\n\n" + (model.lidarr.map { $0.base.host ?? $0.base.absoluteString } ?? ""))
                    }
                    .sheet(isPresented: $showsConnect) { ConnectLidarrView() }
            }
        }
    }

    private func act() {
        switch reach {
        case .needsAllow: asksConsent = true
        case .keyRejected: showsConnect = true
        case .notAnswering, .foldersUnread: model.retryLidarrRead()
        case .read, .reading, .offline, .localNetworkOff: break
        }
    }
}

/// Round 34 L1 (D541, D542): where the Lidarr page should take you when it next shows: the Finds page's "Go to Settings ›
/// Lidarr" goes back to it at the step left. One per app (Settings shows one Lidarr page at a time). Read once when the
/// Lidarr page appears, so it isn't observed (fix round 1, M3).
@MainActor final class LidarrPageFocus {
    enum Target: Hashable { case allowChanges, setUp }

    static let shared = LidarrPageFocus()
    var target: Target?
}
