import Foundation
import AVFoundation
import MediaPlayer

@MainActor
final class AudioPlayer: NSObject, ObservableObject {
    @Published private(set) var queue: [Song] = []
    @Published private(set) var index = 0
    @Published private(set) var isPlaying = false
    @Published var currentTime: Double = 0
    @Published private(set) var duration: Double = 0

    var current: Song? { queue.indices.contains(index) ? queue[index] : nil }

    private var player: AVAudioPlayer?
    private var ticker: Timer?

    override init() {
        super.init()
        configureSession()
        setupRemoteCommands()
    }

    // MARK: Playback control

    func play(_ songs: [Song], startAt startIndex: Int) {
        guard !songs.isEmpty, songs.indices.contains(startIndex) else { return }
        queue = songs
        index = startIndex
        startCurrent()
    }

    func toggle() { isPlaying ? pause() : resume() }

    func pause() {
        player?.pause()
        isPlaying = false
        stopTicker()
        updateNowPlaying()
    }

    func resume() {
        activateSession()
        player?.play()
        isPlaying = true
        startTicker()
        updateNowPlaying()
    }

    func next() {
        if index + 1 < queue.count {
            index += 1
            startCurrent()
        } else {
            pause()
            seek(to: 0)
        }
    }

    func previous() {
        if currentTime > 3 {
            seek(to: 0)
        } else if index > 0 {
            index -= 1
            startCurrent()
        } else {
            seek(to: 0)
        }
    }

    func seek(to time: Double) {
        let clamped = min(max(0, time), duration)
        player?.currentTime = clamped
        currentTime = clamped
        updateNowPlaying()
    }

    // MARK: Internal

    private func startCurrent() {
        guard let song = current else { return }
        activateSession()
        do {
            let p = try AVAudioPlayer(contentsOf: song.url)
            p.delegate = self
            p.prepareToPlay()
            player = p
            duration = p.duration
            currentTime = 0
            p.play()
            isPlaying = true
            startTicker()
            updateNowPlaying()
            Task { await loadArtworkIntoNowPlaying(for: song) }
        } catch {
            // Unsupported/corrupt file: skip ahead.
            next()
        }
    }

    private func configureSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    }

    private func activateSession() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private func startTicker() {
        stopTicker()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let p = self.player else { return }
                self.currentTime = p.currentTime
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
        guard let image = await ArtworkLoader.shared.image(for: song) else { return }
        // Make sure we're still on the same track before applying.
        guard current?.id == song.id else { return }
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

extension AudioPlayer: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.next() }
    }
}
