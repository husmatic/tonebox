import Foundation
import AVFoundation
import MediaPlayer
import SwiftUI // Array.move(fromOffsets:) / remove(atOffsets:)

enum RepeatMode {
    case off, all, one

    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    var symbol: String { self == .one ? "repeat.1" : "repeat" }
}

@MainActor
final class AudioPlayer: NSObject, ObservableObject {
    @Published private(set) var queue: [Song] = []
    @Published private(set) var index = 0
    @Published private(set) var isPlaying = false
    @Published var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var shuffle = false
    @Published private(set) var repeatMode: RepeatMode = .off
    /// A streamed song is waiting for data (starting up, or the connection stalled).
    @Published private(set) var isBuffering = false
    /// Why streaming stopped, for an alert; set to nil to dismiss.
    @Published var streamError: String?

    var current: Song? { queue.indices.contains(index) ? queue[index] : nil }
    var upNext: ArraySlice<Song> { queue.indices.contains(index) ? queue[(index + 1)...] : [] }

    /// Queue order before shuffling, so turning shuffle off restores it.
    private var unshuffled: [Song] = []
    private var player: AVAudioPlayer?
    /// Songs streamed from the web (Discover) play through AVPlayer; files play through AVAudioPlayer.
    /// At most one of `player` and `stream` is set.
    private var stream: AVPlayer?
    private var streamObservers: [NSObjectProtocol] = []
    /// Counts streams started and stopped, so a late signal from an earlier stream is ignored.
    private var streamGeneration = 0
    /// The current stream song's length as the catalogue gave it (YouTube Music's stated duration).
    /// Used to end a stream whose media is padded with trailing silence or over-reports its length.
    private var streamCatalogueDuration: Double = 0
    /// A YouTube song already re-resolved once after it broke (its id), so a bad address doesn't loop.
    private var streamRetriedFor: String?
    /// The song we've already looked the next track up for, so look-ahead fires once per song.
    private var aheadResolvedFor: String?
    private var ticker: Timer?
    private var failedInARow = 0

    override init() {
        super.init()
        configureSession()
        setupRemoteCommands()
        observeSession()
    }

    // MARK: Playback control

    func play(_ songs: [Song], startAt startIndex: Int = 0, shuffled: Bool = false) {
        guard !songs.isEmpty else { return }
        let start = songs.indices.contains(startIndex) ? startIndex : 0
        unshuffled = songs
        if shuffled {
            var rest = songs
            let first = rest.remove(at: Int.random(in: rest.indices))
            queue = [first] + rest.shuffled()
            index = 0
            shuffle = true
        } else {
            queue = songs
            index = start
            shuffle = false
        }
        failedInARow = 0
        startCurrent()
    }

    func toggle() { isPlaying ? pause() : resume() }

    func pause() {
        player?.pause()
        stream?.pause()
        isBuffering = false
        isPlaying = false
        stopTicker()
        updateNowPlaying()
    }

    func resume() {
        if let stream {
            activateSession()
            stream.play()
            isPlaying = true
            startTicker()
            updateNowPlaying()
            return
        }
        guard player != nil else {
            if current != nil { startCurrent() }
            return
        }
        activateSession()
        player?.play()
        isPlaying = true
        startTicker()
        updateNowPlaying()
    }

    func next() { advance(auto: false) }

    func previous() {
        if currentTime > 3 || index == 0 {
            seek(to: 0)
        } else {
            index -= 1
            startCurrent()
        }
    }

    func jump(to queueIndex: Int) {
        guard queue.indices.contains(queueIndex) else { return }
        index = queueIndex
        startCurrent()
    }

    func seek(to time: Double) {
        let clamped = min(max(0, time), duration)
        player?.currentTime = clamped
        stream?.seek(to: CMTime(seconds: clamped, preferredTimescale: 600))
        currentTime = clamped
        updateNowPlaying()
    }

    /// Jump back or ahead within the song (±15 s buttons). Skipping past the end moves to the next song.
    func skip(by seconds: Double) {
        guard current != nil else { return }
        let target = currentTime + seconds
        if seconds > 0, duration > 0, target >= duration - 0.5 { next(); return }
        seek(to: target)
    }

