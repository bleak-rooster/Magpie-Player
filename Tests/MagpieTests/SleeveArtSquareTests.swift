import DesignSystem
import SwiftUI
import Testing
import UIKit

/// Round 35 I2 review M1 (owner, 2026-12-11: "The album art is overlapping the content on the right", D551): a sleeve
/// is square whatever the picture's shape. `SleeveArt` without a side (Now Playing's cover) once reported the filled
/// picture's own size, so a wide cover came out wider than its square and spilled over whatever sat beside it. Every
/// caller now gets the square it is offered; a fixed side stays that side.
@MainActor @Suite struct SleeveArtSquareTests {
    private static func picture(_ width: CGFloat, _ height: CGFloat) -> Image {
        Image(uiImage: UIGraphicsImageRenderer(size: CGSize(width: width, height: height)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        })
    }

    private static func size(_ view: some View, in proposal: CGSize) -> CGSize {
        let host = UIHostingController(rootView: view)
        return host.sizeThatFits(in: proposal)
    }

    @Test(arguments: [(1200.0, 675.0, "wide"), (600.0, 900.0, "tall"), (600.0, 600.0, "square")])
    func noSideIsTheProposedSquare(width: Double, height: Double, shape: String) {
        let art = SleeveArt(image: Self.picture(width, height), side: nil)
        for proposal in [CGSize(width: 300, height: 300), CGSize(width: 542, height: 542), CGSize(width: 375, height: 600),
                         CGSize(width: 900, height: 500)] {
            let side = min(proposal.width, proposal.height)
            let got = Self.size(art, in: proposal)
            #expect(abs(got.width - side) < 0.5 && abs(got.height - side) < 0.5,
                    "a \(shape) cover in \(proposal) is \(got), not \(side) square")
        }
    }

    @Test(arguments: [(1200.0, 675.0), (600.0, 900.0)])
    func aFixedSideStaysThatSide(width: Double, height: Double) {
        let got = Self.size(SleeveArt(image: Self.picture(width, height), side: 48), in: CGSize(width: 300, height: 300))
        #expect(got == CGSize(width: 48, height: 48), "\(got)")
    }
}
