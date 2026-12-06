import Foundation
import RetroInterferenceCore
@testable import PlayerFeature
import XCTest

@MainActor
final class RetroEffectsControllerTests: XCTestCase {
    func testDisabledVisualEffectNeverSubscribesToMotion() throws {
        let fixture = try RetroFixture()
        defer { fixture.cleanup() }
        fixture.setActivity(playing: true)
        fixture.clock.time += 5
        fixture.controller.checkStaleness()
        XCTAssertEqual(fixture.motion.startCalls, 0)
        XCTAssertFalse(fixture.motion.isRunning)
        XCTAssertFalse(fixture.controller.motionUnavailable)
    }

    func testVisibleEffectUsesOneStreamAcrossPlaybackChangesAndStopsWhenDisabled() throws {
        let fixture = try RetroFixture()
        defer { fixture.cleanup() }
        fixture.controller.setVisualEnabled(true)
        XCTAssertEqual(fixture.motion.startCalls, 0, "An invisible player must not start hardware")
        fixture.setActivity(playing: true)
        fixture.quietFrames(40)
        fixture.setActivity(playing: false)
        fixture.setActivity(playing: true)
        fixture.controller.setVisualEnabled(true)
        XCTAssertEqual(fixture.motion.startCalls, 1)
        XCTAssertTrue(fixture.motion.isRunning)
        fixture.controller.setVisualEnabled(false)
        XCTAssertFalse(fixture.motion.isRunning)
        XCTAssertFalse(fixture.controller.hasVisibleVisualInterference)
    }

    func testPauseAllowsVisualTapsWithoutRestartingTheStream() throws {
        let fixture = try RetroFixture()
        defer { fixture.cleanup() }
        fixture.controller.setVisualEnabled(true)
        fixture.setActivity(playing: true)
        fixture.quietFrames(40)
        fixture.setActivity(playing: false)
        let intensity = fixture.controller.visualIntensity
        fixture.emit(acceleration: 0.4)
        fixture.emit(acceleration: 0)
        XCTAssertEqual(fixture.controller.visualIntensity, intensity)
        XCTAssertEqual(fixture.controller.visualAnimationRate, 0.5)
        XCTAssertTrue(fixture.motion.isRunning)
        XCTAssertEqual(fixture.motion.startCalls, 1)
    }

    func testBackgroundFreezesStateAndRestoresTheSameVisualAttempt() throws {
        let fixture = try RetroFixture()
        defer { fixture.cleanup() }
        fixture.controller.setVisualEnabled(true)
        fixture.setActivity(playing: true)
        fixture.quietFrames(40)
        let intensity = fixture.controller.visualIntensity
        let seed = fixture.controller.visualSeed
        fixture.emitTap()
        XCTAssertEqual(fixture.controller.visualAnimationRate, 0.5)
        fixture.setActivity(playing: true, active: false)
        XCTAssertFalse(fixture.motion.isRunning)
        fixture.clock.time += 100
        fixture.controller.checkStaleness()
        fixture.motion.emitLate(fixture.sample(acceleration: 1), fromStart: 0)
        fixture.motion.failLate(fromStart: 0)
        XCTAssertEqual(fixture.controller.visualIntensity, intensity)
        XCTAssertFalse(fixture.controller.motionUnavailable)
        fixture.setActivity(playing: true)
        fixture.quietFrames(40)
        fixture.motion.failLate(fromStart: 0)
        XCTAssertEqual(fixture.controller.visualSeed, seed)
        XCTAssertEqual(fixture.controller.visualIntensity, intensity)
        XCTAssertEqual(fixture.controller.visualAnimationRate, 0.5)
        XCTAssertFalse(fixture.controller.motionUnavailable)
        XCTAssertEqual(fixture.motion.startCalls, 2)
        fixture.emitTap()
        XCTAssertFalse(fixture.controller.hasVisibleVisualInterference)
        XCTAssertFalse(fixture.motion.isRunning)
    }

