import MagpieCore
import SwiftUI
import TVCore

/// Round 32 T2 (owner, 2026-12-06): Library › Finds (plan §5.7, PD16; D470). The Finds library's songs, newest first,
/// each with its state as text and a symbol ("New" until played on this TV, then "N days left"). Play only: keeping a
/// find or letting it go happens on the phone, and the line at the bottom says so. Never counted as a play (D29).
struct TVFindsScreen: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        let library = model.library
        List {
            switch library.finds {
            case .loading:
                TVLoadingView()
            case .failed:
                TVUnreachableView { await library.loadFinds() }
            case .loaded(let rows) where rows.isEmpty:
                TVEmptyView(title: TVFindsCopy.emptyTitle, line: TVFindsCopy.emptyLine, symbol: "record.circle")
            case .loaded(let rows):
                let songs = rows.map(\.song)
                Section {
                    HStack {
                        Text(TVFindsCopy.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button(TVFindsCopy.playAll, systemImage: "play.fill") { TVPlay(model: model).play(songs) }
                            .accessibilityIdentifier("tv-finds-play-all")
                    }
                }
                Section {
                    ForEach(rows.indices, id: \.self) { i in
                        HStack(spacing: 16) {
                            Image(systemName: "record.circle").accessibilityHidden(true)
                            TVSongRow(songs: songs, index: i, status: rows[i].status)
                        }
                    }
                } footer: {
                    Text(TVFindsCopy.keepLine).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 80)
        .navigationTitle(TVFindsCopy.title)
        .accessibilityIdentifier("tv-finds")
        .task { await library.loadFinds() }
    }
}
