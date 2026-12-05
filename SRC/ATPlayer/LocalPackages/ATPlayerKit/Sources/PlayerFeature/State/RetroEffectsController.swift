import Combine
import Foundation
import RetroInterferenceCore
import RetroInterferenceMotion
import RetroInterferenceVisual

@MainActor
protocol RetroMotionStreaming: AnyObject {
    var isAvailable: Bool { get }
    var isRunning: Bool { get }
    @discardableResult
    func start(onSample: @escaping @MainActor (MotionSample) -> Void,
               onUnavailable: @escaping @MainActor () -> Void) -> Bool
    func stop()
}

extension MotionStream: RetroMotionStreaming {}

struct RetroActivity: Equatable {
    var isVisible = false
    var isSceneActive = false
    var isPlaying = false
    var visualAllowed = true

    var canUseMotion: Bool { isVisible && isSceneActive }
    func needsVisualMotion(enabled: Bool) -> Bool {
        canUseMotion && visualAllowed && enabled
    }
}

/// Coordinates visual tap detection without controlling audio or persisting sensor values.
@MainActor
final class RetroEffectsController: ObservableObject {
    @Published private(set) var visualEnabled: Bool
    @Published private(set) var visualIntensity: Double
    @Published private(set) var visualSeed: UInt64
    @Published private(set) var motionUnavailable = false
    @Published private(set) var visualUnavailable = false
    @Published private(set) var frameRevision: UInt64 = 0

    private let preferences: RadioPreferences
    private let motion: any RetroMotionStreaming
    private let now: () -> TimeInterval
    private let startsWatchdog: Bool
    private var taps = TapDetector()
    private var visual: VisualInterferenceState
    private var activity = RetroActivity()
    private var watchdog: AnyCancellable?
    private var isTouching = false
    private var lastMotionTime: TimeInterval?
    private var motionStartedAt: TimeInterval?
    private var motionGeneration: UInt64 = 0
    private static let staleInterval: TimeInterval = 1
    private static let interactionSuppression: TimeInterval = 0.2

    var hasVisibleVisualInterference: Bool {
        visualEnabled && visualIntensity.isFinite
            && visualIntensity > RetroVisualParameters.visibilityThreshold
    }

    private var needsMotion: Bool {
        activity.needsVisualMotion(enabled: hasVisibleVisualInterference)
    }

    init(defaults: UserDefaults, motion: (any RetroMotionStreaming)? = nil,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         startsWatchdog: Bool = true) {
        self.motion = motion ?? MotionStream()
        self.now = now
        self.startsWatchdog = startsWatchdog
        preferences = RadioPreferences(defaults: defaults)
        visualEnabled = preferences.visualInterferenceEnabled
        let seed = UInt64.random(in: 1...UInt64.max)
        visualSeed = seed
        visual = VisualInterferenceState(seed: seed)
        visualIntensity = visual.intensity
    }

    func setVisualEnabled(_ enabled: Bool) {
        guard enabled != visualEnabled else { return }
        visualEnabled = enabled
        preferences.saveVisualInterferenceEnabled(enabled)
        visualUnavailable = false
        if enabled {
            motionUnavailable = false
            visualSeed = UInt64.random(in: 1...UInt64.max)
            visual.reset(seed: visualSeed)
            visualIntensity = visual.intensity
            taps.reset()
        }
        invalidateFrame()
        reconcileMotion()
    }

    func setActivity(_ value: RetroActivity) {
        guard value != activity else { return }
        activity = value
        reconcileMotion()
    }

    func interactionChanged(_ active: Bool) {
        isTouching = active
        suppressOwnFeedback()
        if !active { invalidateFrame() }
    }

    func suppressOwnFeedback() {
        taps.suppress(until: now() + Self.interactionSuppression)
    }

    func invalidateFrame() { frameRevision &+= 1 }

    func setVisualUnavailable(_ unavailable: Bool) {
        if visualUnavailable != unavailable { visualUnavailable = unavailable }
    }

    func stop() {
        motionGeneration &+= 1
        motion.stop()
        watchdog?.cancel()
        watchdog = nil
        motionStartedAt = nil
        lastMotionTime = nil
        taps.reset()
    }

    private func reconcileMotion() {
        guard needsMotion else {
            stop()
            return
        }
        guard motion.isAvailable else {
            handleUnavailable()
            return
        }
        guard !motion.isRunning else { return }
        lastMotionTime = nil
        motionStartedAt = now()
        motionGeneration &+= 1
        let generation = motionGeneration
        let started = motion.start(onSample: { [weak self] sample in
            guard let self, self.motionGeneration == generation else { return }
            self.receive(sample)
        }, onUnavailable: { [weak self] in
            guard let self, self.motionGeneration == generation else { return }
            self.handleUnavailable()
        })
        // A synchronous error callback can already have completed this visual attempt.
        guard motionGeneration == generation else { return }
        guard started, motion.isRunning else {
            handleUnavailable()
            return
        }
        if startsWatchdog && needsMotion {
            watchdog?.cancel()
            watchdog = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()
                .sink { [weak self] _ in self?.checkStaleness() }
        }
    }

    private func receive(_ sample: MotionSample) {
        guard needsMotion, sample.isValid, let startedAt = motionStartedAt,
              sample.timestamp >= startedAt, sample.timestamp <= now(),
              lastMotionTime.map({ sample.timestamp > $0 }) ?? true else { return }
        lastMotionTime = sample.timestamp
        if motionUnavailable { motionUnavailable = false }
        if isTouching { taps.suppress(until: sample.timestamp + Self.interactionSuppression) }
        if taps.process(sample) {
            visual.acceptTap()
            visualIntensity = visual.intensity
            if !hasVisibleVisualInterference { stop() }
        }
    }

    func checkStaleness() {
        guard needsMotion, let startedAt = motionStartedAt else { return }
        let currentTime = now()
        guard currentTime.isFinite else { return }
        if !motion.isRunning || currentTime - (lastMotionTime ?? startedAt) > Self.staleInterval {
            handleUnavailable()
        }
    }

    private func handleUnavailable() {
        if !motionUnavailable { motionUnavailable = true }
        if visualEnabled {
            visual.settleAtMinimum()
            if visualIntensity != visual.intensity { visualIntensity = visual.intensity }
        }
        // The visual attempt is complete at the cutoff; no consumer remains to retry motion.
        stop()
    }
}
