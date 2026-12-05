import Foundation
import MediaPlayer
import PlaybackDomain
import UIKit
import os

@MainActor
public final class NowPlayingService: NowPlayingPresenting {
    private let infoCenter = MPNowPlayingInfoCenter.default()
    private let commandCenter = MPRemoteCommandCenter.shared()
    public var handleCommand: (@MainActor @Sendable (PlaybackCommand) -> Void)?
    private var registrations: [(command: MPRemoteCommand, target: Any)] = []
    private var latestSnapshot: PlaybackSnapshot?
    private var publishedSnapshot: PlaybackSnapshot?
    // MediaPlayer may invoke handlers concurrently. Admission and main-queue submission
    // are one operation so the start of a later Pause cannot overtake the preceding Play.
    private nonisolated let acceptsCommands = OSAllocatedUnfairLock(initialState: false)
    private var publishedAt: TimeInterval = 0

    public init() {
        register(commandCenter.playCommand, action: .play)
        register(commandCenter.pauseCommand, action: .pause)
        register(commandCenter.togglePlayPauseCommand, action: .toggle)
        register(commandCenter.previousTrackCommand, action: .previous)
        register(commandCenter.nextTrackCommand, action: .next)
        let seek = commandCenter.changePlaybackPositionCommand
        registrations.append((seek, seek.addTarget(handler: Self.seekHandler(owner: self))))
        updateCommandAvailability(nil)
    }

    deinit {
        // Remove only this service's handlers, without clearing a newer owner's state.
        for registration in registrations {
            registration.command.removeTarget(registration.target)
        }
    }

    public func update(_ snapshot: PlaybackSnapshot, force: Bool = false) {
        let duration = snapshot.duration.isFinite ? max(0, snapshot.duration) : 0
        let elapsed = snapshot.currentTime.isFinite ? min(duration, max(0, snapshot.currentTime)) : 0
        let state = PlaybackSnapshot(
            trackID: snapshot.trackID,
            title: snapshot.title,
            artist: snapshot.artist,
            duration: duration,
            currentTime: elapsed,
            isPlaying: snapshot.isPlaying,
            canPlayPrevious: snapshot.canPlayPrevious,
            canPlayNext: snapshot.canPlayNext,
            advancesTrackTime: snapshot.advancesTrackTime
        )

        if latestSnapshot == nil
            || latestSnapshot?.canPlayPrevious != state.canPlayPrevious
            || latestSnapshot?.canPlayNext != state.canPlayNext
            || latestSnapshot?.duration != state.duration {
            updateCommandAvailability(state)
        }
        latestSnapshot = state

        let now = ProcessInfo.processInfo.systemUptime
        if !force, let previous = publishedSnapshot,
           previous.trackID == state.trackID,
           previous.title == state.title,
           previous.artist == state.artist,
           previous.duration == state.duration,
           previous.isPlaying == state.isPlaying,
           previous.advancesTrackTime == state.advancesTrackTime {
            let timeSinceUpdate = max(0, now - publishedAt)
            let predictedElapsed = min(
                duration,
                previous.currentTime + (previous.advancesTrackTime ? timeSinceUpdate : 0)
            )
            // MediaPlayer extrapolates elapsed time from this anchor and playback rate.
            // Explicit seeks use force; drift also repairs the anchor after a stall.
            if abs(state.currentTime - predictedElapsed) < 0.25,
               !state.isPlaying || timeSinceUpdate < 5 {
                return
            }
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: state.title,
            MPMediaItemPropertyPlaybackDuration: state.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: state.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: state.advancesTrackTime ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyExternalContentIdentifier: state.trackID.uuidString,
            MPNowPlayingInfoPropertyIsLiveStream: false
        ]
        if !state.artist.isEmpty {
            info[MPMediaItemPropertyArtist] = state.artist
        }
        let transportChanged = publishedSnapshot?.trackID != state.trackID
            || publishedSnapshot?.isPlaying != state.isPlaying
            || publishedSnapshot?.advancesTrackTime != state.advancesTrackTime
        infoCenter.nowPlayingInfo = info
        if transportChanged {
            PlaybackTrace.event("nowPlaying.publish track=\(state.trackID) playing=\(state.isPlaying) rate=\(state.advancesTrackTime ? 1 : 0) elapsed=\(state.currentTime)")
        }
        publishedSnapshot = state
        publishedAt = now
    }

    public func clear() {
        guard latestSnapshot != nil || publishedSnapshot != nil else { return }
        latestSnapshot = nil
        publishedSnapshot = nil
        publishedAt = 0
        updateCommandAvailability(nil)
        infoCenter.nowPlayingInfo = nil
        PlaybackTrace.event("nowPlaying.clear")
    }

    private func updateCommandAvailability(_ snapshot: PlaybackSnapshot?) {
        let hasTrack = snapshot != nil
        acceptsCommands.withLock { $0 = hasTrack }
        commandCenter.playCommand.isEnabled = hasTrack
        commandCenter.pauseCommand.isEnabled = hasTrack
        commandCenter.togglePlayPauseCommand.isEnabled = hasTrack
        commandCenter.previousTrackCommand.isEnabled = snapshot?.canPlayPrevious == true
        commandCenter.nextTrackCommand.isEnabled = snapshot?.canPlayNext == true
        commandCenter.changePlaybackPositionCommand.isEnabled = (snapshot?.duration ?? 0) > 0
    }

    private func register(_ remoteCommand: MPRemoteCommand, action: PlaybackCommand) {
        let target = remoteCommand.addTarget(handler: Self.handler(action: action, owner: self))
        registrations.append((remoteCommand, target))
    }

    private func perform(_ command: PlaybackCommand) {
        guard let state = latestSnapshot, let handleCommand else {
            PlaybackTrace.event("remote.dropped action=\(command.traceName) reason=noCurrentItem")
            return
        }
        let appState = UIApplication.shared.applicationState
        let phase = appState == .active ? "active" : (appState == .background ? "background" : "inactive")
        PlaybackTrace.event("remote.dispatch action=\(command.traceName) scene=\(phase) track=\(state.trackID) playing=\(state.isPlaying)")
        switch command {
        case .previous where !state.canPlayPrevious, .next where !state.canPlayNext:
            PlaybackTrace.event("remote.dropped action=\(command.traceName) reason=queueBoundary")
            return
        case let .seek(position):
            guard state.duration > 0 else { return }
            publishedSnapshot = nil
            handleCommand(.seek(min(state.duration, max(0, position))))
        default:
            handleCommand(command)
        }
    }

    // MediaPlayer does not promise a callback executor. These Sendable closures are
    // created outside MainActor isolation and pass only command values to the actor.
    private nonisolated static func handler(
        action: PlaybackCommand,
        owner: NowPlayingService
    ) -> @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { [weak owner] _ in
            owner?.receive(action) ?? .noActionableNowPlayingItem
        }
    }

    private nonisolated static func seekHandler(
        owner: NowPlayingService
    ) -> @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { [weak owner] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent,
                  event.positionTime.isFinite else { return .commandFailed }
            return owner?.receive(.seek(event.positionTime)) ?? .noActionableNowPlayingItem
        }
    }

    nonisolated func receive(_ command: PlaybackCommand) -> MPRemoteCommandHandlerStatus {
        acceptsCommands.withLock { hasItem in
            let event = PlaybackTrace.event("remote.received action=\(command.traceName) hasItem=\(hasItem)")
            guard hasItem else { return .noActionableNowPlayingItem }
            DispatchQueue.main.async { [weak self] in
                PlaybackTrace.$commandID.withValue(event) { self?.perform(command) }
            }
            return .success
        }
    }
}
