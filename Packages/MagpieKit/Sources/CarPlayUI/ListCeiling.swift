import Foundation

/// Round 47 (owner, 2026-12-29): "On some CarPlay setups you can't scroll more than 10 items. It should be that you
/// should always be able to scroll more, even in iOS 26." A head unit can show fewer rows than
/// `CPListTemplate.maximumItemCount` reports (while it limits lists, `CPLimitableUserInterface.lists`, or with no flag
/// at all), and CarPlay discards what is past the cut, so "More…" went with it. A page therefore holds at most ten rows
/// and ten sections, always (D732, fix round 1 I1: the owner said "always"); a car that reports fewer wins.
public enum ListCeiling {
    /// The most rows (and sections) a page holds.
    public static let items = 10
    public static let sections = 10

    /// The ceiling a page is laid out for: the car's reported maximums, never more than ten. Never below one row and
    /// one section, so a list always shows something and the pages always end.
    public static func effective(reportedItems: Int, reportedSections: Int) -> (items: Int, sections: Int) {
        (min(max(1, reportedItems), items), min(max(1, reportedSections), sections))
    }
}