    func testPolicySuspensionPreservesIntensityAndDiscardsAnUnfinishedTap() throws {
        let fixture = try RetroFixture()
        defer { fixture.cleanup() }
        fixture.controller.setVisualEnabled(true)
        fixture.setActivity(playing: false)
        fixture.quietFrames(20)
        let intensity = fixture.controller.visualIntensity
        fixture.emit(acceleration: 0.4)
        fixture.setActivity(playing: false, visualAllowed: false)
        XCTAssertFalse(fixture.motion.isRunning)
        fixture.clock.time += 0.01
        fixture.setActivity(playing: false)
        fixture.emit(acceleration: 0)
        XCTAssertEqual(fixture.controller.visualAnimationRate, 1,
                       "A pre-suspension impulse cannot finish in the resumed stream")
        fixture.quietFrames(20)
        fixture.emitTap()
        XCTAssertEqual(fixture.controller.visualIntensity, intensity)
        XCTAssertEqual(fixture.controller.visualAnimationRate, 0.5)
    }

    func testMotionSamplesAndAcceptedTapsNeverChangePersistedSettings() throws {
        let fixture = try RetroFixture()
        defer { fixture.cleanup() }
        fixture.defaults.set(7, forKey: RadioPreferences.effectIntensityKey)
        fixture.defaults.set(4, forKey: RadioPreferences.backgroundIntensityKey)
        fixture.controller.setVisualEnabled(true)
        fixture.setActivity(playing: true)
        let before = fixture.defaults.persistentDomain(forName: fixture.suiteName) ?? [:]
        fixture.quietFrames(40)
        fixture.emitTap()
        fixture.quietFrames(21)
        fixture.emitTap()
        let after = fixture.defaults.persistentDomain(forName: fixture.suiteName) ?? [:]
        XCTAssertTrue(NSDictionary(dictionary: before).isEqual(to: after))
        XCTAssertEqual(fixture.controller.visualAnimationRate, 0)
    }

    func testMotionErrorCompletesVisualAttemptAndDoesNotRetryUntilNewEnable() throws {
        let fixture = try RetroFixture()
        defer { fixture.cleanup() }
        fixture.controller.setVisualEnabled(true)
        fixture.setActivity(playing: false)
        fixture.quietFrames(20)
        let seed = fixture.controller.visualSeed
        fixture.motion.fail()
        XCTAssertTrue(fixture.controller.motionUnavailable)
        XCTAssertEqual(fixture.controller.visualIntensity, 0.03)
        XCTAssertTrue(fixture.controller.visualEnabled)
        for _ in 0..<10 {
            fixture.clock.time += 2.01
            fixture.controller.checkStaleness()
        }
        fixture.setActivity(playing: false, active: false)
        fixture.setActivity(playing: false)
        XCTAssertEqual(fixture.motion.startCalls, 1, "A completed visual attempt needs no sensor retry")
        XCTAssertFalse(fixture.motion.isRunning)
        XCTAssertEqual(fixture.controller.visualSeed, seed)
        fixture.controller.setVisualEnabled(false)
        fixture.controller.setVisualEnabled(true)
        fixture.quietFrames(20)
        XCTAssertFalse(fixture.controller.motionUnavailable)
        XCTAssertTrue(fixture.controller.hasVisibleVisualInterference)
        XCTAssertTrue(fixture.motion.isRunning)
        XCTAssertEqual(fixture.motion.startCalls, 2)
    }

    func testUnavailableHardwareAndSynchronousStartFailureBothSettleAtMinimum() throws {
        for hardwareAvailable in [false, true] {
            let fixture = try RetroFixture()
            defer { fixture.cleanup() }
            fixture.motion.isAvailable = hardwareAvailable
            fixture.motion.startSucceeds = false
            fixture.controller.setVisualEnabled(true)
            fixture.setActivity(playing: false)
            XCTAssertTrue(fixture.controller.motionUnavailable)
            XCTAssertEqual(fixture.controller.visualIntensity, 0.03)
            XCTAssertTrue(fixture.controller.visualEnabled)
            XCTAssertFalse(fixture.motion.isRunning)
            fixture.clock.time += 20
            fixture.controller.checkStaleness()
            XCTAssertEqual(fixture.motion.startCalls, hardwareAvailable ? 1 : 0)
        }
    }

