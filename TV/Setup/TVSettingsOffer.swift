import Foundation
import MagpieTransfer
import SwiftUI
import TVCore

/// Round 32 T4 (owner, 2026-12-06): "Use settings from your iPhone?" (plan §5.3; D481). Shown once right after signing
/// in when an iPhone or iPad left a snapshot, and from Settings › Your settings. Applying replaces the TV's copies of
/// those settings; the TV's sign-in stays its own.
struct TVSettingsOfferView: View {
    @Environment(TVModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let offer: TVSnapshotOffer

    var body: some View {
        VStack(spacing: 32) {
            Text(TVCopy.offerTitle(device: offer.device))
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(TVCopy.offerMessage(device: offer.device))
                .multilineTextAlignment(.center)
            Text(TVCopy.offerFrom(device: offer.device, at: offer.at))
                .foregroundStyle(.secondary)
            HStack(spacing: 40) {
                Button(TVCopy.useSettings) {
                    Task { await model.settings.use(offer) }
                    dismiss()
                }
                .accessibilityIdentifier("tv-offer-use")
                Button(TVCopy.notNow) {
                    model.settings.declineOffer()
                    dismiss()
                }
                .accessibilityIdentifier("tv-offer-not-now")
            }
        }
        .padding(80)
        .frame(maxWidth: 1200)
        .accessibilityIdentifier("tv-settings-offer")
    }
}

/// Round 32 T4: presents the offer `TVSettingsModel.offer` holds (once after signing in). The controller adds
/// `.tvSettingsOffer()` to the signed-in tabs in `TVRootView` (shared file).
struct TVSettingsOfferPresenter: ViewModifier {
    @Environment(TVModel.self) private var model

    func body(content: Content) -> some View {
        @Bindable var settings = model.settings
        content.sheet(item: $settings.offer) { found in
            TVSettingsOfferView(offer: found)
        }
    }
}

extension View {
    func tvSettingsOffer() -> some View { modifier(TVSettingsOfferPresenter()) }
}

extension TVSettingsModel {
    /// Where the TV reads snapshots from: iCloud's key-value store through C1's `SnapshotShelf`
    /// (`TVSettingsCloudSource`, read-only). Fix round 1 (I3), mirroring the phone's `SettingsTransfer.makeLaunchCloud`:
    /// under hosted tests (`XCTestConfigurationFilePath`) and UI tests (`-MagpieTVUITest`) never iCloud, so a test never
    /// reaches it (Settings then says why). `scripts/check-writes.sh` pins this one line (D429) and that nothing under
    /// `TV/` writes to a shelf or the store.
    static func standardSnapshots() -> any TVSnapshotSource {
        let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.arguments.contains("-MagpieTVUITest")
        if testing { return NoSnapshots() }
        return TVSettingsCloudSource(cloud: UbiquitousSettingsCloud())   // Round 32 T4 (D481): read-only on the TV
    }
}
