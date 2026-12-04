import AVFoundation
import MediaPlayer

/// Apple Music tracks (incl. DRM subscription ones) via the system music player.
@MainActor
final class AppleMusicEngine: PlaybackEngine {
    var onFinish: (@MainActor (Bool) -> Void)?
    private let player = MPMusicPlayerController.applicationMusicPlayer
    private var active = false, started = false, paused = false
    private var waited = 0
    private var generation = 0
    /// Last prepareToPlay error, shown in the UI to help diagnose failures.
    private(set) var errorText: String?
    private var timer: Timer?

    init() {
        player.beginGeneratingPlaybackNotifications()
        NotificationCenter.default.addObserver(forName: .MPMusicPlayerControllerPlaybackStateDidChange, object: player, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stateChanged() }
        }
    }

    var currentTime: TimeInterval { player.currentPlaybackTime.isFinite ? player.currentPlaybackTime : 0 }

    func play(_ track: Track) {
        teardown()
        guard let pid = track.persistentID, let item = MediaLookup.item(pid) else { return onFinish?(true) ?? () }
        active = true; paused = false; errorText = nil
        generation += 1
        let gen = generation
        player.setQueue(with: MPMediaItemCollection(items: [item]))
        // prepareToPlay first: calling play() right after setQueue silently does nothing for some items.
        player.prepareToPlay { [weak self] error in
            let message = error?.localizedDescription
            Task { @MainActor in
                guard let self, self.active, self.generation == gen else { return }
                if let message { self.errorText = message; self.finish(failed: true) }
                else if !self.paused { self.player.play() }
            }
        }
        let duration = track.duration
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(duration) }
        }
    }

    func pause() { paused = true; player.pause() }
    func resume() { paused = false; player.play() }
    var lastError: String? { errorText }
    func stop() { teardown() }
    func seek(to time: TimeInterval) { player.currentPlaybackTime = time }

    private func tick(_ duration: TimeInterval) {
        guard active else { return }
        if player.playbackState == .playing {
            started = true
        } else if !started && !paused {
            waited += 1
            if waited > 20 { return finish(failed: true) } // never started within ~10 s
        }
        if started && duration > 1 && currentTime >= duration - 0.3 { finish(failed: false) }
    }

    private func stateChanged() {
        if active && started && player.playbackState == .stopped { finish(failed: false) }
    }

    private func finish(failed: Bool) {
        guard active else { return }
        teardown()
        onFinish?(failed)
    }

    private func teardown() {
        let wasActive = active
        active = false; started = false; waited = 0
        timer?.invalidate(); timer = nil
        if wasActive { player.stop() }
    }
}

/// Local files from Documents via AVPlayer.
@MainActor
final class LocalEngine: PlaybackEngine {
    var onFinish: (@MainActor (Bool) -> Void)?
    private let player = AVPlayer()
    private var statusObs: NSKeyValueObservation?

    init() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] n in
            let item = n.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.ended(item, failed: false) }
        }
        nc.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: nil, queue: .main) { [weak self] n in
            let item = n.object as? AVPlayerItem
            MainActor.assumeIsolated { self?.ended(item, failed: true) }
        }
    }

    var currentTime: TimeInterval {
        let s = player.currentTime().seconds
        return s.isFinite ? s : 0
    }

    func play(_ track: Track) {
        guard let name = track.filename else { return onFinish?(true) ?? () }
        let url = Paths.docs.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return onFinish?(true) ?? () }
        let item = AVPlayerItem(url: url)
        statusObs = item.observe(\.status) { [weak self] item, _ in
            if item.status == .failed { Task { @MainActor in self?.ended(item, failed: true) } }
        }
        player.replaceCurrentItem(with: item)
        player.play()
    }

    func pause() { player.pause() }
    func resume() { player.play() }
    func stop() { player.pause(); player.replaceCurrentItem(with: nil); statusObs = nil }
    func seek(to time: TimeInterval) { player.seek(to: CMTime(seconds: time, preferredTimescale: 600)) }

    private func ended(_ item: AVPlayerItem?, failed: Bool) {
        guard let item, item === player.currentItem else { return }
        stop()
        onFinish?(failed)
    }
}
