import AVFoundation
import Foundation
import MagpieCore

/// `PlaybackEngine` on `AVQueuePlayer` (gapless when the files carry encoder delay/padding info).
///
/// Holds the list from `Player` (the current entry and a window after it) but keeps at most `maxEnqueued`
/// items in the AVQueuePlayer:
/// the next item is appended once the current one has `prefetchLead` seconds or less left. A chunked transcode has no
/// length of its own: the API's length (`setLengths`) stands in for it (round 27 P, D279); with neither, at once.
///
/// On iOS the audio session is configured `.playback` / `.longFormAudio` at init but activated
/// only on the first `play()` — activating early cuts off the car's own audio (FM radio) in CarPlay.
/// Activation runs on a serial queue of its own, not the main thread (it can block on a route change or an
/// interruption; QC), and playback starts once it is done.
@MainActor
public final class AVQueueEngine: PlaybackEngine {
    public let events: AsyncStream<EngineEvent>
    private let continuation: AsyncStream<EngineEvent>.Continuation

    nonisolated static let maxEnqueued = 3
    static let prefetchLead: TimeInterval = 20

    private struct Enqueued {
        let item: AVPlayerItem
        let id: UUID
        let url: URL
        let statusObservation: NSKeyValueObservation
        /// The ReplayGain volume asked for last; an audio-mix load that finishes after a newer one is dropped.
        var volume: Float = 1
        /// Whether the item's audio mix carries `volume` (always so at 1). Until it does, the player volume
        /// carries it while the item is current, so a fresh song never starts with a loud burst.
        var mixApplied = true
    }

    /// Read by tests (round 38, D581: the item that played to its end).
    private(set) var player = AVQueuePlayer()
    private var list: [(id: UUID, url: URL)] = []
    private var enqueued: [ObjectIdentifier: Enqueued] = [:]
    /// The entry the engine considers current (last `.itemChanged`). Failure handling keys off this,
    /// not `player.currentItem`, because AVQueuePlayer may already have skipped past a failed item.
    private var reportedId: UUID?
    /// Set when the current entry failed and playback was halted on it.
    private var haltedId: UUID?
    private var lastTime: TimeInterval = 0
    /// Per-entry volumes from `setVolumes`, applied as items are enqueued (and to items already enqueued).
    private var volumes: [UUID: Float] = [:]
    /// Overall volume from `setVolume`; survives a media-services rebuild.
    private var volume: Float = 1
    /// Round 27 P (D279): the API's length per entry (`setLengths`), for items whose own length is indefinite.
    private var lengths: [UUID: TimeInterval] = [:]
    /// Round 27 P (D277): what the error behind each entry's last `.failed` said; dropped when the entry is enqueued
    /// again or leaves the list.
    private var failureCauses: [UUID: PlaybackFailure.Cause] = [:]
    /// Round 30 A (owner item 1, 2026-11-30; D397): a seek asked for while the current item wasn't ready to play yet
    /// (right after a load, a skip, a reload): applied when that item becomes ready. A later seek or another current
    /// item replaces it.
    private var pendingSeek: (item: ObjectIdentifier, t: TimeInterval)?
    /// What the user asked for; survives interruptions so we know whether to resume.
    private var wantsToPlay = false
    private var playerObservers: [Any] = []
    private var notificationTokens: [NSObjectProtocol] = []
    #if os(iOS) || os(tvOS)
    private enum SessionState { case inactive, activating, active }
    private var session = SessionState.inactive
    /// Bumped by each activation and by anything that drops the session (interruption, media-services reset):
    /// only the latest activation's completion applies.
    private var sessionGeneration = 0
    private static let sessionQueue = DispatchQueue(label: "com.bleak-rooster.magpie.audio-session", qos: .userInitiated)
    #endif
    /// `AVAudioSession.setActive(true)`; tests pass a stand-in.
    private let activate: @Sendable () throws -> Void

    /// What the AVQueuePlayer holds right now, current first.
    public var enqueuedItems: [(id: UUID, url: URL)] {
        player.items().compactMap { item in enqueued[ObjectIdentifier(item)].map { (id: $0.id, url: $0.url) } }
    }

    /// Diagnostics: what the current item plays at, the player volume times its audio mix (whichever of the two
    /// carries its ReplayGain right now).
    public var currentItemEffectiveVolume: Float {
        player.volume * (currentItemMixVolume ?? 1)
    }

