import Foundation

@MainActor
protocol PlaybackEngine: AnyObject {
    /// Called when the current track ended (failed == false) or could not be played (failed == true).
    var onFinish: (@MainActor (_ failed: Bool) -> Void)? { get set }
    var currentTime: TimeInterval { get }
    func play(_ track: Track)
    func pause()
    func resume()
    func stop()
    func seek(to time: TimeInterval)
    /// Why the last play failed, if the engine knows.
    var lastError: String? { get }
}

extension PlaybackEngine { var lastError: String? { nil } }

/// Owns the unified queue and hands off between the Apple Music and local engines.
@MainActor
final class PlaybackCoordinator: ObservableObject {
    @Published private(set) var queue = PlayQueue()
    @Published private(set) var current: Track?
    @Published private(set) var isPlaying = false
    @Published private(set) var lastError: String?
    /// Fired after any state change; SystemMedia uses it to refresh Now Playing.
    var onChange: (() -> Void)?

    private let engines: [Source: PlaybackEngine]
    private var active: PlaybackEngine?
    private var failures = 0

    init(engines: [Source: PlaybackEngine]) {
        self.engines = engines
        for e in engines.values {
            e.onFinish = { [weak self] failed in self?.finished(failed: failed) }
        }
    }

    var currentTime: TimeInterval { active?.currentTime ?? 0 }

    func start(_ tracks: [Track], at index: Int) {
        failures = 0
        lastError = nil
        queue.load(tracks, start: index)
        play(queue.current)
    }

    func setShuffle(_ on: Bool) { queue.setShuffle(on) }

    func cycleRepeat() {
        switch queue.repeatMode {
        case .off: queue.repeatMode = .all
        case .all: queue.repeatMode = .one
        case .one: queue.repeatMode = .off
        }
    }

    func toggle() { isPlaying ? pause() : resume() }

    func pause() {
        guard isPlaying else { return }
        active?.pause()
        isPlaying = false
        onChange?()
    }

    func resume() {
        guard let current, !isPlaying else { return }
        if let active {
            active.resume()
            isPlaying = true
            onChange?()
        } else {
            play(current) // queue had ended; restart the track
        }
    }

    func next() {
        if let t = queue.advance(auto: false) { play(t) }
    }

    func previous() {
        if currentTime > 3 { seek(to: 0) }
        else if let t = queue.previous() { play(t) }
    }

    func seek(to time: TimeInterval) {
        active?.seek(to: time)
        onChange?()
    }

    private func play(_ track: Track?) {
        guard let track, let engine = engines[track.source] else { return stopAll() }
        if let active, active !== engine { active.stop() } // engine handoff
        active = engine
        current = track
        isPlaying = true
        engine.play(track) // may re-enter finished(failed: true) synchronously
        onChange?()
    }

    private func finished(failed: Bool) {
        if failed {
            failures += 1
            lastError = "Couldn’t play “\(current?.title ?? "track")”" + (active?.lastError.map { ": \($0)" } ?? "") + ". Skipped."
            if failures >= max(queue.count, 1) { return stopAll() }
        } else {
            failures = 0
        }
        if let t = queue.advance(auto: !failed) { play(t) } else { stopAll() }
    }

    private func stopAll() {
        active?.stop()
        active = nil
        isPlaying = false
        onChange?()
    }
}
