import SwiftUI

/// Round 32 T1 (owner, 2026-12-06): the Apple TV app (PD9; D458). One model for the app's life.
@main
struct MagpieTVApp: App {
    @State private var model = TVModel.launch()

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
