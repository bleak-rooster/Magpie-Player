#if os(iOS) && canImport(CarPlay)
import CarPlay
import MagpieCore

// Round 47 (owner, 2026-12-29): "On some CarPlay setups you can't scroll more than 10 items. It should be that you
// should always be able to scroll more, even in iOS 26." Round 48 (owner, 2026-12-30): "Previously I could scroll the
// full length of lists without any issues." The ceiling is what the car reports, at run time; only while the car
// limits lists (`.lists`) is a page held to ten rows, buttons counted (D744, `ListCeiling`, superseding D732). A list on
// screen is re-laid out when the car's limits change (D733); the car's Search ends with "More results…" (D734, in
// `searchTemplate`). CarPlayController.swift only calls `installListCeiling` (init), `limitsChanged` (the session
// delegate) and reads `reshapeAtOnce` in `apply`.
extension CarPlayController {
    /// `listLimits` is the car's reported maximums under `ListCeiling` (ten rows at most only while `.lists` is set).
    func installListCeiling() {
        listLimits = { [weak self] in
            guard let self else { return (12, 12) }
            let reported = self.reportedListLimits()
            return ListCeiling.effective(reportedItems: reported.items, reportedSections: reported.sections,
                                         listsLimited: self.listsLimited)
        }
        logLimits("connect", keyboardLimited: keyboardLimited)
    }

    /// The car's limits changed (either flag, or the numbers it reports). Lists are laid out again for the new ceiling:
    /// every A–Z list and page as before (`reloadAZLists`), and a list on screen that the ceiling would now cut is
    /// rebuilt at once around its first row (D733), also when only the flag moved and the reported numbers didn't; a list that still fits keeps its shape. Home is laid out again
    /// when the ceiling it was sized for is no longer the one in force.
    func limitsChanged(listsLimited limited: Bool, keyboardLimited keyboard: Bool) {
        listsLimited = limited
        logLimits("change", keyboardLimited: keyboard)
        let now = listLimits()
        for binding in bindings.values {
            // Fix round 1 (M1): assigned for every list, so a flag left from an earlier change goes when the list fits.
            let rows = binding.shown.reduce(0) { $0 + $1.rows.count }
            binding.reshapeAtOnce = isVisible(binding.template) && !binding.isPlaceholder
                && (rows > now.items || binding.shown.count > now.sections)
        }
        reloadAZLists()   // Y2: the car's list limits may have changed with it
        if home?.limits ?? (0, 0) != now { loadCustomHome() }
    }

    /// Round 47 (D735), round 48 (D744): what the car reports and the ceiling used, so the owner's report shows what a real car does.
    /// Numbers and two flags only.
    func logLimits(_ moment: String, keyboardLimited keyboard: Bool) {
        let reported = reportedListLimits(), used = listLimits()
        Log.logger("carplay").info("""
            list limits (\(moment, privacy: .public)): reported items \(reported.items, privacy: .public) \
            sections \(reported.sections, privacy: .public); lists limited \(self.listsLimited, privacy: .public), \
            keyboard limited \(keyboard, privacy: .public); using items \(used.items, privacy: .public) \
            sections \(used.sections, privacy: .public)
            """)
    }
}
#endif
