import Foundation
import UIKit

/// Round 47 R1 (test reliability): the window scene on screen, for a hosted test that puts up its own `UIWindow`.
/// Just after a simulator boots, the app's scene can still be coming to the foreground when the first hosted test
/// runs; taking `connectedScenes.first` then gave a scene that wasn't key-able yet, so `makeKey()` did nothing and the
/// test timed out (AppWindowsTests, 2 of 5 on a fresh boot). Another test may also leave a second window's scene in the
/// background (round 47 A2 fix round 1). So this polls, with a deadline, for a foreground-active `UIWindowScene`; if
/// none comes, it falls back to the first scene so the test fails on its own assertion, not here.
@MainActor
func hostedScene(_ seconds: Double = 10) async throws -> UIWindowScene {
    func scenes() -> [UIWindowScene] { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene } }
    func active() -> UIWindowScene? { scenes().first { $0.activationState == .foregroundActive } }
    if await eventually(seconds, { active() != nil }), let scene = active() { return scene }
    guard let scene = scenes().first else { throw HostedSceneError.noWindowScene }
    return scene
}

/// Round 47 R1: gives the scene a key window back after a test that made its own windows key. The window that was key
/// before, if any; otherwise (just after a fresh boot nothing may have been key yet) a visible window of the scene,
/// so later hosted tests in the same run don't start with no key window at all. Call it after hiding the test's own
/// windows.
@MainActor
func restoreKeyWindow(_ previousKey: UIWindow?, in scene: UIWindowScene) {
    if let previousKey, !previousKey.isHidden {
        previousKey.makeKey()
    } else if let visible = scene.windows.first(where: { !$0.isHidden && $0.windowLevel == .normal }) {
        visible.makeKey()
    }
}

enum HostedSceneError: Error { case noWindowScene }
