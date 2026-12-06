import SwiftUI
import UIKit

@main
struct MagpieApp: App {
    @UIApplicationDelegateAdaptor(MagpieAppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared
    // Round 32 C1 (owner, 2026-12-06, D432, D433): the settings transfer: published while sharing is on, flushed on going
    // to the background, offered once right after the first sign-in.
    @State private var transfer = SettingsTransfer.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        RequestsBackgroundRefresh.register()   // R16: before launch finishes, as BGTaskScheduler requires
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .modifier(SettingsOfferPresenter(transfer: transfer))   // Round 32 C1 (inside the model's environment)
                .environment(model)
                .task { transfer.start() }   // Round 32 C1: once, whichever window comes first
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { transfer.flush() }   // Round 32 C1 (D432)
        }
    }
}

/// R1: the system relaunches (or wakes) Magpie when background downloads finish. The fetcher remakes the session so
/// its events arrive, the app stores what came, and then the system is told.
final class MagpieAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        guard identifier == BackgroundAudioFetcher.identifier else { return completionHandler() }
        _ = AppModel.shared   // signs back in, so the downloads manager is there to take the files
        nonisolated(unsafe) let completion = completionHandler
        BackgroundAudioFetcher.shared.handleEvents { completion() }
    }
}
