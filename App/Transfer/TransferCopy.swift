import Foundation
import MagpieTransfer

/// Round 32 C1 (owner, 2026-12-06): the settings transfer's words (plan §7.1, §7.3, §5.10), naming the device a
/// snapshot came from ("your iPhone", "your iPad", through I2's `DeviceCopy`; "another device" when the record doesn't
/// say, fix round 1 review M6). Plain, about music; "iCloud" appears only in Settings, where the switch must name it
/// (D435). Fix round 1 (review I3, controller ruling): the footer and the none line name "your other devices".
enum TransferCopy {
    static let sectionTitle = "Your settings"
    static let shareTitle = "Share my settings through iCloud"
    static let footer = "Your layout, genre groups, sound and look are kept in iCloud so your other devices can copy them. "
        + "Passwords and server addresses never are."
    /// Settings with no snapshot from another device.
    static let none = "No settings from your other devices yet. Open Magpie on another iPhone or iPad signed in to iCloud, "
        + "then try again."
    static let useSettings = "Use Settings"
    static let notNow = "Not Now"
    static let copied = "Settings copied."
    static let done = "Done"
    static let newerVersion = SnapshotCopy.newerVersion
    /// Fix round 1 (security L2): Remove, and its confirmation.
    static let remove = "Remove"
    static let removeTitle = "Remove these settings from iCloud?"
    static let cancel = "Cancel"

    /// Round 33 S1 (owner, 2026-12-08, R1): Replace and Use the settings in iCloud (D500–D503). "iCloud" is named here
    /// as the switch names it, in Settings only (D503); the device through `DeviceCopy` ("this iPhone" / "this iPad").
    static func replaceTitle(_ device: SnapshotDevice) -> String { "Replace iCloud\u{2019}s settings with \(this(device))\u{2019}s" }
    static func replaceConfirmTitle(_ device: SnapshotDevice) -> String { replaceTitle(device) + "?" }
    static let replaceConfirm = "Replace"

    static func replaceMessage(_ device: SnapshotDevice, turnsSharingOn: Bool) -> String {
        "Settings from your other devices leave iCloud, and \(this(device))\u{2019}s take their place. "
            + "Your other devices stay as they are until you copy settings there."
            + (turnsSharingOn ? " This turns on \(shareTitle)." : "")
    }

    static func replaced(_ device: SnapshotDevice) -> String { "iCloud now has \(this(device))\u{2019}s settings." }
    static let useICloud = "Use the settings in iCloud"
    /// Fix round 1 (M3): Replace was confirmed but nothing could be written.
    static let replaceFailed = "Couldn\u{2019}t replace iCloud\u{2019}s settings. Try again in a moment."

    /// "this iPhone" / "this iPad".
    private static func this(_ device: SnapshotDevice) -> String {
        DeviceCopy.words(for: device == .iPad ? .pad : .phone).thisIPhone
    }

    /// The device a snapshot came from: "your iPhone", "your iPad", or "another device" when the record doesn't say.
    static func name(_ device: SnapshotDevice?) -> String {
        switch device {
        case .iPhone: DeviceCopy.words(for: .phone).yourIPhone
        case .iPad: DeviceCopy.words(for: .pad).yourIPhone
        case nil: "another device"
        }
    }

    static func copyTitle(_ device: SnapshotDevice?) -> String { "Copy settings from \(name(device))" }
    static func offerTitle(_ device: SnapshotDevice?) -> String { "Use settings from \(name(device))?" }

    static func offerMessage(_ device: SnapshotDevice?) -> String {
        "Your Home and Library layout, genre groups, sound and look will match \(device == nil ? "that device" : name(device)). "
            + "Downloads and sign-ins here stay as they are."
    }

    /// "From your iPhone · today at 14:02": today and yesterday by name, otherwise the date.
    static func fromLine(_ device: SnapshotDevice?, at date: Date, locale: Locale = .current,
                         timeZone: TimeZone = .current) -> String {
        "From \(name(device)) \u{00B7} \(relativeDate(date, locale: locale, timeZone: timeZone))"
    }

    static func relativeDate(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        let text = formatter.string(from: date)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard calendar.isDateInToday(date) || calendar.isDateInYesterday(date), let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()   // mid-sentence: "today at 14:02"
    }

    /// The symbol for the device a snapshot came from.
    static func symbol(_ device: SnapshotDevice?) -> String {
        switch device {
        case .iPhone: DeviceCopy.words(for: .phone).symbol
        case .iPad: DeviceCopy.words(for: .pad).symbol
        case nil: "icloud"
        }
    }
}