    /// Diagnostics: the current item's ReplayGain volume as its audio mix carries it; nil without a mix.
    public var currentItemMixVolume: Float? {
        guard let params = player.currentItem?.audioMix?.inputParameters.first else { return nil }
        var start: Float = 0, end: Float = 0
        var range = CMTimeRange.zero
        guard params.getVolumeRamp(for: .zero, startVolume: &start, endVolume: &end, timeRange: &range) else { return nil }
        return start
    }

    /// Diagnostics: the AVQueuePlayer's rate (0 while paused or waiting for the audio session).
    public var playerRate: Float { player.rate }

    /// Diagnostics: the current item's status (nil with nothing loaded).
    public var currentItemStatus: AVPlayerItem.Status? { player.currentItem?.status }

    /// OSStatus codes that mean the bytes aren't audio this phone can decode: 'typ?' (unsupported file type),
    /// 'dta?' (invalid file), 'fmt?' (unsupported data format), and -12873, which iOS 27 puts under
    /// `failedToLoadMediaData` (-11849) for a local file whose bytes aren't audio (measured; `-11849` alone can also
    /// be I/O, so only this underlying status counts).
    nonisolated static let undecodableStatuses: Set<Int> = [1954115647, 1685348671, 1718449215, -12873]

    /// Whether `error` says the file itself is damaged or not audio (format, parse or decode), as opposed to a failure
    /// that may pass (an interruption, a media-services reset, the network). Looks through underlying errors.
    public nonisolated static func isUndecodable(_ error: (any Error)?) -> Bool {
        guard let error else { return false }
        let ns = error as NSError
        if ns.domain == AVFoundationErrorDomain,
           [AVError.Code.fileFormatNotRecognized, .decodeFailed, .failedToParse].map(\.rawValue).contains(ns.code) {
            return true
        }
        if ns.domain == NSOSStatusErrorDomain, undecodableStatuses.contains(ns.code) { return true }
        return isUndecodable(ns.userInfo[NSUnderlyingErrorKey] as? Error)
    }

    public init(activateSession: @escaping @Sendable () throws -> Void = AVQueueEngine.activateSharedSession) {
        activate = activateSession
        (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(64))
        #if os(iOS) || os(tvOS)
        configureSession()
        observeSession()
        #endif
        attach(player)
        observeItemNotifications()
    }

    // MARK: - PlaybackEngine

    public func setItems(_ urls: [(UUID, URL)], startAt: Int) {
        list = urls.map { (id: $0.0, url: $0.1) }
        let ids = Set(list.map(\.id))
        failureCauses = failureCauses.filter { ids.contains($0.key) }
        guard list.indices.contains(startAt) else {
            clearPlayer()
            return
        }
        let target = list[startAt]
        if let current = player.currentItem, let info = enqueued[ObjectIdentifier(current)],
           info.id == target.id, info.url == target.url {
            // Keep the item already enqueued right after it when it is still next, even on another URL:
            // swapping it would cost the gapless join.
            let nextId = list.indices.contains(startAt + 1) ? list[startAt + 1].id : nil
            for (offset, item) in player.items().dropFirst().enumerated() {
                if offset == 0, let nextId, enqueued[ObjectIdentifier(item)]?.id == nextId { continue }
                player.remove(item)
                forget(item)
            }
        } else {
            clearPlayer()
            haltedId = nil
            enqueue(target)
            lastTime = 0
            reportCurrent()
            startIfWanted()
        }
        topUp()
    }

    public func play() {
        wantsToPlay = true
        if player.currentItem == nil, let first = list.first {
            // Finished the list or halted on a failure: (re)load the first item.
            haltedId = nil
            enqueue(first)
            reportCurrent()
        }
        startIfWanted()
    }

    public func pause() {
        wantsToPlay = false
        player.pause()
    }

    public func seek(to t: TimeInterval) {
        guard t.isFinite else { return }
        lastTime = t
        pendingSeek = nil
        // Round 30 A (D397): an item that isn't ready yet keeps the seek until it is (status observation).
        if let current = player.currentItem, !isReadyForSeek(current) {
            pendingSeek = (ObjectIdentifier(current), t)
            return
        }
        applySeek(t)
    }

    /// Round 30 A (D397): a file seeks to the exact time (it can, and a few hundred ms off reads as a miss); a stream
    /// keeps AVFoundation's default tolerance (an exact seek there waits for more data).
    private func applySeek(_ t: TimeInterval) {
        let time = CMTime(seconds: t, preferredTimescale: 600)
        let isFile = player.currentItem.flatMap { enqueued[ObjectIdentifier($0)]?.url.isFileURL } ?? false
        if let seekSent {   // tests: the seek as it would be sent (time, exact)
            seekSent(t, isFile)
        } else if isFile {
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        } else {
            player.seek(to: time)
        }
    }

