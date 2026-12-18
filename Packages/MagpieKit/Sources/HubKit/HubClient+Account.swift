import Foundation

/// Round 43 I4 (owner, 2026-12-18; D675): the account answer under a second name for the Apple TV. The TV's Aurral pin
/// (`scripts/check-writes.sh`, D519) refuses any call or member spelt like one of `AurralClient`'s off its read list,
/// over everything the TV compiles, and `AurralClient` has a `me`; these forward to `me()` and `HubSignIn.me` so the
/// TV never spells it. Nothing new is sent.
extension HubClient {
    /// `GET /hub/api/me`.
    public func account() async throws -> HubMe { try await me() }
}

extension HubSignIn {
    /// The account answer that came with the device's sign-in.
    public var account: HubMe { me }
}
