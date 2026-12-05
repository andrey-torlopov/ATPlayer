import RetroInterferenceCore
import XCTest

final class TapDetectorTests: XCTestCase {
    func testShortCompletedImpulseTriggersExactlyOnce() {
        var detector = readyDetector()
        XCTAssertFalse(detector.process(sample(0.21, acceleration: 0.4)))
        XCTAssertFalse(detector.process(sample(0.22, acceleration: 0.3)))
        XCTAssertTrue(detector.process(sample(0.23, acceleration: 0)))
        for frame in 24...40 { XCTAssertFalse(detector.process(sample(Double(frame) / 100, acceleration: 0))) }
    }

    func testImpulseCanRiseThroughReleaseBandBeforeReachingPeak() {
        var detector = readyDetector()
        XCTAssertFalse(detector.process(sample(0.21, acceleration: 0.12)))
        XCTAssertFalse(detector.process(sample(0.22, acceleration: 0.4)))
        XCTAssertFalse(detector.process(sample(0.23, acceleration: 0.11)))
        XCTAssertTrue(detector.process(sample(0.24, acceleration: 0)))
    }

    func testLongMovementAndInitialHighAccelerationAreNotTaps() {
        var detector = readyDetector()
        for frame in 21...80 { XCTAssertFalse(detector.process(sample(Double(frame) / 100, acceleration: 0.5))) }
        XCTAssertFalse(detector.process(sample(0.81, acceleration: 0)))
        detector.reset()
        XCTAssertFalse(detector.process(sample(1, acceleration: 0.5)))
        XCTAssertFalse(detector.process(sample(1.01, acceleration: 0)))
    }

    func testCooldownRequiresQuietRecoveryBeforeAnotherTap() {
        var detector = readyDetector()
        detector.process(sample(0.21, acceleration: 0.4))
        XCTAssertTrue(detector.process(sample(0.22, acceleration: 0)))
        for frame in 23...35 { detector.process(sample(Double(frame) / 100, acceleration: 0)) }
        XCTAssertFalse(detector.process(sample(0.36, acceleration: 0.4)))
        XCTAssertFalse(detector.process(sample(0.37, acceleration: 0)))
        for frame in 38...70 { detector.process(sample(Double(frame) / 100, acceleration: 0)) }
        XCTAssertFalse(detector.process(sample(0.71, acceleration: 0.5)))
        XCTAssertTrue(detector.process(sample(0.72, acceleration: 0)))
    }

    func testTouchAndHapticSuppressionCancelsAnInProgressImpulse() {
        var detector = readyDetector()
        detector.process(sample(0.21, acceleration: 0.5))
        detector.suppress(until: 0.5)
        XCTAssertFalse(detector.process(sample(0.22, acceleration: 0)))
        for frame in 23...70 {
            XCTAssertFalse(detector.process(sample(Double(frame) / 100, acceleration: 0)))
        }
        XCTAssertFalse(detector.process(sample(0.71, acceleration: 0.4)))
        XCTAssertTrue(detector.process(sample(0.72, acceleration: 0)))
    }

    func testGapsMalformedSamplesAndLowAccelerationDoNotCreateTaps() {
        var detector = readyDetector()
        XCTAssertFalse(detector.process(sample(0.21, acceleration: 0.17)))
        XCTAssertFalse(detector.process(sample(0.22, acceleration: 0)))
        for frame in 23...40 { detector.process(sample(Double(frame) / 100, acceleration: 0)) }
        XCTAssertFalse(detector.process(sample(0.41, acceleration: 0.5)))
        XCTAssertFalse(detector.process(sample(0.60, acceleration: 0)), "Missing samples cannot prove a short impulse")
        XCTAssertFalse(detector.process(sample(.nan, acceleration: 0.5)))
        XCTAssertFalse(detector.process(sample(0.61, acceleration: .infinity)))
        XCTAssertFalse(detector.process(sample(0.59, acceleration: 0.5)))
    }

    private func readyDetector() -> TapDetector {
        var detector = TapDetector()
        for frame in 0...20 { detector.process(sample(Double(frame) / 100, acceleration: 0)) }
        return detector
    }

    private func sample(_ timestamp: Double, acceleration: Double) -> MotionSample {
        MotionSample(timestamp: timestamp, gravity: MotionVector(x: 0, y: -1, z: 0),
                     userAcceleration: MotionVector(x: acceleration, y: 0, z: 0))
    }
}
