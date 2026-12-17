import AudioMuseKit
import Foundation
import MagpieCore
import NavidromeKit
import Observation
import Playback

/// Round 41 A4 (plan §4, final copy).
enum KeepPlayingCopy {
    static let title = "Keep playing"
    static let footer = "When your queue is nearly done, songs that sound like it line up by themselves. Not while repeat is on."
    static let countLabel = "Songs to line up"
    static let coming = "More like this will keep coming"
    static let comingSymbol = "infinity"
    static let noneFound = "Couldn't find more songs just now."
    static let noneFoundSymbol = "info.circle"
}

/// Round 41 A4 (owner, 2026-12-16: "if repeat is not selected, then audiomuse-ai can continue generating next played as a
/// queue up to a list of 10 (this should be adjustable) next songs, that continues to refresh as the list becomes
/// smaller"; plan decisions 17–24, 26; D615–D620): watches the queue, however it was started (the phone, the car, the lock
/// screen), and lines songs up behind it. What lines up is the kit's (`KeepPlayingPlan`); when it may, and the checks
/// after every wait, are here.
///
/// - One piece of work at a time (`work`), each with a `Ticket`: what was true when it began. After every wait the ticket
///   is checked again, and the songs are chosen against the queue as it is then, so nothing stale is ever added.
/// - It changes the queue only through `Player.addToEnd`, `keepLast` and `removeUpcoming`: Shuffle and Repeat are never
///   saved or changed by it (D630).
/// - The model is held weakly, also by the work under way.
@MainActor @Observable final class KeepPlaying {
    nonisolated static let onKey = "magpie.keepPlaying"
    nonisolated static let countKey = "magpie.keepPlaying.count"
    /// How long after the queue ran out an answer may still start the music again.
    static let carryOnWithin: TimeInterval = 20
    /// This many failures in a row, and nothing is asked for `restsFor`.
    static let failuresBeforeRest = 3
    static let restsFor: TimeInterval = 10 * 60
    /// The longest one read of the library is waited for (AudioMuse-AI's client has its own limit).
    static let lookupWait: Duration = .seconds(15)
    /// At most this many rounds of library reads for one top-up: each round leaves out what turned out unfit.
    static let lookupRounds = 6

    /// Settings' switch and number: observed, and written through.
    var isOn = false { didSet { if isOn != oldValue { defaults?.set(isOn, forKey: Self.onKey) } } }
    var count = KeepPlayingPlan.defaultCount {
        didSet {
            if !KeepPlayingPlan.counts.contains(count) { count = KeepPlayingPlan.defaultCount; return }
            if count != oldValue { defaults?.set(count, forKey: Self.countKey) }
        }
    }

    /// Whose queue this is. Unknown is never topped up.
    enum Origin { case unknown, own, aurral }
    private(set) var origin = Origin.unknown
    /// The last try found nothing (or failed): the queue's line says so.
    private(set) var foundNone = false

    /// The queue's one line.
    enum Line { case coming, noneFound }
    var line: Line? {
        guard let model, mayRun(model), origin == .own, !model.player.hasEnded else { return nil }
        return foundNone ? .noneFound : .coming
    }

    /// The clock (tests set it).
    @ObservationIgnored var now: () -> Date = { Date() }
    /// The library reads' limit, slept (tests let it pass at once).
    @ObservationIgnored var sleep: Deadline.Sleep = { try await Task.sleep(for: $0) }
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var defaults: UserDefaults?
    @ObservationIgnored private var watch: Task<Void, Never>?

    /// The work under way, and its number: only the newest counts.
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var run = 0
    /// The entry that was playing at the last try: nothing is asked again until the next song.
    @ObservationIgnored private var tried: UUID?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var restUntil: Date?

