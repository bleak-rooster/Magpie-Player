import DesignSystem
import MagpieTransfer
import SwiftUI

/// Round 32 C1 (owner, 2026-12-06): Settings › Your settings (plan §7.1, §7.3, D432, D433): the "Share my settings
/// through iCloud" switch (on by default), and "Copy settings from your iPhone" for each other device's snapshot,
/// newest first, each with its device and time; a snapshot from a newer Magpie says so instead of copying. Shown in
/// Settings through the one-line hook `YourSettingsSection()`.
struct YourSettingsSection: View {
    private let transfer: SettingsTransfer
    @State private var offering: SnapshotEntry?

    init(transfer: SettingsTransfer = .shared) { self.transfer = transfer }

    var body: some View {
        @Bindable var transfer = transfer
        Section {
            Toggle(TransferCopy.shareTitle, isOn: $transfer.isSharing)
                .accessibilityIdentifier("settings-share-settings")
            if transfer.listed.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.s) {
                    Image(systemName: "icloud").accessibilityHidden(true)
                    Text(TransferCopy.none)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settings-copy-none")
            }
            ForEach(transfer.listed) { entry in
                row(entry)
            }
        } header: {
            Text(TransferCopy.sectionTitle)
        } footer: {
            Text(TransferCopy.footer)
        }
        .onAppear { transfer.refreshListed() }
        .sheet(item: $offering) { entry in
            SettingsOfferSheet(entry: entry, apply: { transfer.apply(entry) }, close: { offering = nil })
        }
    }

    @ViewBuilder private func row(_ entry: SnapshotEntry) -> some View {
        let device = entry.device ?? .iPhone
        let when = entry.at.map { TransferCopy.fromLine(device, at: $0) }
        if entry.isNewer {
            VStack(alignment: .leading, spacing: 2) {
                Label(TransferCopy.copyTitle(device), systemImage: TransferCopy.symbol(entry.device))
                    .foregroundStyle(.secondary)
                if let when { Text(when).font(.subheadline).foregroundStyle(.secondary) }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
                    Text(TransferCopy.newerVersion)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .frame(minHeight: Tokens.minHitSize, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings-copy-newer")
        } else {
            Button {
                offering = entry
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Label(TransferCopy.copyTitle(device), systemImage: TransferCopy.symbol(entry.device))
                    if let when { Text(when).font(.subheadline).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("settings-copy-from")
        }
    }
}
