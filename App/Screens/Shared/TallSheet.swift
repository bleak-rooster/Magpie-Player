import SwiftUI

extension View {
    /// Round 32 I3 (owner, 2026-12-06; iPad design critique M4, D496): a tall sheet (Settings, the Queue, Song info)
    /// opens page-sized in a regular-width window, so its rows' summaries have the width to show at accessibility
    /// sizes instead of truncating in a form-sized card. A compact window (every iPhone) shows it as it always has.
    /// Applied to the sheet's content.
    func tallSheet() -> some View { presentationSizing(.page) }
}
