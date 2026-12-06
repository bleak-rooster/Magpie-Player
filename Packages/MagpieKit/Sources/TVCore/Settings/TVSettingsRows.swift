import Foundation

/// Round 32 T4 (owner, 2026-12-06): Settings' words on the TV, exactly as plan §5.3 and §5.10 write them (D482). Plain,
/// about music; the service is named only on the account row ("Navidrome" or "Aurral library").
public enum TVCopy {
    public static let librariesFooter = "Finds show under Library › Finds and are never counted as plays."
    public static let countPlaysBlocked =
        "Plays on this TV aren’t counted until you choose your Finds library above, or copy settings from your iPhone."
    /// Fix round 1 (M2): the libraries haven't been read yet (the server hasn't answered since signing in).
    public static let countPlaysWaiting = "Plays on this TV are counted once your music server has listed its libraries."
    public static let noSnapshot =
        "No settings from your iPhone yet. Open Magpie on your iPhone signed in to iCloud, then try again."
    /// C1's line for a snapshot from a newer version (plan §7.1).
    public static let newerSnapshot = "These settings come from a newer Magpie. Update Magpie here first."
    public static let signOutTitle = "Sign out of this TV?"
    public static let signOutMessage = "Your music stays on your server and your other devices."
    public static let useSettings = "Use Settings"
    public static let notNow = "Not Now"
    public static let copied = "Settings copied."

    /// "iPhone" or "iPad"; anything else reads as iPhone.
    static func device(_ device: String) -> String { device == "iPad" ? "iPad" : "iPhone" }

    public static func copyTitle(device: String) -> String { "Copy settings from your \(Self.device(device))" }
    public static func offerTitle(device: String) -> String { "Use settings from your \(Self.device(device))?" }
    /// Plan §5.3's TV wording (no downloads on a TV). Fix round 1 (M4): only what the TV uses: no "sound and look"
    /// (nothing on the TV reads ReplayGain or the look yet); its streaming quality instead.
    public static func offerMessage(device: String) -> String {
        "Your Home and Library layout, genre groups and streaming quality will match your \(Self.device(device)). "
            + "Your sign-in here stays as it is."
    }

    /// "From your iPhone · today at 14:02".
    public static func offerFrom(device: String, at: Date, now: Date = .now, calendar: Calendar = .current,
                                 locale: Locale = .current) -> String {
        let time = at.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
        let day: String
        if calendar.isDate(at, inSameDayAs: now) {
            day = "today at \(time)"
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(at, inSameDayAs: yesterday) {
            day = "yesterday at \(time)"
        } else {
            day = at.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
        }
        return "From your \(Self.device(device)) · \(day)"
    }
}

/// Round 32 T4 (owner, 2026-12-06): Settings › Count plays (plan §5.10, PD17; D478). With several libraries and the Finds
/// library unknown the switch shows off and can't be changed, and a line with a symbol says why.
public struct TVCountPlaysRow: Equatable, Sendable {
    public var isOn: Bool
    public var isEnabled: Bool
    public var line: String?
    public var symbol: String?

    public init(rule: TVPlaysRule) {
        switch rule.blocked {
        case .findsLibraryUnknown:
            isOn = false; isEnabled = false
            line = TVCopy.countPlaysBlocked; symbol = "exclamationmark.circle"
        case .librariesUnknown:
            isOn = false; isEnabled = false
            line = TVCopy.countPlaysWaiting; symbol = "clock"
        case .off, nil:
            isOn = rule.countPlays; isEnabled = true; line = nil; symbol = nil
        }
    }

    /// The row's value as text (state is never shape alone).
    public var value: String { isOn ? "On" : "Off" }
}

/// Round 32 T4 (owner, 2026-12-06): Settings › Your settings (plan §5.10; D481). Without a snapshot it says why and has
/// nothing to press (no dead buttons).
public struct TVCopySettingsRow: Sendable {
    public var title: String
    public var canCopy: Bool
    public var line: String?
    public var offer: TVSnapshotOffer?

    public init(lookup: TVSnapshotLookup) {
        switch lookup {
        case .none:
            title = TVCopy.copyTitle(device: "iPhone"); canCopy = false; line = TVCopy.noSnapshot; offer = nil
        case .newer(let device):
            title = TVCopy.copyTitle(device: device); canCopy = false; line = TVCopy.newerSnapshot; offer = nil
        case .offer(let found):
            title = TVCopy.copyTitle(device: found.device); canCopy = true; line = nil; offer = found
        }
    }
}