    /// Where a queue came from: told before it starts (`noteFlowPlayed`) or once it has (`QueueActions`).
    @ObservationIgnored private var from: (generation: Int, playlistId: String?, aurral: Bool)?
    /// The queue as it was started.
    private struct Start {
        var generation: Int
        var playlistId: String?
        /// From a page whose list comes through Aurral.
        var aurral: Bool
        var songIds: [String]
    }
    @ObservationIgnored private var start: Start?
    /// The entries lined up here and still in the queue (played ones too), with their songs.
    @ObservationIgnored private var lined: [UUID: String] = [:]
    /// Those of them that have played, and whether the queue was shuffled at the last look.
    @ObservationIgnored private var played: Set<UUID> = []
    @ObservationIgnored private var wasShuffled = false
    /// What the library says of the songs met in this queue; nil: it hasn't got it.
    @ObservationIgnored private var places: [String: SongPlace?] = [:]

    // This session's listening.
    private struct Playing {
        var entry: QueueEntry
        var generation: Int
        /// How often the queue had left it by itself when it became current (it may have played before).
        var leftBefore: Int
        /// The player meant to play it; and sound really came (what the memory keeps).
        var started = false
        var sounded = false
        var ended = false
        var failed = false
    }
    @ObservationIgnored private var playing: Playing?
    @ObservationIgnored private(set) var heard: [String] = []
    @ObservationIgnored private(set) var skipped: Set<String> = []
    @ObservationIgnored private var skippedArtists: [String] = []
    /// Lined-up songs the user took out of the queue: not offered again this session.
    @ObservationIgnored private var turnedDown: Set<String> = []
    @ObservationIgnored let writer = RecentSongWriter()
    @ObservationIgnored private var memory: (scope: String, songs: RecentSongMemory)?
    /// The entry the queue ran out on, and when.
    @ObservationIgnored private var ranOut: (entry: UUID, at: Date)?
    /// The sleep timer went off and nothing has played since.
    @ObservationIgnored private var sleepTimerFired = false
    /// A preview was started since the queue's last song played: the listener went on to something else.
    @ObservationIgnored private var previewed = false

    isolated deinit {
        watch?.cancel()
        work?.cancel()
    }

    // MARK: - Hooks

    /// From `AppModel.init`. Starting again replaces the watch, so it never runs twice.
    func attach(_ model: AppModel, defaults: UserDefaults) {
        self.model = model
        isOn = defaults.object(forKey: Self.onKey) as? Bool ?? false
        count = KeepPlayingPlan.count(saved: defaults.object(forKey: Self.countKey))
        self.defaults = defaults
        watch?.cancel()
        watch = Task { [weak self] in
            let looks = Observations { @MainActor [weak self] in self?.look() }
            var last: Look?
            for await look in looks where look != last {
                guard let self else { return }
                last = look
                self.evaluate()
            }
        }
    }

    /// A playlist's play is about to start (the phone's pages and tiles, and the car's, `noteFlowPlayed`): the next queue is its.
    func notePlaylist(_ id: String, model: AppModel) {
        from = (model.player.queueGeneration &+ 1, id, false)
    }

    /// The phone just started a queue (`QueueActions`), from `playlistId`'s page or not from a playlist it knows of: exact,
    /// where a question ("Replace your queue?") may have come between. `origin` nil: nobody said.
    func noteStarted(from origin: QueueOrigin?, model: AppModel) {
        from = (model.player.queueGeneration, origin?.playlistId, origin?.fromAurral ?? false)
        start = nil
    }

    /// The user's songs were just added: they go before the lined-up ones, and a lined-up copy of one of them gives way.
    func noteAdded(_ songs: [Song], atEnd: Bool, model: AppModel) {
        guard !lined.isEmpty else { return }
        syncLined(model)
        let ids = Set(songs.map(\.id))
        takeOut(upcomingLined(model).filter { lined[$0].map(ids.contains) == true }, model)
        if atEnd { model.player.keepLast(upcomingLined(model)) }
    }

    /// The sleep timer went off: nothing starts by itself until something plays again.
    func noteSleepTimerFired() { sleepTimerFired = true }

