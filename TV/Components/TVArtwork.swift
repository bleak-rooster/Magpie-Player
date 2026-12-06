import SwiftUI
import TVCore
import UIKit

/// Round 32 T2 (owner, 2026-12-06): a cover or artist picture from the music server. A symbol stands in while it loads
/// or when there is none.
/// Round 32 TV security fix round (H1; D454): through `TVArtworkLoader` (memory only, an ephemeral session with no URL
/// cache or cookies), never `AsyncImage`: a cover URL carries the sign-in and must not reach the disk.
struct TVArtwork: View {
    let coverId: String?
    let size: CGFloat
    var symbol = "music.note"
    var round = false

    var body: some View {
        TVCover(coverId: coverId, pixelSize: Int(size * 2)) { image in
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: symbol).font(.system(size: size / 4)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 12)))
        .accessibilityHidden(true)
    }
}

/// Round 32 TV security fix round (H1): hands `content` the cover once `TVArtworkLoader` has it (nil until then, and
/// signed out). Loads again when the cover, the size or the session changes.
struct TVCover<Content: View>: View {
    let coverId: String?
    let pixelSize: Int
    @ViewBuilder let content: (UIImage?) -> Content
    @State private var image: UIImage?

    var body: some View {
        let loader = TVArtworkLoader.shared
        content(image)
            .task(id: "\(loader.generation)|\(coverId ?? "")@\(pixelSize)") {
                image = nil   // never another cover's picture while this one loads
                guard let coverId else { return }
                image = await loader.image(coverId, pixelSize: pixelSize)
            }
    }
}
