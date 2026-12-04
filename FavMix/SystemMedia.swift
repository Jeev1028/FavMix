import AVFoundation
import MediaPlayer

/// Audio session, interruptions, route changes, lock-screen / Control Center.
@MainActor
final class SystemMedia {
    private let player: PlaybackCoordinator
    private var resumeAfterInterruption = false

    init(player: PlaybackCoordinator) {
        self.player = player
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback)
        try? session.setActive(true)

        let c = MPRemoteCommandCenter.shared()
        func hook(_ cmd: MPRemoteCommand, _ f: @escaping @MainActor (PlaybackCoordinator) -> Void) {
            cmd.isEnabled = true
            cmd.addTarget { _ in Task { @MainActor in f(player) }; return .success }
        }
        hook(c.playCommand) { $0.resume() }
        hook(c.pauseCommand) { $0.pause() }
        hook(c.togglePlayPauseCommand) { $0.toggle() }
        hook(c.nextTrackCommand) { $0.next() }
        hook(c.previousTrackCommand) { $0.previous() }
        c.changePlaybackPositionCommand.isEnabled = true
        c.changePlaybackPositionCommand.addTarget { e in
            let t = (e as? MPChangePlaybackPositionCommandEvent)?.positionTime ?? 0
            Task { @MainActor in player.seek(to: t) }
            return .success
        }

        player.onChange = { [weak self] in self?.updateNowPlaying() }

        let nc = NotificationCenter.default
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let type = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ?? 0
            let opts = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            MainActor.assumeIsolated { self?.interruption(type, opts) }
        }
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            let reason = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            MainActor.assumeIsolated {
                if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.player.pause() }
            }
        }
    }

    private func interruption(_ type: UInt, _ options: UInt) {
        switch AVAudioSession.InterruptionType(rawValue: type) {
        case .began:
            if player.isPlaying { resumeAfterInterruption = true; player.pause() }
        case .ended:
            if resumeAfterInterruption, AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) {
                try? AVAudioSession.sharedInstance().setActive(true)
                player.resume()
            }
            resumeAfterInterruption = false
        default: break
        }
    }

    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard let t = player.current else { center.nowPlayingInfo = nil; return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title,
            MPMediaItemPropertyArtist: t.artist,
            MPMediaItemPropertyPlaybackDuration: t.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: player.isPlaying ? 1.0 : 0.0,
        ]
        if let img = ArtworkProvider.image(for: t) { info[MPMediaItemPropertyArtwork] = makeArtwork(img) }
        center.nowPlayingInfo = info
    }
}

// Free function: the handler runs off the main thread, so it must not be main-actor isolated.
func makeArtwork(_ img: UIImage) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: img.size) { _ in img }
}
