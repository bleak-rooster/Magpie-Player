import SwiftUI

/// Square art (the sleeve): music you own. Takes already-loaded art; no networking here.
public struct SleeveArt: View {
    private let image: Image?
    private let placeholder: Color
    private let side: CGFloat?
    private let saturation: Double
    @Environment(\.magpieTheme) private var theme

    public init(image: Image? = nil, placeholder: Color = .gray.opacity(0.35), side: CGFloat? = nil, saturation: Double = 1) {
        self.image = image; self.placeholder = placeholder; self.side = side; self.saturation = saturation
    }

    public var body: some View {
        let radius = side.map(Tokens.Radius.art(forSide:)) ?? Tokens.Radius.art
        // Round 35 I2 review M1 (owner, 2026-12-11: "The album art is overlapping the content on the right", D551): the
        // picture is an overlay on the square placeholder, so the sleeve reports the square it is offered whatever the
        // picture's shape (in a ZStack a wide cover's fill made the sleeve itself wide, spilling over its neighbours when
        // no side was given), and the clip and outline below fall on that square. A square picture draws as before.
        placeholder
            .overlay { if let image { image.resizable().scaledToFill() } }
            .aspectRatio(1, contentMode: .fit)
            .frame(width: side, height: side)
            .saturation(saturation)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            // Review M4: taps too. A clip trims only what is drawn; the filled picture's overflow still took touches
            // beside the sleeve (in landscape Now Playing, the Lyrics button within a wide cover's overflow never answered).
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.black.opacity(0.06)))
            .accessibilityHidden(true)
    }
}

#Preview("SleeveArt") {
    HStack { SleeveArt(placeholder: .orange, side: 48); SleeveArt(placeholder: .indigo, side: 96) }.padding()
}
