import DesignSystem
import SwiftUI

/// Round 29 E2 (carried in from E1's fix round 1, I5; D378): Home in Aurral only when Aurral signed the library out.
/// Home shows its saved shelves (and each section that couldn't be read says so), so E1's page line with **Sign In
/// Again** (`LoadableView`'s failure) never shows there: this line does, above the shelves, until signed in again.
/// Text plus a symbol; the button is 44 pt and opens Settings › Aurral.
struct LibrarySignedOutBanner: View {
    @Environment(AppModel.self) private var model
    private let themed = Themed()

    var body: some View {
        if model.homeShowsSignedOutBanner {   // fix round 1 (M2): not while Home's own failure offers it
            VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                Label(BrowseErrorCopy.signedOut, systemImage: AurralModeCopy.signedOutSymbol)
                    .font(.subheadline).foregroundStyle(themed.palette.inkColor)
                    .fixedSize(horizontal: false, vertical: true)
                SignInAgainAction()
                    .frame(minHeight: Tokens.minHitSize)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home-library-signed-out")
        }
    }
}
