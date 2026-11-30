import MagpieCore
import Observation
import Playback

extension AppModel {
    /// What a song streams at right now: Wi-Fi or mobile quality by the network (Low Data Mode counts as mobile).
    var currentStreamQuality: StreamQuality { preferences.playback.quality(for: network.status) }

    static let transcodeHint = "Your server couldn't convert this song; playing the original"
    /// Round 27 P (D278): while a dropped converted stream is picked up (plan §8).
    static let reconnectingHint = "Connection dropped. Picking up where it left off…"

    func dismissPlaybackHint() {
        playbackHint = nil
        playbackHintSongId = nil
    }

    /// Round 27 P (D276, D278): what Now Playing's hint follows: the current song, the last fallback to the original,
    /// and the song whose dropped connection is being picked up.
    struct PlaybackHintInputs: Equatable {
        var current: String?
        var fallback: String?
        var reconnecting: String?
        /// Round 30 B (D404): the current song stopped on a failure, and whether it was streaming.
        var failed = false
        var streaming = false
    }

    /// Keeps the stream quality current, and shows the transcode hint when the player falls back to the original
    /// (once per process: one hint is a heads-up, a second is nagging).
    func watchPlaybackQuality() {
        // Round 27 P (D278, D281): a dropped stream is picked up only with a connection, and part-way only where the
        // server says it can start a conversion there (read with the other extensions, once per session).
        player.canReachServer = { [weak self] in
            guard let self else { return false }
            return self.network.status.isConnected && !self.isOffline
        }
        player.startsConversionsPartWay = { [weak self] in self?.advertisedExtensions?.contains("transcodeOffset") ?? false }
        // Round 30 B (D404): on Wi-Fi a cached copy below the Wi-Fi quality is streamed over.
        localFiles.setStreamsOver { [weak self] in self?.streamsOverCache($0) ?? false }
        qualityBox.set(currentStreamQuality)
        qualityWatch = Task { [weak self] in
            guard let network = self?.network else { return }
            let statuses = Observations { @MainActor in network.status }
            var wasOpenWiFi = Self.isOpenWiFi(network.status)   // Round 30 B (D404)
            for await status in statuses {
                guard let self else { return }
                let quality = self.currentStreamQuality
                // Round 30 B (D404): Wi-Fi came or went with the same quality: whether the upcoming songs stream over
                // a lower cached copy changed, so they are sent again.
                if Self.isOpenWiFi(status) != wasOpenWiFi {
                    wasOpenWiFi = Self.isOpenWiFi(status)
                    if quality == self.qualityBox.value { self.player.upcomingURLsChanged() }
                }
                guard quality != self.qualityBox.value else { continue }   // a change that keeps the quality
                self.qualityBox.set(quality)
                self.player.upcomingURLsChanged()
                self.cacheQualityTargetChanged()   // round 13 item 7
            }
        }
        hintWatch = Task { [weak self, player] in
            let inputs = Observations { @MainActor in
                PlaybackHintInputs(current: player.queue.current?.song.id, fallback: player.lastFallbackSongId,
                                   reconnecting: player.reconnectingSongId, failed: player.lastError != nil,
                                   streaming: player.currentURL.map { !$0.isFileURL } ?? false)
            }
            var previous: PlaybackHintInputs?
            for await now in inputs {
                guard let self else { return }
                self.playbackHintInputsChanged(now, previous: previous)
                self.streamOverCacheFailed(now)   // Round 30 B (D404)
                previous = now
            }
        }
    }

    /// Round 27 P (owner item 10, D276): the hint belongs to the song it was raised for. When another song becomes
    /// current it goes, at once and without a word (no animation, no announcement). The pick-up hint (D278) shows while
    /// the player picks the current song up and goes when sound arrives. The transcode hint still shows once a process.
    private func playbackHintInputsChanged(_ now: PlaybackHintInputs, previous: PlaybackHintInputs?) {
        if let previous, previous.current != now.current, playbackHint != nil, playbackHintSongId != now.current {
            playbackHint = nil
            playbackHintSongId = nil
        }
        if let song = now.reconnecting, song == now.current {
            playbackHint = Self.reconnectingHint
            playbackHintSongId = song
        } else if playbackHint == Self.reconnectingHint {
            playbackHint = nil
            playbackHintSongId = nil
        }
        if let song = now.fallback, song != previous?.fallback, !shownTranscodeHint {
            shownTranscodeHint = true
            playbackHint = Self.transcodeHint
            playbackHintSongId = song
        }
        readTranscodeOffsetIfStreaming()
    }

    /// Round 27 P (D278, D281): once a converted stream plays, learn whether the server starts conversions part-way
    /// (`transcodeOffset`), with the other extensions, once a session (`serverAdvertises` keeps the answer).
    private func readTranscodeOffsetIfStreaming() {
        guard advertisedExtensions == nil, session != nil, let url = player.currentURL, !url.isFileURL,
              url.scheme == "http" || url.scheme == "https", !NavidromeStreamURLs.isOriginalStream(url) else { return }
        Task { [weak self] in _ = try? await self?.serverAdvertises("transcodeOffset") }
    }
}

// Round 30 B
extension AppModel {
    /// Round 30 B (owner, 2026-11-30): whether `songId` streams at the Wi-Fi quality instead of its phone copy (D404):
    /// online on Wi-Fi without Low Data Mode, the copy is a cache entry below the quality now, and its stream hasn't
    /// failed this session. A download always plays from the phone; offline, mobile data and Low Data Mode as before.
    func streamsOverCache(_ songId: String) -> Bool {
        guard !isOffline, !reachability.isSuspect, let manager = downloads, manager.kind(of: songId) == .cache,
              let from = manager.localQualities[songId] else { return false }
        guard Self.isOpenWiFi(network.status) else { return false }
        return DownloadManager.isBelow(from, target: currentStreamQuality)
    }

    /// Round 30 B (D404): Wi-Fi without Low Data Mode, where a lower cached copy is streamed over.
    nonisolated static func isOpenWiFi(_ status: NetworkStatus) -> Bool {
        status.isConnected && !status.isCellular && !status.isConstrained
    }

    /// Round 30 B (D404): the current song's stream over its cached copy failed (the player stopped on it): the copy
    /// plays instead, from where it was, for the rest of the session. No skip.
    fileprivate func streamOverCacheFailed(_ now: PlaybackHintInputs) {
        guard now.failed, now.streaming, let song = now.current, localFiles.hasFile(song), !localFiles.streamFailed(song),
              downloads?.kind(of: song) == .cache else { return }
        localFiles.markStreamFailed(song)
        guard localFiles.url(for: song)?.isFileURL == true else { return }   // the copy itself failed earlier
        player.retryAfterFailure()
    }
}
// Round 30 B end
