import DesignSystem
import MagpieTransfer
import SwiftUI

/// Round 32 C1 (owner, 2026-12-06): Settings › Your settings (plan §7.1, §7.3, D432, D433): the "Share my settings
/// through iCloud" switch (on by default), and "Copy settings from your iPhone" for each other device's snapshot,
/// newest first, each with its device and time; a snapshot from a newer Magpie says so instead of copying. Fix round 1
/// (security L2): each one can be removed from iCloud (swipe, or the VoiceOver action), after a confirmation; nothing
/// is ever removed by itself. Shown in Settings through the one-line hook `YourSettingsSection()`. Round 33 S1 (R1,
/// D500–D503): "Use the settings in iCloud" and "Replace iCloud's settings with this iPhone's" (`ICloudSettingsActions`).
struct YourSettingsSection: View {
    static let shareIdentifier = "settings-share-settings"

    private let transfer: SettingsTransfer
    @State private var offering: SnapshotEntry?
    @State private var removing: SnapshotEntry?

    init(transfer: SettingsTransfer = .shared) { self.transfer = transfer }

    /// The switch's binding (the section's own; tests drive it).
    static func shareBinding(_ transfer: SettingsTransfer) -> Binding<Bool> {
        Binding(get: { transfer.isSharing }, set: { transfer.isSharing = $0 })
    }

    var body: some View {
        Section {
            Toggle(TransferCopy.shareTitle, isOn: Self.shareBinding(transfer))
                .accessibilityIdentifier(Self.shareIdentifier)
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
            ICloudSettingsActions(transfer: transfer, offering: $offering)   // Round 33 S1 (D500–D503)
            ForEach(transfer.listed) { entry in
                row(entry)
                    .swipeActions(edge: .trailing) {
                        Button(TransferCopy.remove, role: .destructive) { removing = entry }
                    }
                    .accessibilityAction(named: TransferCopy.remove) { removing = entry }
            }
        } header: {
            Text(TransferCopy.sectionTitle)
        } footer: {
            Text(TransferCopy.footer)
        }
        .task { await transfer.refreshListed() }
        .sheet(item: $offering) { entry in
            SettingsOfferSheet(entry: entry, apply: { await transfer.apply(entry) }, close: { offering = nil })
        }
        .confirmationDialog(TransferCopy.removeTitle, isPresented: Binding(get: { removing != nil },
                                                                         set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { entry in
            Button(TransferCopy.remove, role: .destructive) { transfer.remove(entry) }
            Button(TransferCopy.cancel, role: .cancel) {}
        }
    }

    @ViewBuilder private func row(_ entry: SnapshotEntry) -> some View {
        let device = entry.device
        let when = entry.at.map { TransferCopy.fromLine(device, at: $0) }
        if entry.isNewer {
            VStack(alignment: .leading, spacing: 2) {
                Label(TransferCopy.copyTitle(device), systemImage: TransferCopy.symbol(device))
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
                    Label(TransferCopy.copyTitle(device), systemImage: TransferCopy.symbol(device))
                    if let when { Text(when).font(.subheadline).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, minHeight: Tokens.minHitSize, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("settings-copy-from")
        }
    }
}