    /// Sign-out, or another library: this session's listening goes (the memory's file goes with Home's folder at
    /// sign-out, and nothing is written after).
    func forget(signingOut: Bool) {
        stopWork()
        if signingOut { writer.stop() }
        (from, start, playing, memory, ranOut, restUntil, tried) = (nil, nil, nil, nil, nil, nil, nil)
        (lined, places, heard, skipped, skippedArtists, turnedDown) = ([:], [:], [], [], [], [])
        failures = 0
        origin = .unknown
        foundNone = false
    }

    // MARK: - Watching

    /// What `evaluate` acts on: it runs again when any of this changes.
    private struct Look: Equatable {
        var entry: UUID?
        var entries: Int
        var upcoming: Int
        var generation: Int
        var isPlaying: Bool
        /// Sound has come for this entry (`position` is watched only until then, so no tick wakes it after).
        var sounds: Bool
        var previewing: Bool
        var hasEnded: Bool
        var failed: Bool
        var repeats: Bool
        var shuffled: Bool
        var isOn: Bool
        var count: Int
        var ready: Bool
        var connected: Bool
        var building: Bool
    }

    private func look() -> Look? {
        guard let model else { return nil }
        let player = model.player, queue = player.queue
        let sounded = playing.map { $0.sounded && $0.entry.id == queue.current?.id && $0.generation == player.queueGeneration } ?? false
        return Look(entry: queue.current?.id, entries: queue.main.count + queue.upNext.count, upcoming: queue.upcomingCount,
                    generation: player.queueGeneration, isPlaying: player.isPlaying,
                    sounds: player.isPlaying && (sounded || player.position > 0), previewing: model.previewPlayer.isActive,
                    hasEnded: player.hasEnded,
                    failed: player.lastError != nil, repeats: player.repeatMode != .off, shuffled: player.isShuffled, isOn: isOn, count: count,
                    ready: model.audioMuseReady, connected: model.audioMuseConnection != nil,
                    building: model.queueBuilder.isBuilding)
    }

    /// On, connected and online (`audioMuseReady`), repeat off, something in the queue, and no Automix or Play top songs
    /// being built (plan decision 18).
    private func mayRun(_ model: AppModel) -> Bool {
        isOn && model.player.repeatMode == .off && model.player.queue.current != nil && model.audioMuseReady
            && !model.queueBuilder.isBuilding
    }

    /// Looks at the queue as it is now and starts what is due. Safe to call at any time.
    func evaluate() {
        guard let model else { return }
        let player = model.player
        noteStart(model)
        noteListening(model)
        syncLined(model)
        noteShuffle(model)
        if player.repeatMode != .off { takeOut(upcomingLined(model), model) }   // repeat repeats what the user chose
        if !isOn || model.audioMuseConnection == nil { (failures, restUntil) = (0, nil) }
        guard mayRun(model), let current = player.queue.current else {
            stopWork()
            tried = nil
            return
        }
        guard player.isPlaying, !player.hasEnded, work == nil, tried != current.id, origin != .aurral else { return }
        if let restUntil, now() < restUntil { return }
        guard origin == .unknown || songsToLineUp(model) > 0 else { return }
        guard let connection = model.audioMuseConnection, let client = model.audioMuse else { return }
        tried = current.id
        run += 1
        let ticket = Ticket(run: run, account: model.navidromeScope, generation: player.queueGeneration, connection: connection)
        work = Task { [weak self] in await self?.topUp(ticket, client: client) }
    }

    private func stopWork() {
        work?.cancel()
        work = nil
        run += 1
    }

    private func songsToLineUp(_ model: AppModel) -> Int {
        KeepPlayingPlan.songsToLineUp(count: count, upcoming: model.player.queue.upcomingCount)
    }

