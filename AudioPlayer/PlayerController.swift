import AVFoundation
import MediaPlayer
import UIKit

@MainActor
final class PlayerController: ObservableObject {
    static let skipInterval: TimeInterval = 10
    static let defaultSpeed: Float = 1
    static let speedRange: ClosedRange<Float> = 0.1...3

    @Published private(set) var currentTrack: Track?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    /// Current speed. Kept across tracks and app launches.
    @Published private(set) var rate: Float
    /// Speeds the user added, sorted. The default 1x is not stored here and can't be removed.
    @Published private(set) var customSpeeds: [Float]

    /// 1x plus the user's speeds, for the speed menu.
    var speedOptions: [Float] { ([Self.defaultSpeed] + customSpeeds).sorted() }

    private let library: LibraryStore
    // AVPlayer rather than AVAudioPlayer: AVAudioPlayer only supports 0.5x–2x.
    private let player = AVPlayer()
    private var hasItem: Bool { player.currentItem != nil }
    private var endObserver: NSObjectProtocol?
    private var statusObserver: NSKeyValueObservation?
    private var timer: Timer?
    private var lastSaved = Date.distantPast
    /// Where an in-flight seek is going. AVPlayer reports the new time only once the seek completes.
    private var seekTarget: TimeInterval?
    /// Cover art for the lock screen: the file's embedded cover, or the app icon if it has none.
    private var artwork: MPMediaItemArtwork?
    private var artworkTask: Task<Void, Never>?

    private let lastTrackKey = "lastTrackID"
    private let rateKey = "playbackRate"
    private let customSpeedsKey = "customSpeeds"

    init(library: LibraryStore) {
        self.library = library
        let defaults = UserDefaults.standard
        let savedSpeeds = (defaults.array(forKey: customSpeedsKey) as? [Double] ?? []).map(Float.init)
        customSpeeds = savedSpeeds.filter { Self.speedRange.contains($0) && $0 != Self.defaultSpeed }.sorted()
        let savedRate = defaults.object(forKey: rateKey) as? Double
        rate = savedRate.map(Float.init).flatMap { Self.speedRange.contains($0) ? $0 : nil } ?? Self.defaultSpeed

        player.automaticallyWaitsToMinimizeStalling = false
        player.defaultRate = rate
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
        player.pause()

        let url = library.fileURL(for: track)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }

        let item = AVPlayerItem(url: url)
        // Keeps voices natural (no chipmunk effect) across the whole 0.1x–3x range.
        item.audioTimePitchAlgorithm = .timeDomain
        player.replaceCurrentItem(with: item)
        observe(item)

        let stored = library.track(withID: track.id) ?? track
        duration = stored.duration
        let start = (stored.lastPosition > 0 && stored.lastPosition < stored.duration - 1) ? stored.lastPosition : 0
        seekTarget = nil
        if start > 0 { seekPlayer(to: start) }