    func playNext(_ songs: [Song]) {
        guard current != nil else { play(songs); return }
        queue.insert(contentsOf: songs, at: index + 1)
        unshuffled.append(contentsOf: songs)
    }

    func addToQueue(_ songs: [Song]) {
        guard current != nil else { play(songs); return }
        queue.append(contentsOf: songs)
        unshuffled.append(contentsOf: songs)
    }

    func toggleShuffle() {
        guard let now = current else { shuffle.toggle(); return }
        if shuffle {
            queue = unshuffled
            index = queue.firstIndex(of: now) ?? 0
            shuffle = false
        } else {
            unshuffled = queue
            var rest = queue
            rest.remove(at: index)
            queue = [now] + rest.shuffled()
            index = 0
            shuffle = true
        }
    }

    func cycleRepeat() { repeatMode = repeatMode.next }

    /// Removes items from "Up Next" (offsets are relative to the first upcoming song).
    func removeUpcoming(atOffsets offsets: IndexSet) {
        let absolute = IndexSet(offsets.map { $0 + index + 1 })
        let removed = absolute.map { queue[$0] }
        queue.remove(atOffsets: absolute)
        for song in removed {
            if let i = unshuffled.firstIndex(of: song) { unshuffled.remove(at: i) }
        }
    }

    func moveUpcoming(fromOffsets source: IndexSet, toOffset destination: Int) {
        var upcoming = Array(upNext)
        upcoming.move(fromOffsets: source, toOffset: destination)
        queue = Array(queue[...index]) + upcoming
    }

    /// Called after songs are deleted from the library.
    func forget(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        let playingRemoved = current.map { ids.contains($0.id) } ?? false
        let before = queue[..<min(index, queue.count)].filter { ids.contains($0.id) }.count
        queue.removeAll { ids.contains($0.id) }
        unshuffled.removeAll { ids.contains($0.id) }
        index = max(0, index - before)
        if playingRemoved {
            player?.stop()
            player = nil
            stopStream()
            if queue.indices.contains(index) { startCurrent() } else { stop() }
        }
    }