    /// Another queue (or an empty one filled): whose it is isn't known yet, and nothing in it was lined up here.
    private func noteStart(_ model: AppModel) {
        let player = model.player, generation = player.queueGeneration
        if let start, start.generation == generation, !start.songIds.isEmpty || player.queue.current == nil { return }
        stopWork()
        let from = from?.generation == generation ? from : nil
        start = Start(generation: generation, playlistId: from?.playlistId, aurral: from?.aurral ?? false,
                      songIds: player.queue.main.map(\.song.id))
        (lined, places, tried, ranOut) = ([:], [:], nil, nil)
        (played, wasShuffled) = ([], player.isShuffled)
        origin = from?.aurral == true ? .aurral : .unknown
        foundNone = false
    }

    /// What started, what was heard to its end and what was skipped.
    private func noteListening(_ model: AppModel) {
        let player = model.player, current = player.queue.current
        func left(_ id: UUID) -> Int { player.leftNaturally.count { $0 == id } }
        if let was = playing, was.entry.id != current?.id || was.generation != player.queueGeneration {
            if was.generation == player.queueGeneration { noteLeft(was, byItself: left(was.entry.id) > was.leftBefore, model) }
            playing = nil
        }
        guard let current else { return }
        var now = playing ?? Playing(entry: current, generation: player.queueGeneration, leftBefore: left(current.id))
        now.ended = player.hasEnded
        now.failed = player.lastError != nil
        if player.isPlaying {
            sleepTimerFired = false
            previewed = false
            ranOut = nil
            now.started = true
            if !now.sounded, player.position > 0 {
                now.sounded = true
                remember(current.song.id, model)
            }
            if lined[current.id] != nil { played.insert(current.id) }
        }
        playing = now
        if model.previewPlayer.isActive { previewed = true }
        if player.ranOut, ranOut?.entry != current.id { ranOut = (current.id, self.now()) }
    }

    /// A song moved past: heard to its end, or skipped (it is behind the song playing now, and it neither ended nor failed).
    /// Previous, a song taken out and a new queue are none of these.
    private func noteLeft(_ was: Playing, byItself: Bool, _ model: AppModel) {
        let song = was.entry.song
        if byItself || was.ended {
            heard = (heard + [song.id]).suffix(50)
            skipped.remove(song.id)
            return
        }
        let queue = model.player.queue
        guard was.started, !was.failed, let now = queue.currentIndex,
              queue.main[..<now].contains(where: { $0.id == was.entry.id }) else { return }
        skipped.insert(song.id)
        skippedArtists = (skippedArtists + [song.artist]).suffix(200)
    }

    /// Kept only with AudioMuse-AI connected, the switch on or off, so it is right when it is switched on.
    private func remember(_ id: String, _ model: AppModel) {
        guard model.audioMuseConnection != nil, let scope = model.navidromeScope else { return }
        var songs = remembered(scope, model)
        songs.note(id, now: now())
        memory = (scope, songs)
        writer.save(songs, to: RecentSongStore(root: model.dataDirectory, scope: scope))
    }

    private func remembered(_ scope: String, _ model: AppModel) -> RecentSongMemory {
        if let memory, memory.scope == scope { return memory.songs }
        let songs = RecentSongStore(root: model.dataDirectory, scope: scope).load(now: now())
        memory = (scope, songs)
        return songs
    }

    // MARK: - The lined-up songs

    /// A lined-up song the user moved is theirs now; one they took out isn't offered again this session.
    private func syncLined(_ model: AppModel) {
        guard !lined.isEmpty else { return }
        let player = model.player
        for id in player.movedByHand { lined[id] = nil }
        let inQueue = Set((player.queue.main + player.queue.upNext).map(\.id))
        for (id, song) in lined where !inQueue.contains(id) {
            lined[id] = nil
            if !player.replaced.contains(id) { turnedDown.insert(song) }   // an Automix replaced them, not the user
        }
    }

    /// Shuffle puts everything but the current song in front again, played songs too, and turning it off can too. The user's
    /// songs play again, as they always have; a lined-up song doesn't (decision 20), and no more than the number stay.
    private func noteShuffle(_ model: AppModel) {
        guard model.player.isShuffled != wasShuffled else { return }
        wasShuffled = model.player.isShuffled
        let coming = model.player.queue.upcoming.map(\.id).filter { lined[$0] != nil }
        let unplayed = coming.filter { !played.contains($0) }
        takeOut(Set(coming).subtracting(unplayed.prefix(count)), model)
    }

