import SwiftUI
import TVCore

/// Round 32 T2 (owner, 2026-12-06): a cover or artist picture from the music server, held in memory and the purgeable
/// Caches only (PD12: `AsyncImage` through the shared URL cache; the phone's disk cache isn't compiled into the TV).
/// A symbol stands in while it loads or when there is none.
struct TVArtwork: View {
    @Environment(TVModel.self) private var model
    let coverId: String?
    let size: CGFloat
    var symbol = "music.note"
    var round = false

    var body: some View {
        AsyncImage(url: model.library.coverURL(coverId, size: Int(size * 2))) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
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
