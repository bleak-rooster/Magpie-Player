import Observation
import SwiftUI

/// Round 32 T2 fix round 1 (I4): one navigation path per tab. A long-press menu's Go to Album and Go to Artist are
/// Buttons that push onto it through `TVNavigator` (a `NavigationLink` inside `.contextMenu` doesn't navigate on tvOS).
@MainActor @Observable
final class TVNavigator {
    var path = NavigationPath()

    func open(_ route: TVRoute) { path.append(route) }
}

/// A tab's navigation stack: its own path, the pages any tab can open, and the navigator in the environment.
struct TVTabStack<Content: View>: View {
    @Environment(TVModel.self) private var model
    @State private var navigator = TVNavigator()
    @ViewBuilder let content: Content

    var body: some View {
        let library = model.library
        NavigationStack(path: $navigator.path) {
            content.tvRoutes()
        }
        .environment(navigator)
        // Fix round 1 (M6): the library's short notice, text plus a symbol, gone after a few seconds.
        .overlay(alignment: .bottom) {
            if let notice = library.notice {
                Label(notice, systemImage: "exclamationmark.circle")
                    .padding(24)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 60)
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(4))
                        if !Task.isCancelled, library.notice == notice { library.notice = nil }
                    }
            }
        }
    }
}