    private func upcomingLined(_ model: AppModel) -> Set<UUID> {
        Set(model.player.queue.upcoming.map(\.id).filter { lined[$0] != nil })
    }

    private func takeOut(_ ids: Set<UUID>, _ model: AppModel) {
        guard !ids.isEmpty else { return }
        for id in ids { lined[id] = nil }
        model.player.removeUpcoming(ids)
    }

    // MARK: - One top-up

    /// What was true when the work began (plan decision 22).
    private struct Ticket {
        var run: Int
        var account: String?
        var generation: Int
        var connection: AudioMuseConnection
    }

    /// The model, while everything the ticket says still holds: asked after every wait.
    private func holds(_ ticket: Ticket) -> AppModel? {
        guard let model, ticket.run == run, !Task.isCancelled, mayRun(model), model.navidromeScope == ticket.account,
              model.player.queueGeneration == ticket.generation, model.audioMuseConnection == ticket.connection else { return nil }
        return model
    }

    private enum Outcome {
        /// As many songs as were wanted, or none are wanted any more.
        case done
        /// Fewer than wanted, or whose queue it is can't be said: until the next song.
        case short(found: Bool)
        case waits
        /// Something changed meanwhile: nothing was added.
        case stale
        case failed
    }

    private func topUp(_ ticket: Ticket, client: AudioMuseClient) async {
        let outcome: Outcome
        do {
            outcome = try await lineUp(ticket, client: client)
        } catch is CancellationError {
            outcome = holds(ticket) == nil ? .stale : .waits   // never a failure
        } catch where (error as? URLError)?.code == .cancelled {
            outcome = holds(ticket) == nil ? .stale : .waits
        } catch {
            outcome = holds(ticket) == nil ? .stale : .failed
        }
        guard ticket.run == run else { return }   // stopped: another may be under way
        work = nil
        switch outcome {
        case .done:
            (failures, restUntil, foundNone, tried) = (0, nil, false, nil)
        case .short(let found):
            (failures, restUntil, foundNone) = (0, nil, !found)
        case .waits:
            break
        case .stale:
            tried = nil
        case .failed:
            failures += 1
            foundNone = true
            if failures >= Self.failuresBeforeRest { restUntil = now().addingTimeInterval(Self.restsFor) }
        }
        evaluate()
    }

    private func lineUp(_ ticket: Ticket, client: AudioMuseClient) async throws -> Outcome {
        // Libraries never read are neither one library nor all of them: nothing can be placed, so they are read first.
        if model?.knownMusicFolderIds?.isEmpty ?? true {
            _ = try await bounded { await $0.refreshMusicFolders() }
            guard let model = holds(ticket) else { return .stale }
            guard model.knownMusicFolderIds?.isEmpty == false else { return .waits }
        }
        if origin == .unknown {
            let whose = try await whoseQueue()
            guard holds(ticket) != nil else { return .stale }
            origin = whose
            guard whose == .own else { return .waits }
        }
        guard let model = holds(ticket) else { return .stale }
        guard songsToLineUp(model) > 0 else { return .done }

        guard let seeds = try await seeds(ticket) else { return .stale }
        let answers = try await answers(to: seeds, ticket, client: client)
        guard holds(ticket) != nil else { return .stale }
        guard !answers.isEmpty else { return .short(found: false) }
        return try await place(answers, ticket)
    }

