import DesignSystem
import MagpieTransfer
import SwiftUI

/// Round 33 S1 (owner, 2026-12-08, R1): the two rows in Settings › Your settings that act on iCloud as a whole
/// (`SettingsTransfer+Replace.swift`, D500–D503), shown in the section through one hook line.
///
/// - "Use the settings in iCloud" opens the newest usable snapshot from another device in C1's offer sheet (which
///   names the device and the time). Hidden with none listed (the section's none line says so); only a newer Magpie's
///   listed: the row says so instead of being a button.
/// - "Replace iCloud's settings with this iPhone's" asks first (saying it turns sharing on when it is off), then
///   publishes this device's settings and takes the others out of iCloud. Hidden signed out (nothing to publish).
struct ICloudSettingsActions: View {
    static let useIdentifier = "settings-use-icloud"
    static let newerIdentifier = "settings-use-icloud-newer"
    static let replaceIdentifier = "settings-replace-icloud"
    static let replacedIdentifier = "settings-replaced"
    static let replaceFailedIdentifier = "settings-replace-failed"

    /// Fix round 1 (M3, M4): how the last confirmed Replace ended, with what sharing and the listing were then. The line
    /// shows only while both still are (`shown`), so it never outlives the truth.
    struct Outcome: Equatable {
        let replaced: Bool
        let sharing: Bool
        let listed: [String]

        /// The outcome to show now: nil once sharing or the listing has changed since.
        static func shown(_ outcome: Outcome?, sharing: Bool, listed: [SnapshotEntry]) -> Outcome? {
            guard let outcome, outcome.sharing == sharing, outcome.listed == listed.map(\.id) else { return nil }
            return outcome
        }
    }

    let transfer: SettingsTransfer
    /// The section's offer sheet (shared with the per-device rows).
    @Binding var offering: SnapshotEntry?
    @State private var confirming = false
    @State private var working = false
    @State private var outcome: Outcome?

    var body: some View {
        switch transfer.inICloud {
        case .nothing:
            EmptyView()
        case .newerOnly:
            VStack(alignment: .leading, spacing: 2) {
                Label(TransferCopy.useICloud, systemImage: "icloud.and.arrow.down")
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
                    Text(TransferCopy.newerVersion)
                }
                .font(.subheadline)
            }
            .foregroundStyle(.secondary)
            .frame(minHeight: Tokens.minHitSize, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(Self.newerIdentifier)
        case .newest:
            Button {
                Task {
                    working = true
                    offering = await transfer.newestInICloud()
                    working = false
                }
            } label: {
                Label(TransferCopy.useICloud, systemImage: "icloud.and.arrow.down")
                    .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .disabled(working)
            .accessibilityIdentifier(Self.useIdentifier)
        }
        if transfer.canReplaceICloud {
            Button {
                confirming = true
            } label: {
                Label(TransferCopy.replaceTitle(transfer.device), systemImage: "icloud.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .disabled(working)
            .accessibilityIdentifier(Self.replaceIdentifier)
            .confirmationDialog(TransferCopy.replaceConfirmTitle(transfer.device), isPresented: $confirming,
                                titleVisibility: .visible) {
                Button(TransferCopy.replaceConfirm, role: .destructive) { replace() }
                Button(TransferCopy.cancel, role: .cancel) {}
            } message: {
                Text(TransferCopy.replaceMessage(transfer.device, turnsSharingOn: transfer.replaceTurnsSharingOn))
            }
            if let shown = Outcome.shown(outcome, sharing: transfer.isSharing, listed: transfer.listed) {
                Label(shown.replaced ? TransferCopy.replaced(transfer.device) : TransferCopy.replaceFailed,
                      systemImage: shown.replaced ? "checkmark.circle" : "exclamationmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier(shown.replaced ? Self.replacedIdentifier : Self.replaceFailedIdentifier)
            }
        }
    }

    private func replace() {
        working = true
        outcome = nil
        Task {
            let done = await transfer.replaceICloud()
            working = false
            outcome = Outcome(replaced: done, sharing: transfer.isSharing, listed: transfer.listed.map(\.id))
            let words = done ? TransferCopy.replaced(transfer.device) : TransferCopy.replaceFailed
            AccessibilityNotification.Announcement(words).post()
        }
    }
}
