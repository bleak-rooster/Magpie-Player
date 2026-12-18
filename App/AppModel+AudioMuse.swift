import AudioMuseKit
import Foundation
import MagpieCore
import NavidromeKit
import Observation

/// Round 41 A2 (owner, 2026-12-16; D605–D607): what the model keeps of the optional AudioMuse-AI connection. Observable,
/// so the page and the readiness follow it.
@MainActor @Observable final class AudioMuseState {
    var connection: AudioMuseConnection?
    /// What the last test found: set by Test and connect, gone at launch (the page then says "Connected").
    var finding: AudioMuseFinding = .listening
    /// The one client of the saved connection: it holds the session, in memory only.
    @ObservationIgnored var client: AudioMuseClient?
    @ObservationIgnored var store: any AudioMuseConnectionStoring = AudioMuseConnectionStore.standard {
        didSet { switchForHub() }   // Round 43 I2 (D660)
    }
    /// Round 43 I2 (D660): the Magpie server switch; set by the model, and every store set later is wrapped by it.
    @ObservationIgnored var hubBox: HubBox? { didSet { switchForHub() } }
    private func switchForHub() {
        guard let hubBox, !(store is HubSwitchedAudioMuseStore) else { return }
        store = HubSwitchedAudioMuseStore(direct: store, box: hubBox)
    }
    /// A few random library songs for the test (tests hand their own, in place of the library's answer).
    @ObservationIgnored var testSongs: (@Sendable () async throws -> [Song])?
    /// Counts each Test and connect, Disconnect and fresh read, so a test that was left behind saves nothing (R41 A2 fix
    /// round 1, M1).
    @ObservationIgnored var run = 0
    /// A Test and connect is under way: a second press is ignored (M3).
    @ObservationIgnored var testing = false
}

/// What Test and connect learned once the address answered.
enum AudioMuseFinding: Equatable {
    /// Songs like a library song came back: it knows the music.
    case listening
    /// 503: it hasn't listened to the music yet.
    case notListenedYet
    /// 404 for every song tried: it may be set up for another music server.
    case unknownSongs
}

extension AppModel {
    /// The saved connection's client, for suggestions and keep playing (A3, A4): nil without a connection, and while its
    /// address is plain http to a public host without consent (so the password is never sent there). Prefer
    /// `audioMuseReady` to decide whether to show anything.
    var audioMuse: AudioMuseClient? {
        guard let connection = audioMuseState.connection, plainHTTPConsent.allows(connection.base) else { return nil }
        if let kept = audioMuseState.client { return kept }
        let made = audioMuseClientFor(connection, forgetting: true)
        audioMuseState.client = made
        return made
    }

    /// Whether anything that needs AudioMuse-AI may show or ask now: connected, online, a Navidrome library (its ids are
    /// Navidrome's) and a sign-in that isn't waiting to be redone.
    var audioMuseReady: Bool {
        AudioMuseAccess.ready(connected: audioMuse != nil, online: !isOffline, navidromeLibrary: session != nil && !isAurralOnly,
                              needsSignIn: audioMuseNeedsSignIn)
    }

    /// The password was refused, or the saved name has none: "Sign in again".
    var audioMuseNeedsSignIn: Bool { audioMuseState.connection?.needsSignIn ?? false }

    func readAudioMuseConnection() {
        audioMuseState.run += 1
        audioMuseState.connection = audioMuseState.store.load()
        audioMuseState.client = nil
        audioMuseState.finding = .listening
    }

    /// Test and connect: the address is checked before any password is sent; then songs like up to three random library
    /// songs (one each) say whether it knows this music. Any answer saves the connection; a failure saves nothing.
    /// Throws `PlainHTTPConsentRequired`, the URL error, or an `AudioMuseError`.
    @discardableResult
    func connectAudioMuse(base: URL, username: String, password: String) async throws -> AudioMuseFinding {
        if atsBlocks(base) { throw Self.atsError(base) }
        guard plainHTTPConsent.allows(base) else { throw PlainHTTPConsentRequired(urls: [base]) }
        guard !audioMuseState.testing else { throw CancellationError() }   // M3: one at a time; the second press is ignored
        audioMuseState.testing = true
        defer { audioMuseState.testing = false }
        audioMuseState.run += 1
        let started = (run: audioMuseState.run, session: audioMuseSessionKey)
        let connection = AudioMuseConnection(base: base, username: username.trimmingCharacters(in: .whitespacesAndNewlines),
                                             password: password)
        let client = audioMuseClientFor(connection, forgetting: false)
        var finding = AudioMuseFinding.notListenedYet
        do {
            try await client.check()
            finding = try await audioMuseFinding(client)
        } catch AudioMuseError.notReady {}   // it answered, signed in, and hasn't listened yet
        // M1: signing out, another account or Disconnect meanwhile: save nothing and say nothing.
        guard audioMuseState.run == started.run, audioMuseSessionKey == started.session else { throw CancellationError() }
        try audioMuseState.store.save(connection)
        audioMuseState.connection = connection
        audioMuseState.client = audioMuseClientFor(connection, forgetting: true)
        audioMuseState.finding = finding
        return finding
    }

    /// The connection as saved now: A3 and A4 take it before a read and hand it back with the outcome.
    var audioMuseConnection: AudioMuseConnection? { audioMuseState.connection }