        currentTrack = track
        loadArtwork(from: url, for: track.id)
        currentTime = start
        isPlaying = false
        UserDefaults.standard.set(track.id.uuidString, forKey: lastTrackKey)
        startTimer()
        updateNowPlaying()
        return true
    }

    private func observe(_ item: AVPlayerItem) {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.didFinishTrack() }
        }
        // Use the file's real duration once it's known, in case the stored one is off.
        statusObserver = item.observe(\.status) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, item.status == .readyToPlay, item === self.player.currentItem else { return }
                let seconds = item.duration.seconds
                if seconds.isFinite, seconds > 0 { self.duration = seconds }
                self.updateNowPlaying()
            }
        }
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
        player.pause()
        player.replaceCurrentItem(with: nil)
        seekTarget = nil
        statusObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        currentTrack = nil
        artworkTask?.cancel()
        artwork = nil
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
        guard hasItem else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        player.defaultRate = rate
        player.play()
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
        isPlaying = false
        savePosition()
        updateNowPlaying()
    }

    func togglePlayPause() {
        isPlaying ? pause() : play()
    }

    func skip(by seconds: TimeInterval) {
        guard hasItem else { return }
        seek(to: playerTime + seconds)
    }

    func seek(to time: TimeInterval) {
        guard hasItem else { return }
        let target = min(max(time, 0), max(duration - 0.05, 0))
        seekPlayer(to: target)
        currentTime = target
        savePosition()
        updateNowPlaying()
    }

    private func seekPlayer(to seconds: TimeInterval) {
        seekTarget = seconds
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            guard finished else { return }  // a newer seek replaced this one
            Task { @MainActor in self?.seekTarget = nil }
        }
    }

    func savePosition() {
        guard hasItem, let id = currentTrack?.id else { return }
        library.setPosition(playerTime, for: id)
        lastSaved = Date()
    }

    private var playerTime: TimeInterval {
        if let seekTarget { return seekTarget }
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? seconds : 0
    }

    // MARK: - Speed

    func setRate(_ newRate: Float) {
        guard Self.speedRange.contains(newRate) else { return }
        rate = newRate
        player.defaultRate = newRate
        if isPlaying { player.rate = newRate }
        UserDefaults.standard.set(Double(newRate), forKey: rateKey)
        updateNowPlaying()
    }

    /// Adds a speed to the menu and switches to it. Returns false if it's out of range.
    @discardableResult
    func addSpeed(_ speed: Float) -> Bool {
        let speed = (speed * 100).rounded() / 100
        guard Self.speedRange.contains(speed) else { return false }
        if speed != Self.defaultSpeed, !customSpeeds.contains(speed) {
            customSpeeds = (customSpeeds + [speed]).sorted()
            saveCustomSpeeds()
        }
        setRate(speed)
        return true
    }

    func removeSpeeds(_ speeds: [Float]) {
        customSpeeds.removeAll { speeds.contains($0) }
        saveCustomSpeeds()
        // If the current speed was removed, fall back to 1x.
        if speeds.contains(rate) { setRate(Self.defaultSpeed) }
    }

    private func saveCustomSpeeds() {
        UserDefaults.standard.set(customSpeeds.map(Double.init), forKey: customSpeedsKey)
    }

    // MARK: - Progress timer

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        guard hasItem else { return }
        currentTime = playerTime
        // Keeps the UI in sync if the system paused us (phone call, headphones unplugged).
        let systemPlaying = player.timeControlStatus != .paused
        if isPlaying != systemPlaying {
            isPlaying = systemPlaying
            savePosition()
            updateNowPlaying()
        }
        if isPlaying, Date().timeIntervalSince(lastSaved) > 5 {
            savePosition()
        }
    }

    // MARK: - End of track: stop

    private func didFinishTrack() {
        player.pause()
        isPlaying = false
        seekPlayer(to: 0)
        currentTime = 0
        savePosition()
        updateNowPlaying()
    }

    // MARK: - Cover art

    /// Reads the embedded cover (ID3 picture in MP3, "covr" in M4A/M4B, etc.) in the
    /// background, then puts it on the lock screen. Until then, and for files without a
    /// cover, the lock screen shows the app icon.
    private func loadArtwork(from url: URL, for id: UUID) {
        artworkTask?.cancel()
        artwork = Self.defaultArtwork
        artworkTask = Task { [weak self] in
            guard let image = await Self.embeddedArtwork(in: url) else { return }
            guard let self, !Task.isCancelled, self.currentTrack?.id == id else { return }
            self.artwork = Self.makeArtwork(image)
            self.updateNowPlaying()
        }
    }

    /// The app icon (a copy in Assets.xcassets/DefaultArtwork, since iOS doesn't
    /// let apps load their own app icon as an image).
    private static let defaultArtwork: MPMediaItemArtwork? =
        UIImage(named: "DefaultArtwork").map(makeArtwork)

    nonisolated private static func embeddedArtwork(in url: URL) async -> UIImage? {
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.commonMetadata),
              let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierArtwork).first,
              let data = try? await item.load(.dataValue) else { return nil }
        return UIImage(data: data)
    }

    /// Built outside the main actor: iOS calls this handler on a background thread.
    nonisolated private static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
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
                guard let self, self.hasItem,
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
                guard let self, self.hasItem else { return .noActionableNowPlayingItem }
                action(self)
                return .success
            }
        }
    }

    private func updateNowPlaying() {
        guard let track = currentTrack, hasItem else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: playerTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
        ]
        if let author = track.author { info[MPMediaItemPropertyArtist] = author }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
