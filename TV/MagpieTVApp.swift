import SwiftUI

/// Round 32 T1 (owner, 2026-12-06): the Apple TV app (PD9; D458). One model for the app's life.
@main
struct MagpieTVApp: App {
    @State private var model: TVModel

    init() {
        // Round 32 TV security fix round (H1; D454): nothing URLSession's shared cache sees reaches the disk (covers
        // never go through it — `TVArtworkLoader` — and this keeps anything else off the disk too).
        URLCache.shared = URLCache(memoryCapacity: 4_000_000, diskCapacity: 0)
        _model = State(initialValue: TVModel.launch())
    }

    var body: some Scene {
        WindowGroup {
            TVRootView()
                .environment(model)
        }
    }
}

extension TVModel {
    /// The model the app runs on. UI tests (`-MagpieTVUITest`) start signed out with their own settings domain and
    /// Keychain service, so a test never meets (or leaves) a real sign-in.
    static func launch() -> TVModel {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-MagpieTVUITest") {
            let suite = "com.bleak-rooster.magpie.tv.uitest"
            UserDefaults().removePersistentDomain(forName: suite)
            let store = TVSessionStore(keychain: .init(service: "com.bleak-rooster.magpie.tv.uitest.session"))
            try? store.clear()   // R32T01 fix round 1 (M5): a test leftover; the test starts signed out either way.
            return TVModel(store: store, defaults: UserDefaults(suiteName: suite) ?? .standard)
        }
        #endif
        return TVModel()
    }
}