    /// What A3 and A4 learned from their own reads, so the page's words follow the account (D606): a success means it
    /// knows this music; `notReady` that it hasn't listened yet. `connection` is `audioMuseConnection` as it was when the
    /// read began: an outcome from any other (a replaced or removed connection) is ignored, as are a cancelled read and
    /// every other failure.
    func noteAudioMuse(_ outcome: Result<Void, AudioMuseError>, for connection: AudioMuseConnection?) {
        guard let connection, connection == audioMuseState.connection else { return }
        switch outcome {
        case .success: audioMuseState.finding = .listening
        case .failure(.notReady): audioMuseState.finding = .notListenedYet
        case .failure: break
        }
    }

    /// Who is signed in to the library: a different one is another account (M1).
    private var audioMuseSessionKey: String? { session.map { $0.username + "|" + $0.activeBase.absoluteString } }

    /// Forgets the address, name and password on this iPhone. Nothing in AudioMuse-AI changes.
    func disconnectAudioMuse() {
        audioMuseState.run += 1
        audioMuseState.store.clear()
        audioMuseState.connection = nil
        audioMuseState.client = nil
        audioMuseState.finding = .listening
        // Security review M5 (D618): the songs played lately are kept only while connected.
        keepPlaying.forget(signingOut: true)
        if let navidromeScope { RecentSongStore(root: dataDirectory, scope: navidromeScope).remove() }
    }

    /// The one place a client is made, for the test and for the saved connection (check-writes pins this line). The saved
    /// one forgets the password the moment AudioMuse-AI refuses it; the test's refusal is thrown to the page instead.
    private func audioMuseClientFor(_ connection: AudioMuseConnection, forgetting: Bool) -> AudioMuseClient {
        var onRefused: @Sendable () -> Void = {}
        if forgetting {
            onRefused = { [weak self] in
                Task { @MainActor in self?.audioMuseRefused(connection) }
            }
        }
        return AudioMuseClient(base: connection.base, username: connection.username, password: connection.password,
                               transport: transport, onRefused: onRefused)
    }

    /// Only the connection the refused client was made for loses its password: a newer one saved meanwhile (a new password
    /// while the old sign-in was in flight) is not that connection and stays (as the Aurral store does by account).
    /// Security review I1 (D605): the saved item may be shared with the owner's other devices, so it is read again and
    /// blanked only while it is still the refused sign-in. A newer one saved elsewhere is used here; one removed
    /// elsewhere is never put back.
    func audioMuseRefused(_ refused: AudioMuseConnection) {
        guard var kept = audioMuseState.connection, kept == refused else { return }
        kept.password = ""
        if let saved = audioMuseState.store.load() {
            if saved == refused { try? audioMuseState.store.save(kept) } else if !saved.password.isEmpty {
                kept = saved
                audioMuseState.client = audioMuseClientFor(saved, forgetting: true)
            }
        }
        audioMuseState.connection = kept   // otherwise the client in hand refuses every call from now on
    }

    private func audioMuseFinding(_ client: AudioMuseClient) async throws -> AudioMuseFinding {
        // The library's own answer failing is not AudioMuse-AI's fault: the songs stay untried.
        var songs: [Song] = []
        do {
            if let given = audioMuseState.testSongs {
                songs = try await given()
            } else if let library = session?.client {
                songs = try await library.randomSongs(size: AudioMuseTestSongs.asked)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            songs = []
        }
        let aurral = discover.aurralSongIds
        let ids = AudioMuseTestSongs.pick(songs, isFind: { isFind($0) }, isAurralCopy: { aurral.contains($0.id) })
        var unknown = 0
        for id in ids {
            do {
                _ = try await client.similar(SimilarRequest(id: id, n: 1))
                return .listening
            } catch AudioMuseError.unknownSong {
                unknown += 1
            } catch AudioMuseError.notReady {
                return .notListenedYet
            }
        }
        return unknown > 0 ? .unknownSongs : .listening   // nothing to test with counts as connected
    }
}

/// Which library songs the test asks about: never a find or an Aurral copy (AudioMuse-AI may not know them yet).
enum AudioMuseTestSongs {
    /// Asked of the library, so three are left after the exclusions.
    static let asked = 12

    static func pick(_ songs: [Song], isFind: (Song) -> Bool, isAurralCopy: (Song) -> Bool) -> [String] {
        Array(songs.filter { !isFind($0) && !isAurralCopy($0) }.map(\.id).prefix(3))
    }
}

/// The rules for what A3 and A4 may show, and for what the page offers.
enum AudioMuseAccess {
    static func ready(connected: Bool, online: Bool, navidromeLibrary: Bool, needsSignIn: Bool) -> Bool {
        connected && online && navidromeLibrary && !needsSignIn
    }

    /// What the page shows in place of the connection part.
    enum Page: Equatable {
        /// No Navidrome library (Aurral only): the explaining sentence and no form.
        case aurralOnly
        /// Offline and not connected: nothing to send, so no form.
        case offline
        /// The form (not connected, or "Sign in again").
        case form
        /// Connected, with its Disconnect button.
        case connected
    }

    static func page(connected: Bool, needsSignIn: Bool, aurralOnly: Bool, online: Bool) -> Page {
        if aurralOnly { return .aurralOnly }
        if connected && !needsSignIn { return .connected }
        if !online { return .offline }
        return .form
    }
}