    func testTwoCloseTapsSlowThenStopTheVisualEffectAcrossSceneResume() throws {
        let fixture = try RetroFixture()
        defer { fixture.cleanup() }
        fixture.controller.setVisualEnabled(true)
        fixture.setActivity(playing: false)
        let seed = fixture.controller.visualSeed
        let intensity = fixture.controller.visualIntensity
        XCTAssertEqual(fixture.controller.visualAnimationRate, 1)
        fixture.quietFrames(40)
        fixture.emitTap()
        XCTAssertEqual(fixture.controller.visualAnimationRate, 0.5)
        XCTAssertEqual(fixture.controller.visualIntensity, intensity)
        XCTAssertTrue(fixture.controller.hasVisibleVisualInterference)
        XCTAssertTrue(fixture.motion.isRunning)
        fixture.quietFrames(21)
        fixture.emitTap()
        XCTAssertEqual(fixture.controller.visualAnimationRate, 0)
        XCTAssertEqual(fixture.controller.visualIntensity, 0.03)
        XCTAssertFalse(fixture.controller.hasVisibleVisualInterference)
        XCTAssertFalse(fixture.motion.isRunning)
        XCTAssertTrue(fixture.controller.visualEnabled)
        XCTAssertTrue(RadioPreferences(defaults: fixture.defaults).visualInterferenceEnabled)
        fixture.setActivity(playing: false, active: false)
        fixture.setActivity(playing: false)
        fixture.clock.time += 10
        fixture.controller.checkStaleness()
        fixture.motion.failLate(fromStart: 0)
        XCTAssertFalse(fixture.controller.motionUnavailable)
        XCTAssertEqual(fixture.motion.startCalls, 1)
        XCTAssertEqual(fixture.controller.visualSeed, seed)
        fixture.controller.setVisualEnabled(false)
        fixture.controller.setVisualEnabled(true)
        XCTAssertEqual(fixture.controller.visualAnimationRate, 1)
        XCTAssertTrue(fixture.controller.hasVisibleVisualInterference)
        XCTAssertTrue(fixture.motion.isRunning)
        XCTAssertEqual(fixture.motion.startCalls, 2)
    }

    func testNoInitialSamplesTimeOutToMinimumAndStopTheStream() throws {
        let fixture = try RetroFixture()
        defer { fixture.cleanup() }
        fixture.controller.setVisualEnabled(true)
        fixture.setActivity(playing: false)
        fixture.clock.time += 0.9
        fixture.controller.checkStaleness()
        XCTAssertFalse(fixture.controller.motionUnavailable)
        fixture.clock.time += 0.11
        fixture.controller.checkStaleness()
        XCTAssertTrue(fixture.controller.motionUnavailable)
        XCTAssertEqual(fixture.controller.visualIntensity, 0.03)
        XCTAssertFalse(fixture.motion.isRunning)
        XCTAssertTrue(fixture.controller.visualEnabled)
    }

    func testSilentCallbackLossAndUnexpectedServiceStopCompleteTheVisualAttempt() throws {
        for silentlyStopped in [false, true] {
            let fixture = try RetroFixture()
            defer { fixture.cleanup() }
            fixture.controller.setVisualEnabled(true)
            fixture.setActivity(playing: true)
            fixture.quietFrames(40)
            fixture.motion.isRunning = !silentlyStopped
            fixture.clock.time += 1.01
            fixture.controller.checkStaleness()
            XCTAssertTrue(fixture.controller.motionUnavailable)
            XCTAssertEqual(fixture.controller.visualIntensity, 0.03)
            XCTAssertFalse(fixture.motion.isRunning)
            fixture.clock.time += 100
            fixture.controller.checkStaleness()
            XCTAssertEqual(fixture.motion.startCalls, 1)
        }
    }

    func testMalformedAndOutOfOrderSamplesCannotKeepAStalledServiceAlive() throws {
        let fixture = try RetroFixture()
        defer { fixture.cleanup() }
        fixture.controller.setVisualEnabled(true)
        fixture.setActivity(playing: false)
        fixture.quietFrames(20)
        let lastTimestamp = fixture.clock.time
        fixture.clock.time += 0.8
        for sample in [
            MotionSample(timestamp: .nan, gravity: MotionVector(x: 0, y: -1, z: 0), userAcceleration: .zero),
            MotionSample(timestamp: fixture.clock.time, gravity: .zero, userAcceleration: .zero),
            MotionSample(timestamp: lastTimestamp, gravity: MotionVector(x: 0, y: -1, z: 0), userAcceleration: .zero),
            MotionSample(timestamp: fixture.clock.time + 100, gravity: MotionVector(x: 0, y: -1, z: 0), userAcceleration: .zero)
        ] { fixture.motion.emit(sample) }
        fixture.clock.time += 0.21
        fixture.controller.checkStaleness()
        XCTAssertTrue(fixture.controller.motionUnavailable)
        XCTAssertEqual(fixture.controller.visualIntensity, 0.03)
        XCTAssertFalse(fixture.motion.isRunning)
    }