    /// Chooses against the queue as it is now, reads what it hasn't met from the library, and chooses again until every
    /// choice is known to be fit; then adds them, with no wait between the choice and the add.
    private func place(_ answers: [(seed: String, answer: WeightedAnswer)], _ ticket: Ticket) async throws -> Outcome {
        for round in 0...Self.lookupRounds {
            guard let model = holds(ticket) else { return .stale }
            let player = model.player, wanted = songsToLineUp(model)
            guard wanted > 0 else { return .done }
            guard !player.hasEnded || mayCarryOn(model) else { return .stale }
            let bars = Bars(model)
            let unfit = bars.aurral.union(turnedDown).union(places.filter { !bars.isFit($0.value) }.map(\.key))
            func picks(_ wanted: Int) -> [SimilarSong] {
                KeepPlayingPlan.picks(answers: answers.filter { !skipped.contains($0.seed) }.map(\.answer),
                                      queue: inOrder(player.queue).map { SimilarSong(id: $0.song.id, title: $0.song.title, artist: $0.song.artist) },
                                      recent: model.navidromeScope.map { remembered($0, model).plays } ?? [], now: now(),
                                      skippedArtists: skippedArtists, barred: unfit, wanted: wanted)
            }
            let chosen = picks(wanted)
            if chosen.allSatisfy({ places[$0.id] != nil }) || round == Self.lookupRounds {
                let songs = chosen.compactMap { places[$0.id]??.song }
                guard !songs.isEmpty else { return .short(found: false) }
                add(songs, model)
                return songs.count == wanted ? .done : .short(found: true)
            }
            // The first round reads only what is wanted; once some were unfit, more at a time.
            try await read((round == 0 ? chosen : picks(60)).map(\.id))
        }
        return .short(found: false)
    }

    private func add(_ songs: [Song], _ model: AppModel) {
        let player = model.player, carriesOn = player.hasEnded
        player.addToEnd(songs)
        for entry in player.queue.main.suffix(songs.count) { lined[entry.id] = entry.song.id }
        guard carriesOn else { return }
        noteListening(model)   // fix round 1 (M1): it ended, perhaps this very moment: heard, not skipped
        player.next()   // the queue ran out while the answer was on its way (plan decision 23)
    }

    /// The queue ran out by itself a moment ago: not by the sleep timer (fired, or fading now), "end of song", a call or
    /// the headphones going, and nothing else plays.
    private func mayCarryOn(_ model: AppModel) -> Bool {
        let player = model.player
        guard player.ranOut, !sleepTimerFired, !previewed, !player.stopsAfterCurrent, !model.previewPlayer.isActive,
              model.sleepTimer.remaining(at: now()).map({ $0 > 0 }) ?? true else { return false }
        guard let ranOut, ranOut.entry == player.queue.current?.id else { return true }   // it ended this moment
        return now().timeIntervalSince(ranOut.at) <= Self.carryOnWithin
    }

    // MARK: - Seeds and answers

    /// The queue in its order: what played, what plays, Play next, the rest.
    private func inOrder(_ queue: PlayQueue) -> [QueueEntry] {
        let next = queue.currentIndex.map { $0 + 1 } ?? queue.main.count
        return Array(queue.main[..<next]) + queue.upNext + queue.main[next...]
    }

    /// The songs to follow, none of them a find, Aurral's or gone from the library; nil when the ticket no longer holds.
    private func seeds(_ ticket: Ticket) async throws -> KeepPlayingPlan.Seeds? {
        for round in 0... {
            guard let model = holds(ticket) else { return nil }
            let queue = inOrder(model.player.queue)
            let bars = Bars(model)
            let never = bars.aurral.union(queue.map(\.song).filter(bars.isFind).map(\.id))
                .union(places.filter { !bars.isOwn($0.value) }.map(\.key))
            var seeds = KeepPlayingPlan.seeds(queue: queue.map { .init(id: $0.song.id, chosen: lined[$0.id] == nil) },
                                              heard: heard, skipped: skipped, barred: never)
            let unread = (seeds.asks.map(\.id) + seeds.earlier).filter { places[$0] == nil }
            if unread.isEmpty { return seeds }
            if round == Self.lookupRounds {
                seeds.asks.removeAll { places[$0.id] == nil }
                seeds.earlier = []
                return seeds
            }
            try await read(unread)
        }
        return nil
    }

