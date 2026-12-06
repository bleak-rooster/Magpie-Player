import DesignSystem
import MagpieTransfer
import SwiftUI

/// Round 32 C1 (owner, 2026-12-06): "Use settings from your iPhone?" (plan §7.1, D433): the same sheet right after the
/// first sign-in and from Settings › Your settings. Use Settings applies the snapshot (it replaces those settings here)
/// and says "Settings copied."; Not Now leaves everything as it is.
struct SettingsOfferSheet: View {
    let entry: SnapshotEntry
    let apply: () -> Void
    let close: () -> Void
    @State private var copied = false

    var body: some View {
        let device = entry.device ?? .iPhone
        ScrollView {
            VStack(spacing: Tokens.Spacing.l) {
                Image(systemName: TransferCopy.symbol(entry.device))
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(TransferCopy.offerTitle(device))
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("settings-offer-title")
                Text(TransferCopy.offerMessage(device))
                    .multilineTextAlignment(.center)
                if let at = entry.at {
                    Text(TransferCopy.fromLine(device, at: at))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                if copied {
                    Label(TransferCopy.copied, systemImage: "checkmark.circle")
                        .font(.headline)
                        .accessibilityIdentifier("settings-offer-copied")
                    Button(TransferCopy.done, action: close)
                        .buttonStyle(.borderedProminent)
                        .frame(minHeight: Tokens.minHitSize)
                        .accessibilityIdentifier("settings-offer-done")
                } else {
                    Button {
                        apply()
                        copied = true
                        AccessibilityNotification.Announcement(TransferCopy.copied).post()
                    } label: {
                        Text(TransferCopy.useSettings).frame(maxWidth: .infinity, minHeight: Tokens.minHitSize)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("settings-offer-use")
                    Button(action: close) {
                        Text(TransferCopy.notNow).frame(maxWidth: .infinity, minHeight: Tokens.minHitSize)
                    }
                    .accessibilityIdentifier("settings-offer-not-now")
                }
            }
            .padding(Tokens.Spacing.l)
        }
        .presentationDetents([.medium, .large])
    }
}

/// Round 32 C1 (D433): shows the transfer's offer (right after the first sign-in) over the app. Every window has one;
/// the first to see the offer shows it.
struct SettingsOfferPresenter: ViewModifier {
    let transfer: SettingsTransfer
    @State private var window = UUID()

    func body(content: Content) -> some View {
        content
            .onChange(of: transfer.offer?.id, initial: true) { _, offer in
                if offer != nil, transfer.offerWindow == nil { transfer.offerWindow = window }
            }
            .sheet(isPresented: Binding(get: { transfer.offer != nil && transfer.offerWindow == window },
                                        set: { if !$0 { transfer.dismissOffer() } })) {
                if let offer = transfer.offer {
                    SettingsOfferSheet(entry: offer.entry, apply: { transfer.apply(offer.entry) },
                                       close: { transfer.dismissOffer() })
                }
            }
    }
}
