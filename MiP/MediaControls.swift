import MediaPlayer

@MainActor final class MediaControls {
    private var targets: [(MPRemoteCommand, Any)] = []
    private let center = MPNowPlayingInfoCenter.default()

    func register(for player: PlayerState) {
        guard targets.isEmpty else { return }
        let commands = MPRemoteCommandCenter.shared()
        let actions: [(MPRemoteCommand, @MainActor @Sendable (PlayerState) -> Void)] = [
            (commands.playCommand, { $0.resume() }),
            (commands.pauseCommand, { $0.pause() }),
            (commands.togglePlayPauseCommand, { $0.togglePlay() }),
            (commands.stopCommand, { $0.stop() }),
            (commands.previousTrackCommand, { $0.previous() }),
            (commands.nextTrackCommand, { $0.next() })
        ]
        for (command, action) in actions {
            let token = command.addTarget { [weak player] _ in
                Task { @MainActor in if let player { action(player) } }
                return .success
            }
            targets.append((command, token))
        }
        let seek = commands.changePlaybackPositionCommand
        let token = seek.addTarget { [weak player] event in
            guard let time = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in player?.seek(time) }
            return .success
        }
        targets.append((seek, token))
    }

    func sync(_ player: PlayerState) {
        MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = player.canAdvance
        guard player.transport != .stopped else {
            if center.nowPlayingInfo != nil { clear() }
            return
        }
        center.nowPlayingInfo = [
            MPMediaItemPropertyTitle: player.title,
            MPMediaItemPropertyArtist: player.metadata[.artist],
            MPMediaItemPropertyAlbumTitle: player.metadata[.album],
            MPMediaItemPropertyPlaybackDuration: player.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.position,
            MPNowPlayingInfoPropertyPlaybackRate: player.transport == .playing ? 1.0 : 0.0
        ]
        center.playbackState = player.transport == .playing ? .playing : .paused
    }

    func clear() {
        center.playbackState = .stopped
        center.nowPlayingInfo = nil
    }

    isolated deinit {
        for (command, token) in targets { command.removeTarget(token) }
    }
}