    /// Round 30 A fix round 1 (review M3): whether an item takes a seek now; tests stand in for AVFoundation's readiness
    /// (a local file is ready too soon on the simulator to show the rule).
    var isReadyForSeek: (AVPlayerItem) -> Bool = { $0.status == .readyToPlay }
    /// Round 30 A fix round 1 (re-review): tests see each seek the engine sends (its time, and whether it is exact: zero
    /// tolerance) instead of the real player reaching it, which the simulator does only sometimes. Nil in the app.
    var seekSent: ((TimeInterval, Bool) -> Void)?
    /// Tests: the time of the seek held for the current item, if any.
    var pendingSeekTime: TimeInterval? { pendingSeek?.t }

    /// Round 30 A (D397): item `oid` became ready to play: a seek kept for it applies now, if it is still current.
    func itemReady(_ oid: ObjectIdentifier) {
        guard let pending = pendingSeek, pending.item == oid else { return }
        pendingSeek = nil
        guard let current = player.currentItem, ObjectIdentifier(current) == oid else { return }
        applySeek(pending.t)
    }

    public func setVolumes(_ volumes: [UUID: Float]) {
        self.volumes = volumes
        // Items already enqueued (the current one, a kept next one) take the new volume too.
        for item in player.items() {
            guard let id = enqueued[ObjectIdentifier(item)]?.id else { continue }
            apply(volumes[id] ?? 1, to: item)
        }
    }

    public func enqueuedURL(for id: UUID) -> URL? {
        enqueuedItems.first { $0.id == id }?.url
    }

    public func setLengths(_ lengths: [UUID: TimeInterval]) {
        self.lengths = lengths   // read by the next `topUp` (`setItems` follows and runs one)
    }

    public func failureCause(for id: UUID) -> PlaybackFailure.Cause { failureCauses[id] ?? .unknown }

    /// Diagnostics (round 27 P, D282): which `AVPlayerItem` is current, so a test can tell a kept item from a reload.
    public var currentItemIdentity: ObjectIdentifier? { player.currentItem.map(ObjectIdentifier.init) }

    public func setVolume(_ volume: Float) {
        self.volume = volume
        updatePlayerVolume()
    }

    public func next() {
        guard let nextIndex = indexAfterCurrent() else {
            let finished = reportedId ?? list.last?.id
            clearPlayer()
            if let finished { continuation.yield(.ended(finished)) }
            return
        }
        haltedId = nil
        if player.currentItem != nil, player.items().count >= 2 {
            player.advanceToNextItem()
        } else {
            clearPlayer()
            enqueue(list[nextIndex])
            startIfWanted()
        }
        lastTime = 0
        reportCurrent()
        topUp()
    }

    /// Plays when asked to and the audio session is active; on iOS the first time starts the activation, and
    /// playback starts when it is done.
    private func startIfWanted() {
        guard wantsToPlay else { return }
        #if os(iOS) || os(tvOS)
        switch session {
        case .active: player.play()
        case .activating: break
        case .inactive: activateSession()
        }
        #else
        player.play()
        #endif
    }

    // MARK: - Queue upkeep

    private func indexAfterCurrent() -> Int? {
        guard let id = reportedId, let i = list.firstIndex(where: { $0.id == id }), i + 1 < list.count else {
            return nil
        }
        return i + 1
    }

    /// Appends the item after the last enqueued one when the current item is close to its end.
    private func topUp() {
        guard let current = player.currentItem, current.status != .failed else { return }
        let items = player.items()
        guard items.count < Self.maxEnqueued, items.count == 1 else { return }
        let info = enqueued[ObjectIdentifier(current)]
        let left = Self.remaining(itemDuration: current.duration.seconds, apiLength: info.flatMap { lengths[$0.id] },
                                  offset: StreamOffset.seconds(in: info?.url), currentTime: current.currentTime().seconds)
        guard left <= Self.prefetchLead, let next = indexAfterCurrent() else { return }
        enqueue(list[next])
    }

