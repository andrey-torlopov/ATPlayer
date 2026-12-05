import AppLocalization
import ActivityKit
import Foundation
import PlaybackDomain
import PlaybackActivity

@MainActor
public final class ATPlayerActivityService: ActivityPresenting {
    public init() {}

    private static let progressUpdateInterval: TimeInterval = 15
    private var currentActivity: Activity<ATPlayerActivityAttributes>?
    // Deduplicate against the latest request, including an update waiting its turn.
    private var lastRequestedState: ATPlayerActivityAttributes.ContentState?
    private var lastRequestDate: Date = .distantPast
    private var operation: Task<Void, Never>?
    private var revision: UInt = 0
    private var dismissedTrackID: UUID?
    private var failedTrackID: UUID?

    public func endAllStaleActivities() {
        // Capture only activities from the previous process, never a newly
        // requested activity from the current playback session.
        let previousActivities = Activity<ATPlayerActivityAttributes>.activities
        guard !previousActivities.isEmpty else { return }
        let backgroundTask = PlaybackBackgroundTask(name: "End stale playback activities")
        operation = Task {
            defer { backgroundTask.finish() }
            for activity in previousActivities {
                await activity.end(nil, dismissalPolicy: .immediate)
                PlaybackTrace.event("activity.endStaleReturned activityID=\(activity.id)")
            }
        }
    }

    public func synchronize(
        _ snapshot: PlaybackSnapshot,
        playbackStartDate: Date,
        allowStart: Bool,
        force: Bool = false
    ) {
        let state = ATPlayerActivityAttributes.ContentState(
            trackID: snapshot.trackID, trackTitle: snapshot.title, artistName: snapshot.artist,
            duration: snapshot.duration, currentTime: snapshot.currentTime, isPlaying: snapshot.isPlaying,
            playbackStartDate: playbackStartDate, canPlayPrevious: snapshot.canPlayPrevious,
            canPlayNext: snapshot.canPlayNext, languageCode: L10n.languageCode,
            advancesTrackTime: snapshot.advancesTrackTime
        )
        let now = Date.now
        if let activity = currentActivity,
           activity.activityState == .dismissed || activity.activityState == .ended {
            revision &+= 1
            Self.trace("inactive", activity: activity, revision: revision, state: activity.content.state)
            currentActivity = nil
            dismissedTrackID = activity.content.state.trackID
            lastRequestedState = nil
        }

        if currentActivity == nil {
            guard allowStart, state.isPlaying,
                  dismissedTrackID != state.trackID, failedTrackID != state.trackID,
                  ActivityAuthorizationInfo().areActivitiesEnabled else {
                if force {
                    PlaybackTrace.event("activity.noCurrent trackID=\(state.trackID) playing=\(state.isPlaying) foreground=\(allowStart) dismissed=\(dismissedTrackID == state.trackID) failed=\(failedTrackID == state.trackID) authorized=\(ActivityAuthorizationInfo().areActivitiesEnabled)")
                }
                return
            }
        }

        let changed = lastRequestedState.map {
            $0.trackID != state.trackID || $0.trackTitle != state.trackTitle
                || $0.artistName != state.artistName || $0.duration != state.duration
                || $0.isPlaying != state.isPlaying || $0.advancesTrackTime != state.advancesTrackTime || $0.languageCode != state.languageCode
                || $0.canPlayPrevious != state.canPlayPrevious || $0.canPlayNext != state.canPlayNext
        } ?? true
        let expectedTime = lastRequestedState.map {
            $0.currentTime + ($0.showsRunningTimer ? now.timeIntervalSince(lastRequestDate) : 0)
        } ?? state.currentTime
        let positionChanged = abs(state.currentTime - expectedTime) > 0.5
        guard currentActivity == nil || force || changed || positionChanged
                || now.timeIntervalSince(lastRequestDate) >= Self.progressUpdateInterval else { return }

        // Paused local playback doesn't expire after an arbitrary 30 seconds.
        // The system timer animates progress between actual state updates.
        let content = ActivityContent(state: state, staleDate: nil)
        revision &+= 1
        let requestedRevision = revision
        if let activity = currentActivity {
            let traceTransition = force || changed
            if traceTransition { Self.trace("queued", activity: activity, revision: requestedRevision, state: state) }
            let previousOperation = operation
            let backgroundTask = PlaybackBackgroundTask(name: "Update playback activity")
            operation = Task { [weak self] in
                defer { backgroundTask.finish() }
                await previousOperation?.value
                guard let self, self.revision == requestedRevision, self.currentActivity?.id == activity.id else {
                    if traceTransition { Self.trace("superseded", activity: activity, revision: requestedRevision, state: state) }
                    return
                }
                await activity.update(content)
                if traceTransition {
                    // This is the content ActivityKit reports in the app, not an acknowledgement from the screen.
                    Self.trace("updateReturned", activity: activity, revision: requestedRevision, state: activity.content.state)
                }
            }
        } else {
            do {
                let activity = try Activity.request(
                    attributes: ATPlayerActivityAttributes(), content: content, pushType: nil
                )
                currentActivity = activity
                failedTrackID = nil
                Self.trace("requested", activity: activity, revision: requestedRevision, state: state)
            } catch {
                let systemError = error as NSError
                PlaybackTrace.event("activity.requestFailed trackID=\(state.trackID) revision=\(requestedRevision) domain=\(systemError.domain) code=\(systemError.code)")
                // Avoid retrying every progress tick; audio remains independent.
                failedTrackID = state.trackID
                return
            }
        }
        lastRequestedState = state
        lastRequestDate = now
    }

    public func retryWhenForegrounded() {
        failedTrackID = nil
        lastRequestDate = .distantPast
    }

    public func endActivity() {
        revision &+= 1
        let activity = currentActivity
        currentActivity = nil
        lastRequestedState = nil
        dismissedTrackID = nil
        failedTrackID = nil
        lastRequestDate = .distantPast
        guard let activity else { return }
        let requestedRevision = revision
        Self.trace("endQueued", activity: activity, revision: requestedRevision, state: activity.content.state)
        let previousOperation = operation
        let backgroundTask = PlaybackBackgroundTask(name: "End playback activity")
        operation = Task {
            defer { backgroundTask.finish() }
            await previousOperation?.value
            await activity.end(nil, dismissalPolicy: .immediate)
            Self.trace("endReturned", activity: activity, revision: requestedRevision, state: activity.content.state)
        }
    }

    private static func trace(_ phase: String, activity: Activity<ATPlayerActivityAttributes>, revision: UInt,
                              state: ATPlayerActivityAttributes.ContentState) {
        PlaybackTrace.event("activity.\(phase) activityID=\(activity.id) revision=\(revision) trackID=\(state.trackID) playing=\(state.isPlaying) advances=\(state.showsRunningTimer) elapsed=\(state.currentTime)")
    }
}
