import AVFoundation
import MediaPlayer

@MainActor
final class PlayerController: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
    static let skipInterval: TimeInterval = 10

    @Published private(set) var currentTrack: Track?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var rate: Float = 1

    private let library: LibraryStore
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var lastSaved = Date.distantPast
    private let lastTrackKey = "lastTrackID"

    init(library: LibraryStore) {
        self.library = library
        super.init()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        configureRemoteCommands()
        restoreLastTrack()
    }

    // MARK: - Track selection

    /// Tapping a row: toggles the current track, or starts another one.
    func select(_ track: Track) {
        if track.id == currentTrack?.id {
            togglePlayPause()
        } else if load(track) {
            play()
        }
    }

    func nextTrack() { step(by: 1) }
    func previousTrack() { step(by: -1) }

    private func step(by offset: Int) {
        let list = library.visibleTracks
        guard let current = currentTrack,
              let index = list.firstIndex(where: { $0.id == current.id }) else { return }
        let target = index + offset
        guard list.indices.contains(target), load(list[target]) else { return }
        play()
    }

    @discardableResult
    private func load(_ track: Track) -> Bool {
        savePosition()
        player?.stop()

        guard let newPlayer = try? AVAudioPlayer(contentsOf: library.fileURL(for: track)) else { return false }
        newPlayer.delegate = self
        newPlayer.enableRate = true
        newPlayer.prepareToPlay()
        newPlayer.rate = rate
        let start = library.track(withID: track.id)?.lastPosition ?? track.lastPosition
        newPlayer.currentTime = (start > 0 && start < newPlayer.duration - 1) ? start : 0

        player = newPlayer
        currentTrack = track
        duration = newPlayer.duration
        currentTime = newPlayer.currentTime
        isPlaying = false
        UserDefaults.standard.set(track.id.uuidString, forKey: lastTrackKey)
        startTimer()
        updateNowPlaying()
        return true
    }

    private func restoreLastTrack() {
        guard let saved = UserDefaults.standard.string(forKey: lastTrackKey),
              let id = UUID(uuidString: saved),
              let track = library.track(withID: id) else { return }
        load(track)
    }

    /// Call before the library deletes a track.
    func trackDeleted(_ id: UUID) {
        guard currentTrack?.id == id else { return }
        player?.stop()
        player = nil
        currentTrack = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        timer?.invalidate()
        timer = nil
        UserDefaults.standard.removeObject(forKey: lastTrackKey)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Transport

    func play() {
        guard let player else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        player.rate = rate
        player.play()
        isPlaying = player.isPlaying
        updateNowPlaying()
    }

    func pause() {
        player?.pause()
        isPlaying = false
        savePosition()
        updateNowPlaying()
    }

    func togglePlayPause() {
        isPlaying ? pause() : play()
    }

    func skip(by seconds: TimeInterval) {
        guard let player else { return }
        seek(to: player.currentTime + seconds)
    }

    func seek(to time: TimeInterval) {
        guard let player else { return }
        // Stay just short of the end so playback finishes normally instead of stalling.
        player.currentTime = min(max(time, 0), max(player.duration - 0.05, 0))
        currentTime = player.currentTime
        savePosition()
        updateNowPlaying()
    }

    func setRate(_ newRate: Float) {
        rate = newRate
        player?.rate = newRate
        updateNowPlaying()
    }

    func savePosition() {
        guard let player, let id = currentTrack?.id else { return }
        library.setPosition(player.currentTime, for: id)
        lastSaved = Date()
    }

    // MARK: - Progress timer

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        guard let player else { return }
        currentTime = player.currentTime
        // Keeps the UI in sync if the system paused us (phone call, headphones unplugged).
        if isPlaying != player.isPlaying {
            isPlaying = player.isPlaying
            savePosition()
            updateNowPlaying()
        }
        if isPlaying, Date().timeIntervalSince(lastSaved) > 5 {
            savePosition()
        }
    }

    // MARK: - End of track: stop

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.didFinishTrack() }
    }

    private func didFinishTrack() {
        isPlaying = false
        player?.currentTime = 0
        currentTime = 0
        savePosition()
        updateNowPlaying()
    }

    // MARK: - Lock screen

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        addHandler(center.playCommand) { $0.play() }
        addHandler(center.pauseCommand) { $0.pause() }
        addHandler(center.togglePlayPauseCommand) { $0.togglePlayPause() }

        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: Self.skipInterval)]
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: Self.skipInterval)]
        addHandler(center.skipBackwardCommand) { $0.skip(by: -Self.skipInterval) }
        addHandler(center.skipForwardCommand) { $0.skip(by: Self.skipInterval) }

        // Disabled so the lock screen shows ±10s on either side of play/pause.
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false

        // Lets the lock screen progress bar be dragged to seek.
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.player != nil,
                      let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
                self.seek(to: event.positionTime)
                return .success
            }
        }
    }

    private func addHandler(_ command: MPRemoteCommand, _ action: @escaping @MainActor (PlayerController) -> Void) {
        command.isEnabled = true
        command.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.player != nil else { return .noActionableNowPlayingItem }
                action(self)
                return .success
            }
        }
    }

    private func updateNowPlaying() {
        guard let track = currentTrack, let player else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyPlaybackDuration: player.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
        ]
        if let author = track.author { info[MPMediaItemPropertyArtist] = author }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