    /// One answer per song asked, two at a time. A song AudioMuse-AI hasn't heard has none; when it knows none of them, the
    /// earlier ones are tried one by one. Throws only when nothing at all answered.
    private func answers(to seeds: KeepPlayingPlan.Seeds, _ ticket: Ticket,
                         client: AudioMuseClient) async throws -> [(seed: String, answer: WeightedAnswer)] {
        var found: [(seed: String, answer: WeightedAnswer)] = []
        var failure: (any Error)?
        func take(_ id: String, _ weight: Double, _ result: Result<[SimilarSong], any Error>) throws {
            switch result {
            case .success(let songs): found.append((id, WeightedAnswer(weight: weight, songs: songs)))
            case .failure(AudioMuseError.unknownSong): break
            case .failure(let error): failure = error
            }
            try Task.checkCancellation()
        }
        @Sendable func ask(_ id: String?) async -> Result<[SimilarSong], any Error>? {
            guard let id else { return nil }
            do { return .success(try await client.similar(KeepPlayingPlan.request(id))) } catch { return .failure(error) }
        }
        var rest = seeds.asks[...]
        while let first = rest.popFirst() {
            let second = rest.popFirst()
            async let one = ask(first.id)
            async let two = ask(second?.id)
            let (a, b) = await (one, two)
            if let a { try take(first.id, first.weight, a) }
            if let second, let b { try take(second.id, second.weight, b) }
        }
        var earlier = seeds.earlier[...]
        while found.isEmpty, failure == nil, holds(ticket) != nil, let id = earlier.popFirst() {
            if let result = await ask(id) { try take(id, 1, result) }
        }
        if !found.isEmpty {
            model?.noteAudioMuse(.success(()), for: ticket.connection)
        } else if let failure {
            if let known = failure as? AudioMuseError { model?.noteAudioMuse(.failure(known), for: ticket.connection) }
            throw failure
        }
        return found
    }

    // MARK: - What may never line up, and whose queue it is

    /// What the app knows of finds, Aurral's copies and the libraries it lists, read once for a round (the copies' ids come
    /// from `UserDefaults`, up to 10,000 of them).
    private struct Bars {
        var aurral: Set<String>
        var aurralLibraries: Set<Int>
        var finds: Int?
        /// The server's libraries, and those Magpie lists (nil: all of them).
        var libraries: [Int]
        var listed: [Int]?
        var isFind: (Song) -> Bool

        @MainActor init(_ model: AppModel) {
            aurral = model.knownAurralSongIds
            aurralLibraries = model.discoverLibraryIds
            finds = model.findsLibraryId
            libraries = model.knownMusicFolderIds ?? []
            listed = model.listedLibraryIds
            isFind = { [findsIdentity = model.findsIdentity] in findsIdentity.isFind($0) }
        }

        /// Known to be one of Aurral's copies: by id, in its library, or lying in one of its folders.
        func isKnownAurrals(_ place: SongPlace) -> Bool {
            aurral.contains(place.song.id) || place.song.libraryId.map(aurralLibraries.contains) == true
                || place.lies(inFolderNamed: KeepPlaying.aurralFolders)
        }

        /// One of Aurral's copies, as far as can be told: a song whose place isn't known counts as one (`mayLie`).
        func isAurrals(_ place: SongPlace) -> Bool {
            isKnownAurrals(place) || place.mayLie(inFolderNamed: KeepPlaying.aurralFolders)
        }

        /// The user's own: in the library, and not a find, one of Aurral's copies or a song only the phone has.
        func isOwn(_ place: SongPlace?) -> Bool {
            guard let place else { return false }
            return !isFind(place.song) && !isAurrals(place) && !OfflineCatalog.isLocalId(place.song.id)
                && (finds == nil || place.song.libraryId != finds)
        }

        /// May line up: the user's own, from a library Magpie lists (as everywhere else in the app). A library the app hasn't
        /// read of isn't listed, and with several a song must say which it is in.
        func isFit(_ place: SongPlace?) -> Bool {
            guard let place, isOwn(place) else { return false }
            guard let library = place.song.libraryId else { return libraries.count == 1 }
            return (listed ?? libraries).contains(library)
        }
    }