    func stop() {
        player?.stop()
        player = nil
        stopStream()
        queue = []
        unshuffled = []
        index = 0
        isPlaying = false
        currentTime = 0
        duration = 0
        stopTicker()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: Internal

    private func advance(auto: Bool) {
        if auto && repeatMode == .one {
            seek(to: 0)
            resume()
            return
        }
        if index + 1 < queue.count {
            index += 1
            startCurrent()
        } else if repeatMode != .off && !queue.isEmpty {
            index = 0
            startCurrent()
        } else {
            // End of the queue: park on the last song, paused at the start (like Music.app).
            pause()
            seek(to: 0)
        }
    }

    private func startCurrent() {
        guard let song = current else { return }
        streamRetriedFor = nil
        aheadResolvedFor = nil
        activateSession()
        player?.stop()
        player = nil
        stopStream()
        if song.isRemote {
            startStream(song)
            return
        }
        do {
            let p = try AVAudioPlayer(contentsOf: song.url)
            p.delegate = self
            p.prepareToPlay()
            player = p
            duration = p.duration
            currentTime = 0
            p.play()
            isPlaying = true
            failedInARow = 0
            startTicker()
            updateNowPlaying()
            Task { await loadArtworkIntoNowPlaying(for: song) }
        } catch {
            // Unsupported/corrupt/missing file: skip ahead, but don't spin through a broken queue forever.
            failedInARow += 1
            player = nil
            if failedInARow < queue.count, index + 1 < queue.count || repeatMode != .off {
                advance(auto: false)
            } else {
                isPlaying = false
                stopTicker()
            }
        }
    }

    // MARK: Streaming (songs from Discover)

    private func startStream(_ song: Song, fresh: Bool = false) {
        streamGeneration += 1
        let generation = streamGeneration
        duration = song.duration
        streamCatalogueDuration = song.duration
        currentTime = 0
        isBuffering = true
        isPlaying = true
        startTicker()           // shows the song as loading; tickStream is a no-op until `stream` is set
        updateNowPlaying()
        Task { await loadArtworkIntoNowPlaying(for: song) }

        // A song from the web that isn't a YouTube link (none at present) plays straight from its URL.
        guard let videoId = Self.youTubeVideoId(song.url) else {
            beginStream(song, url: song.url, userAgent: nil, generation: generation)
            return
        }
        // A YouTube song carries only a video id. Its audio address is found now, as the song starts
        // (and it expires, so it's always found fresh rather than kept with the song).
        Task { @MainActor in
            do {
                guard let found = try await YouTubeAudio.shared.find(videoId: videoId, title: song.title, artist: song.artist, durationSeconds: song.duration, fresh: fresh) else {
                    guard self.streamGeneration == generation else { return }
                    self.streamResolutionFailed(nil)
                    return
                }
                guard self.streamGeneration == generation else { return }
                self.beginStream(song, url: found.url, userAgent: found.userAgent, generation: generation)
            } catch is CancellationError {
                return
            } catch {
                guard self.streamGeneration == generation else { return }
                self.streamResolutionFailed(error)
            }
        }
    }

    /// Opens a resolved stream URL in AVPlayer, with the client's user agent where one is needed.
    private func beginStream(_ song: Song, url: URL, userAgent: String?, generation: Int) {
        guard streamGeneration == generation else { return } // a newer song was picked while resolving
        var options: [String: Any]? = nil
        if let userAgent {
            options = ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": userAgent]]
        }
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: options))
        let p = AVPlayer(playerItem: item)
        stream = p
        isBuffering = true
        let center = NotificationCenter.default
        streamObservers = [
            center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.streamGeneration == generation else { return }
                    self.advance(auto: true)
                }
            },
            // The connection dropped mid-song: the item stops without ever reporting "failed".
            center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.streamGeneration == generation else { return }
                    self.streamFailed()
                }
            },
        ]
        p.play()
        isPlaying = true
        updateNowPlaying()
    }

    /// The YouTube video id carried by a `ytmusic:///<id>` URL, or nil for any other URL.
    static func youTubeVideoId(_ url: URL) -> String? { YTPlayback.videoId(from: url) }

    /// The audio address couldn't be found: no playable stream, a bot check, or no connection.
    private func streamResolutionFailed(_ error: Error?) {
        isBuffering = false
        stopStream()
        failedInARow += 1
        var message = "This song couldn't be played from YouTube Music."
        if let error {
            if error is YTBotCheck {
                message = "YouTube Music is asking this app to prove it isn't a bot. Give it a few minutes and try again."
            } else if let urlError = error as? URLError,
                      [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(urlError.code) {
                message = "Your iPhone isn't connected to the internet."
            }
        }
        if failedInARow < min(max(queue.count, 1), 3), index + 1 < queue.count || repeatMode != .off {
            advance(auto: false)
        } else {
            isPlaying = false
            stopTicker()
            updateNowPlaying()
            streamError = message
        }
    }

    private func stopStream() {
        for observer in streamObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        streamObservers = []
        streamGeneration += 1
        stream?.pause()
        stream = nil
        isBuffering = false
    }

    /// Called by the ticker while a stream is the current player.
    private func tickStream(_ s: AVPlayer) {
        guard let item = s.currentItem else { return }
        if item.status == .failed {
            streamFailed()
            return
        }
        let now = s.currentTime().seconds
        if now.isFinite {
            currentTime = now
            if now > 1 { failedInARow = 0; streamRetriedFor = nil } // playing well: a later failure is new
        }
        // Decide the song's true length. YouTube sometimes serves audio whose container is padded with
        // minutes of trailing silence (or over-reports its length), so the stream's duration runs far
        // past where the song ends. When the catalogue told us the real length and the stream claims
        // much more, trust the catalogue: show it, and end the song there instead of playing silence.
        let total = item.duration.seconds
        let catalogue = streamCatalogueDuration
        if catalogue > 0, total.isFinite, total > catalogue + 8 {
            if abs(duration - catalogue) > 0.5 { duration = catalogue; updateNowPlaying() }
            if now.isFinite, now >= catalogue {
                advance(auto: true)
                return
            }
        } else if total.isFinite, total > 0, abs(total - duration) > 0.5 {
            // No padding: the catalogue length was missing or only rounded; trust the stream.
            duration = total
            updateNowPlaying()
        }
        let waiting = s.timeControlStatus == .waitingToPlayAtSpecifiedRate
        if waiting != isBuffering { isBuffering = waiting }

        // A little into the song, find the next YouTube track's address so it starts at once.
        if now > 15, aheadResolvedFor != current?.id, index + 1 < queue.count,
           let nextVideo = Self.youTubeVideoId(queue[index + 1].url) {
            aheadResolvedFor = current?.id
            let next = queue[index + 1]
            let (t, a, d) = (next.title, next.artist, next.duration)
            Task { _ = try? await YouTubeAudio.shared.find(videoId: nextVideo, title: t, artist: a, durationSeconds: d) }
        }
    }

    /// No connection, or the source refused: try the next song, but give up after three in a row
    /// instead of spinning through a whole dead queue.
    private func streamFailed() {
        guard stream != nil else { return } // already handled (both failure signals can fire)
        let song = current
        stopStream()
        // One fresh re-resolve for a YouTube song whose address may have expired or dropped.
        if let song, Self.youTubeVideoId(song.url) != nil, streamRetriedFor != song.id {
            streamRetriedFor = song.id
            startStream(song, fresh: true)
            return
        }
        failedInARow += 1
        if failedInARow < min(queue.count, 3), index + 1 < queue.count || repeatMode != .off {
            advance(auto: false)
        } else {
            isPlaying = false
            stopTicker()
            updateNowPlaying()
            streamError = "Check your internet connection and try again."
        }
    }

    private func configureSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    }

    private func activateSession() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private func observeSession() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let info = note.userInfo
            let type = (info?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
            let opts = (info?[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map { AVAudioSession.InterruptionOptions(rawValue: $0) }
            Task { @MainActor in
                guard let self else { return }
                switch type {
                case .began?:
                    if self.isPlaying { self.pause(); self.resumeAfterInterruption = true }
                case .ended?:
                    if self.resumeAfterInterruption, opts?.contains(.shouldResume) == true { self.resume() }
                    self.resumeAfterInterruption = false
                default:
                    break
                }
            }
        }
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                .flatMap { AVAudioSession.RouteChangeReason(rawValue: $0) }
            // Headphones unplugged / Bluetooth gone: pause instead of blasting the speaker.
            if reason == .oldDeviceUnavailable {
                Task { @MainActor in self?.pause() }
            }
        }
    }

    private var resumeAfterInterruption = false

    private func startTicker() {
        stopTicker()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if let p = self.player {
                    self.currentTime = p.currentTime
                } else if let s = self.stream {
                    self.tickStream(s)
                }
            }
        }
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    // MARK: Now Playing / remote commands

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }; return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }; return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }; return .success
        }
        c.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }; return .success
        }
        c.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }; return .success
        }

        // ±15 s on the lock screen and Control Center. iOS shows either track buttons or skip-interval
        // buttons there, not both, so the track commands are switched off to make the skip buttons appear.
        c.nextTrackCommand.isEnabled = false
        c.previousTrackCommand.isEnabled = false
        c.skipBackwardCommand.preferredIntervals = [15]
        c.skipBackwardCommand.isEnabled = true
        c.skipBackwardCommand.addTarget { [weak self] event in
            let s = (event as? MPSkipIntervalCommandEvent)?.interval ?? 15
            Task { @MainActor in self?.skip(by: -s) }; return .success
        }
        c.skipForwardCommand.preferredIntervals = [15]
        c.skipForwardCommand.isEnabled = true
        c.skipForwardCommand.addTarget { [weak self] event in
            let s = (event as? MPSkipIntervalCommandEvent)?.interval ?? 15
            Task { @MainActor in self?.skip(by: s) }; return .success
        }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(to: e.positionTime) }
            return .success
        }
    }

    private func updateNowPlaying() {
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        if let song = current {
            info[MPMediaItemPropertyTitle] = song.title
            info[MPMediaItemPropertyArtist] = song.artist
            info[MPMediaItemPropertyAlbumTitle] = song.album
        }
        info[MPMediaItemPropertyPlaybackDuration] = duration
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtworkIntoNowPlaying(for song: Song) async {
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyArtwork] = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        guard let image = await ArtworkLoader.shared.image(for: song) else { return }
        // Make sure we're still on the same track before applying.
        guard current?.id == song.id else { return }
        info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

extension AudioPlayer: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.advance(auto: true) }
    }
}
