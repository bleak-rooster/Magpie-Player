import Foundation
import MagpieTransfer

/// Round 32 C1 (owner, 2026-12-06): the settings transfer's words (plan §7.1, §7.3, §5.10), naming the device a
/// snapshot came from ("your iPhone", "your iPad"). Plain, about music; "iCloud" appears only in Settings, where the
/// switch must name it (D435).
enum TransferCopy {
    static let sectionTitle = "Your settings"
    static let shareTitle = "Share my settings through iCloud"
    static let footer = "Your layout, genre groups, sound and look are kept in iCloud so your iPad or TV can copy them. "
        + "Passwords and server addresses never are."
    /// §5.10: Settings with no snapshot from another device.
    static let none = "No settings from your iPhone yet. Open Magpie on your iPhone signed in to iCloud, then try again."
    static let useSettings = "Use Settings"
    static let notNow = "Not Now"
    static let copied = "Settings copied."
    static let done = "Done"
    static let newerVersion = SnapshotCopy.newerVersion

    static func name(_ device: SnapshotDevice) -> String {
        switch device {
        case .iPhone: "your iPhone"
        case .iPad: "your iPad"
        }
    }

    static func copyTitle(_ device: SnapshotDevice) -> String { "Copy settings from \(name(device))" }
    static func offerTitle(_ device: SnapshotDevice) -> String { "Use settings from \(name(device))?" }

    static func offerMessage(_ device: SnapshotDevice) -> String {
        "Your Home and Library layout, genre groups, sound and look will match \(name(device)). "
            + "Downloads and sign-ins here stay as they are."
    }

    /// "From your iPhone · today at 14:02": today and yesterday by name, otherwise the date.
    static func fromLine(_ device: SnapshotDevice, at date: Date, locale: Locale = .current,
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
        device == .iPad ? "ipad" : "iphone"
    }
}