    nonisolated static let aurralFolders: Set<String> = ["_playlists", "_flows", "aurral-weekly-flow"]

    /// A read of the library, given up after `lookupWait`: one that hangs is a failure like any other, and the next song
    /// tries again.
    private func bounded<T: Sendable>(_ read: @escaping @MainActor @Sendable (AppModel) async throws -> T) async throws -> T {
        try await Deadline.run(Self.lookupWait, sleep: sleep) { @MainActor [weak model] in
            guard let model else { throw CancellationError() }
            return try await read(model)
        }.get()
    }

    /// One read of the library for `ids`: where each lies; one it doesn't answer for isn't there. A failure throws.
    private func read(_ ids: [String]) async throws {
        guard let model, !ids.isEmpty else { return }
        let libraries = model.knownMusicFolderIds ?? []
        let found = try await bounded { model in
            try await model.request { try await $0.songPlaces(ids: ids, libraries: libraries) }
        }
        let byId = Dictionary(found.map { ($0.song.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in ids { places.updateValue(byId[id], forKey: id) }
    }

    /// Plan decision 26 and the owner's Q1: never a queue started from an Aurral flow or playlist, and unknown is no. A
    /// playlist's is proven by its file and Aurral's own list (`NavidromePlaylistProof`, decision 25). A queue nobody named
    /// a playlist for (an album, an artist, a song; or a page that shows only what is on the phone) is Aurral's when its
    /// songs are: one of Aurral's copies among them, or all of them in one of Aurral's playlists on the phone.
    private func whoseQueue() async throws -> Origin {
        guard let model, let start else { return .unknown }
        let aurrals = model.suggestionAurralIds
        if let id = start.playlistId {
            if aurrals.contains(id) { return .aurral }
            let file = try await bounded { await $0.playlistFile(of: id) }
            if case .at(let path) = file, NavidromePlaylistProof.isAurralPath(path) { return .aurral }
            return NavidromePlaylistProof.allowed(id: id, file: file, aurralIds: model.suggestionAurralIds,
                                                  aurralConnected: model.aurralSetUp, aurralRead: model.aurralPlaylistsRead)
                ? .own : .unknown
        }
        let ids = Set(start.songIds)
        if !ids.isDisjoint(with: model.knownAurralSongIds) { return .aurral }
        if await isOnPhoneFrom(aurrals, ids, model) { return .aurral }
        let sample = Array(start.songIds.prefix(100)).filter { places[$0] == nil }
        try await read(sample)
        let known = start.songIds.prefix(100).compactMap { places[$0] ?? nil }
        let bars = Bars(model)
        if known.contains(where: bars.isKnownAurrals) { return .aurral }
        let unplaced = known.filter(bars.isAurrals)
        for place in unplaced { places[place.song.id] = nil }   // read again at the next song
        return known.isEmpty || !unplaced.isEmpty ? .unknown : .own
    }

    /// Whether `songs` (two or more, or the whole of it) are all in one of `playlists` as the phone has it.
    func isOnPhoneFrom(_ playlists: Set<String>, _ songs: Set<String>, _ model: AppModel) async -> Bool {
        guard !playlists.isEmpty, !songs.isEmpty else { return false }
        let catalog = await model.offlineCatalog
        let saved = await model.savedFlowSongs(on: catalog).filter { playlists.contains($0.key) }
        return playlists.contains { id in
            let held = Set(catalog.songs(inPlaylist: id).map(\.id)).union(saved[id] ?? [])
            return songs.isSubset(of: held) && (songs.count > 1 || held.count == 1)
        }
    }

    // MARK: - Tests

    /// Looks now and waits until nothing is under way.
    func settle() async {
        evaluate()
        while let work { await work.value }
        await writer.flush()
    }

    /// The entries lined up and still to play.
    var linedUp: Set<UUID> {
        guard let model else { return [] }
        syncLined(model)
        return upcomingLined(model)
    }
}
