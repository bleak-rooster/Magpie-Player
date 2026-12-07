#if DEBUG
import Foundation

/// Round 33 A1 (D522): UI tests only. With `-MagpieTVUITest -MagpieTVUITestAurral <address>`, the music server's typed
/// sign-in is followed by an Aurral sign-in to that address (the UI test's loopback fake) through the real path
/// (`TVAurral.signIn`), so a test reaches Discover without typing a second form. DEBUG-only: the Release binary never
/// carries the switch (`scripts/check-release.sh`).
extension TVModel {
    func seedAurralForUITest() {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-MagpieTVUITest"), let flag = arguments.firstIndex(of: "-MagpieTVUITestAurral"),
              arguments.indices.contains(flag + 1) else { return }
        let address = arguments[flag + 1]
        Task {
            try? await aurral.signIn(address: address, username: "jordan", password: "test-password-not-real")
            discover.sessionChanged()
        }
    }
}
#endif