    func testTouchAndOwnHapticFeedbackDoNotActAsVisualTaps() throws {
        let fixture = try RetroFixture()
        defer { fixture.cleanup() }
        fixture.controller.setVisualEnabled(true)
        fixture.setActivity(playing: false)
        fixture.quietFrames(20)
        let initial = fixture.controller.visualIntensity
        fixture.controller.interactionChanged(true)
        fixture.emit(acceleration: 0.5)
        fixture.emit(acceleration: 0)
        fixture.controller.interactionChanged(false)
        XCTAssertEqual(fixture.controller.visualAnimationRate, 1)
        fixture.quietFrames(40)
        fixture.controller.suppressOwnFeedback()
        fixture.emit(acceleration: 0.5)
        fixture.emit(acceleration: 0)
        XCTAssertEqual(fixture.controller.visualIntensity, initial)
        XCTAssertEqual(fixture.controller.visualAnimationRate, 1)
        fixture.quietFrames(40)
        fixture.emit(acceleration: 0.5)
        fixture.emit(acceleration: 0)
        XCTAssertEqual(fixture.controller.visualIntensity, initial)
        XCTAssertEqual(fixture.controller.visualAnimationRate, 0.5)
    }
}

@MainActor
private final class RetroFixture {
    let suiteName: String
    let defaults: UserDefaults
    let motion: RetroMotionDouble
    let clock: RetroClock
    let controller: RetroEffectsController

    init() throws {
        let suiteName = "RetroEffectsControllerTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let motion = RetroMotionDouble()
        let clock = RetroClock()
        self.suiteName = suiteName
        self.defaults = defaults
        self.motion = motion
        self.clock = clock
        controller = RetroEffectsController(defaults: defaults, motion: motion,
                                            now: { clock.time }, startsWatchdog: false)
    }

    func setActivity(playing: Bool, active: Bool = true, visualAllowed: Bool = true) {
        controller.setActivity(RetroActivity(isVisible: true, isSceneActive: active,
                                             isPlaying: playing, visualAllowed: visualAllowed))
    }

    func quietFrames(_ count: Int) {
        for _ in 0..<count { emit() }
    }

    func emitTap() {
        emit(acceleration: 0.4)
        emit(acceleration: 0)
    }

    func emit(acceleration: Double = 0) {
        clock.time += 0.01
        motion.emit(sample(acceleration: acceleration))
    }

    func sample(acceleration: Double = 0) -> MotionSample {
        MotionSample(timestamp: clock.time, gravity: MotionVector(x: 0, y: -1, z: 0),
                     userAcceleration: MotionVector(x: acceleration, y: 0, z: 0))
    }

    func cleanup() {
        controller.stop()
        defaults.removePersistentDomain(forName: suiteName)
    }
}

@MainActor
private final class RetroClock { var time: TimeInterval = 10 }

@MainActor
private final class RetroMotionDouble: RetroMotionStreaming {
    var isAvailable = true
    var isRunning = false
    var startSucceeds = true
    private(set) var startCalls = 0
    private var sampleCallbacks: [@MainActor (MotionSample) -> Void] = []
    private var failureCallbacks: [@MainActor () -> Void] = []

    func start(onSample: @escaping @MainActor (MotionSample) -> Void,
               onUnavailable: @escaping @MainActor () -> Void) -> Bool {
        startCalls += 1
        sampleCallbacks.append(onSample)
        failureCallbacks.append(onUnavailable)
        isRunning = isAvailable && startSucceeds
        if !isRunning { onUnavailable() }
        return isRunning
    }

    func stop() { isRunning = false }
    func emit(_ sample: MotionSample) { if isRunning { sampleCallbacks.last?(sample) } }
    func emitLate(_ sample: MotionSample, fromStart index: Int) { sampleCallbacks[index](sample) }
    func failLate(fromStart index: Int) { failureCallbacks[index]() }
    func fail() { isRunning = false; failureCallbacks.last?() }
}
