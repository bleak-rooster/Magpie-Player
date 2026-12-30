import Foundation

/// Round 48 (owner, 2026-12-30): "Previously I could scroll the full length of lists without any issues." Round 47's
/// fixed ten-row ceiling is gone (D744 supersedes D732): a page is laid out for what the car reports, read at run time
/// (Apple: `CPListTemplate.maximumItemCount` carries the vehicle's own limit). The one safety kept, on the owner's
/// word ("For the risk, make the limit at 10, but in your calculations, include the next and previous buttons"): while
/// the car says it limits lists (`CPLimitableUserInterface.lists`) a page holds at most ten rows, and "More…",
/// "Previous…", "More results…", Newest and note rows all count among the ten. Sections stay as reported.
public enum ListCeiling {
    /// The most rows a page holds while the car limits lists.
    public static let limitedItems = 10

    /// The ceiling a page is laid out for. Never below one row and one section, so a list always shows something and the
    /// pages always end.
    public static func effective(reportedItems: Int, reportedSections: Int, listsLimited: Bool)
        -> (items: Int, sections: Int) {
        let items = max(1, reportedItems)
        return (listsLimited ? min(items, limitedItems) : items, max(1, reportedSections))
    }
}
