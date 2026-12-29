import Foundation

/// Round 47 (owner, 2026-12-29): "On some CarPlay setups you can't scroll more than 10 items. It should be that you
/// should always be able to scroll more, even in iOS 26." Cars that limit lists (`CPLimitableUserInterface.lists`)
/// can show fewer rows than `CPListTemplate.maximumItemCount` reports, and CarPlay discards what is past the cut, so
/// "More…" went with it. While the car limits lists a page holds at most ten rows (D732).
public enum ListCeiling {
    /// The most rows (and sections) a page holds while the car limits lists.
    public static let limitedItems = 10
    public static let limitedSections = 10

    /// The ceiling a page is laid out for: the car's reported maximums, or at most ten while it limits lists. Never
    /// below one row and one section, so a list always shows something and the pages always end.
    public static func effective(reportedItems: Int, reportedSections: Int, listsLimited: Bool)
        -> (items: Int, sections: Int) {
        let items = max(1, reportedItems), sections = max(1, reportedSections)
        guard listsLimited else { return (items, sections) }
        return (min(items, limitedItems), min(sections, limitedSections))
    }
}