    /// Round 27 P (owner item 11, D279): seconds left of the current item. Its own length when finite; for a chunked
    /// transcode (indefinite) the API's length, less where the stream started (`timeOffset`); unknown: 0, so the next
    /// item is appended at once as before. Before, every converted song opened the next song's stream in its first
    /// second, and two transcodes shared the connection for the whole song.
    nonisolated static func remaining(itemDuration: TimeInterval, apiLength: TimeInterval?, offset: Int,
                                      currentTime: TimeInterval) -> TimeInterval {
        let t = currentTime.isFinite ? currentTime : 0
        if itemDuration.isFinite, itemDuration > 0 { return itemDuration - t }
        guard let apiLength, apiLength.isFinite, apiLength > 0 else { return 0 }
        return apiLength - TimeInterval(offset) - t
    }

    private func enqueue(_ entry: (id: UUID, url: URL)) {
        failureCauses[entry.id] = nil   // a fresh item: an earlier failure's cause no longer applies
        let item = AVPlayerItem(url: entry.url)
        let oid = ObjectIdentifier(item)
        let observation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            if item.status == .readyToPlay {   // Round 30 A (D397)
                Task { @MainActor [weak self] in self?.itemReady(oid) }
                return
            }
            guard item.status == .failed else { return }
            let message = item.error?.localizedDescription ?? "Playback failed"
            let undecodable = AVQueueEngine.isUndecodable(item.error), cause = PlaybackFailure.cause(of: item.error)
            Task { @MainActor [weak self] in self?.itemFailed(oid, message, undecodable: undecodable, cause: cause) }
        }
        enqueued[oid] = Enqueued(item: item, id: entry.id, url: entry.url, statusObservation: observation)
        apply(volumes[entry.id] ?? 1, to: item, force: true)
        player.insert(item, after: nil)
    }

    /// Sets an item's own volume (ReplayGain) as an audio mix: one input parameter per audio track, which
    /// needs the tracks loaded first. A volume of 1 (or more) plays without a mix. Unchanged volumes are left
    /// alone unless `force` (a fresh item).
    private func apply(_ volume: Float, to item: AVPlayerItem, force: Bool = false) {
        let oid = ObjectIdentifier(item)
        // A mix still missing (loading, or its load failed) is asked for again.
        guard let info = enqueued[oid], force || info.volume != volume || !info.mixApplied else { return }
        // Drop any old mix at once: until the new one lands the player volume carries the item's volume.
        item.audioMix = nil
        enqueued[oid]?.volume = volume
        enqueued[oid]?.mixApplied = volume >= 1
        updatePlayerVolume()
        guard volume < 1 else { return }
        Task { @MainActor [weak self] in
            let tracks: [AVAssetTrack]
            do {
                tracks = try await item.asset.loadTracks(withMediaType: .audio)
            } catch {
                Log.logger("playback").error("audio tracks failed to load: \(Log.category(of: error), privacy: .public)")
                // `mixApplied` stays false: the player volume keeps carrying it while current, and the next
                // `apply` (any `setVolumes`) loads it again.
                return
            }
            // Dropped meanwhile, or a newer volume asked for: that one wins.
            guard let self, self.enqueued[oid]?.volume == volume else { return }
            let mix = AVMutableAudioMix()
            mix.inputParameters = tracks.map { track in
                let params = AVMutableAudioMixInputParameters(track: track)
                params.setVolume(volume, at: .zero)
                return params
            }
            item.audioMix = mix
            self.enqueued[oid]?.mixApplied = true
            self.updatePlayerVolume()
        }
    }

    /// The overall volume, times the current item's ReplayGain volume while its audio mix doesn't carry it yet.
    private func updatePlayerVolume() {
        let pending = player.currentItem.flatMap { enqueued[ObjectIdentifier($0)] }.flatMap { info in
            info.mixApplied ? nil : info.volume
        }
        player.volume = volume * (pending ?? 1)
    }

    private func forget(_ item: AVPlayerItem) {
        enqueued.removeValue(forKey: ObjectIdentifier(item))?.statusObservation.invalidate()
    }

    private func clearPlayer() {
        pendingSeek = nil   // Round 30 A fix round 1 (review M2): a held seek belongs to the item being dropped
        player.removeAllItems()
        for e in enqueued.values { e.statusObservation.invalidate() }
        enqueued = [:]
        reportedId = nil
    }

    /// Emits `.itemChanged` when the current item differs from the last one reported, and drops
    /// bookkeeping for items AVQueuePlayer has already let go of.
    private func reportCurrent() {
        defer { updatePlayerVolume() }
        let live = Set(player.items().map(ObjectIdentifier.init))
        // AVQueuePlayer skips past a failed item on its own. If the item it dropped is the one we
        // reported as current and it failed, halt on it instead of reporting the next one.
        if let dropped = enqueued.values.first(where: { !live.contains(ObjectIdentifier($0.item)) && $0.id == reportedId }),
           dropped.item.status == .failed {
            haltOnFailure(dropped.id, dropped.item.error?.localizedDescription ?? "Playback failed",
                          undecodable: Self.isUndecodable(dropped.item.error),
                          cause: PlaybackFailure.cause(of: dropped.item.error))
            return
        }
        for (oid, e) in enqueued where !live.contains(oid) {
            e.statusObservation.invalidate()
            enqueued[oid] = nil
        }
        guard let current = player.currentItem, let info = enqueued[ObjectIdentifier(current)],
              info.id != reportedId else { return }
        reportedId = info.id
        continuation.yield(.itemChanged(info.id))
    }

    /// A failed current item stops playback (no auto-advance past it). A failed upcoming item is
    /// dropped from the AVQueuePlayer; `itemEnded` enqueues a fresh copy when it is reached.
    private func itemFailed(_ oid: ObjectIdentifier, _ message: String, undecodable: Bool, cause: PlaybackFailure.Cause) {
        guard let info = enqueued[oid] else { return }
        if info.id == reportedId {
            haltOnFailure(info.id, message, undecodable: undecodable, cause: cause)
            return
        }
        if let item = player.items().first(where: { ObjectIdentifier($0) == oid }) {
            player.remove(item)
            forget(item)
        }
        failureCauses[info.id] = cause
        continuation.yield(.failed(info.id, message, undecodable: undecodable))
    }

    /// Stops on the failed current entry: pause, empty the AVQueuePlayer (it may already sit on the
    /// next song), keep `reportedId` on the failed entry, and report the failure once.
    private func haltOnFailure(_ id: UUID, _ message: String, undecodable: Bool, cause: PlaybackFailure.Cause) {
        guard haltedId != id else { return }
        wantsToPlay = false
        player.pause()
        clearPlayer()
        reportedId = id
        haltedId = id
        failureCauses[id] = cause
        continuation.yield(.failed(id, message, undecodable: undecodable))
    }

    private func tick(_ time: CMTime) {
        guard let current = player.currentItem, let info = enqueued[ObjectIdentifier(current)] else { return }
        guard time.isNumeric, time.seconds.isFinite else { return }   // an invalid or indefinite time is no tick
        lastTime = time.seconds
        let d = current.duration.seconds
        continuation.yield(.time(info.id, time.seconds, duration: d.isFinite && d > 0 ? d : nil))
        topUp()
    }

    // MARK: - Observation

    private func attach(_ player: AVQueuePlayer) {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        let timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        let currentItem = player.observe(\.currentItem, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.reportCurrent() }
        }
        playerObservers = [timeObserver, currentItem]
    }

    private func detach(_ player: AVQueuePlayer) {
        for observer in playerObservers {
            if let kvo = observer as? NSKeyValueObservation { kvo.invalidate() } else { player.removeTimeObserver(observer) }
        }
        playerObservers = []
    }

    private func observeItemNotifications() {
        let center = NotificationCenter.default
        notificationTokens.append(center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                     object: nil, queue: .main) { [weak self] note in
            let oid = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated { self?.itemEnded(oid) }
        })
        notificationTokens.append(center.addObserver(forName: AVPlayerItem.playbackStalledNotification,
                                                     object: nil, queue: .main) { [weak self] note in
            let oid = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, let oid, self.enqueued[oid] != nil else { return }
                self.continuation.yield(.stalled)
            }
        })
        notificationTokens.append(center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification,
                                                     object: nil, queue: .main) { [weak self] note in
            let oid = (note.object as AnyObject?).map(ObjectIdentifier.init)
            let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            let message = error?.localizedDescription ?? "Playback failed"
            let undecodable = AVQueueEngine.isUndecodable(error), cause = PlaybackFailure.cause(of: error)
            MainActor.assumeIsolated {
                guard let oid else { return }
                self?.itemFailed(oid, message, undecodable: undecodable, cause: cause)
            }
        })
    }

    private func itemEnded(_ oid: ObjectIdentifier?) {
        guard let oid, let info = enqueued[oid] else { return }
        if list.last?.id == info.id {
            wantsToPlay = false
            // Round 38 (owner, 2026-12-13; D581): the finished item is let go. AVQueuePlayer may still hold it as
            // current when the player answers `.ended` (repeat one, repeat all on one song, Play after the end) with
            // the same entry on the same URL; `setItems` kept it, and play on an item at its end did nothing: the
            // pause button showed and the position never moved. With nothing held, the entry loads afresh from 0.
            clearPlayer()
            continuation.yield(.ended(info.id))
            return
        }
        // Nothing queued behind the finished item (the next one failed earlier and was dropped):
        // enqueue a fresh copy of the next entry so playback carries on instead of stopping silently.
        let behind = player.items().drop { ObjectIdentifier($0) != oid }.dropFirst()
        guard behind.isEmpty, let i = list.firstIndex(where: { $0.id == info.id }), i + 1 < list.count else { return }
        enqueue(list[i + 1])
    }

    // MARK: - Audio session (iOS)

    public nonisolated static let activateSharedSession: @Sendable () throws -> Void = {
        #if os(iOS) || os(tvOS)
        try AVAudioSession.sharedInstance().setActive(true)
        #endif
    }

    #if os(iOS) || os(tvOS)
    private func configureSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio)
        } catch {
            Log.logger("playback").error("audio session category failed: \(Log.category(of: error), privacy: .public)")
        }
    }

    /// Activates the session on `sessionQueue`, then back on the main actor starts playback if still wanted.
    private func activateSession() {
        sessionGeneration += 1
        let generation = sessionGeneration
        session = .activating
        let activate = self.activate
        Self.sessionQueue.async { [weak self] in
            var failure: (any Error)?
            do { try activate() } catch { failure = error }
            Task { @MainActor [weak self, failure] in self?.sessionActivationFinished(failure, generation: generation) }
        }
    }

    /// Applies only while this activation is still the latest and still in flight: an interruption or a reset
    /// meanwhile wins (no play). A failed activation is logged and playback goes ahead anyway (as before); the
    /// next play tries again.
    private func sessionActivationFinished(_ failure: (any Error)?, generation: Int) {
        guard generation == sessionGeneration, session == .activating else { return }
        if let failure {
            Log.logger("playback").error("audio session activation failed: \(Log.category(of: failure), privacy: .public)")
            session = .inactive
        } else {
            session = .active
        }
        if wantsToPlay { player.play() }
    }

    /// The session is gone (interruption, media-services reset): an activation still in flight no longer applies.
    private func dropSession() {
        sessionGeneration += 1
        session = .inactive
    }

    private func observeSession() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        // Interruptions: iOS 27's inactive / resumption-recommendation pair, or iOS 26's interruption notification
        // (R21, D166). The session goes inactive; later the system may recommend resuming.
        notificationTokens += AudioSessionEvents.observeInterruptions(session, began: { [weak self] in
            self?.sessionBecameInactive()
        }, ended: { [weak self] shouldResume in
            self?.resumptionRecommended(shouldResume)
        })
        notificationTokens.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                     object: session, queue: .main) { [weak self] note in
            let pauses = AudioSessionEvents.pausesPlayback(note.userInfo)
            MainActor.assumeIsolated {
                // Headphones unplugged, Bluetooth or the car gone, an AirPlay speaker dropped: pause rather than play
                // out of the speaker, and don't resume on our own. A new route keeps playing (R21, D168).
                guard pauses, let self else { return }
                guard self.wantsToPlay else {
                    self.continuation.yield(.outputLost)   // Round 41 A4 fix round 1 (I1)
                    return
                }
                self.pause()
                self.continuation.yield(.playing(false))
            }
        })
        notificationTokens.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                                     object: session, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildAfterMediaServicesReset() }
        })
    }

    /// The system has paused us. Keep `wantsToPlay` so a later recommendation can resume.
    private func sessionBecameInactive() {
        dropSession()
        continuation.yield(.playing(false))
    }

    private func resumptionRecommended(_ shouldResume: Bool) {
        guard wantsToPlay, shouldResume else {
            wantsToPlay = false
            return
        }
        startIfWanted()
        continuation.yield(.playing(true))
    }

    /// Media services restarted: every AV object is dead. Rebuild the player and reload the
    /// current item where it was.
    private func rebuildAfterMediaServicesReset() {
        let resumeId = player.currentItem.flatMap { enqueued[ObjectIdentifier($0)]?.id }
        let resumeAt = lastTime
        detach(player)
        clearPlayer()
        player = AVQueuePlayer()
        player.volume = volume
        attach(player)
        dropSession()
        configureSession()
        guard let id = resumeId, let start = list.firstIndex(where: { $0.id == id }) else { return }
        setItems(list.map { ($0.id, $0.url) }, startAt: start)
        seek(to: resumeAt)
        if wantsToPlay { play() }
    }
    #endif
}
