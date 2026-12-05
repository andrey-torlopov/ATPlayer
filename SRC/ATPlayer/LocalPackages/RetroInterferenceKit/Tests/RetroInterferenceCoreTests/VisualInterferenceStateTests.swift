import RetroInterferenceCore
import XCTest

final class VisualInterferenceStateTests: XCTestCase {
    func testSeededIntensityHasExpectedRangeAndReproducibility() {
        for seed in UInt64(0)...UInt64(100) {
            let state = VisualInterferenceState(seed: seed)
            XCTAssertEqual(state, VisualInterferenceState(seed: seed))
            XCTAssertGreaterThanOrEqual(state.intensity, 0.60)
            XCTAssertLessThanOrEqual(state.intensity, 1)
        }
    }

    func testEachTapDecreasesNoiseAndRollSpeedWithoutCrossingFloor() {
        var state = VisualInterferenceState(seed: 77)
        var previousIntensity = state.intensity
        var previousSpeed = state.rollSpeed
        var taps = 0
        while !state.isMinimal && taps < 10 {
            state.acceptTap()
            taps += 1
            XCTAssertLessThan(state.intensity, previousIntensity)
            XCTAssertLessThan(state.rollSpeed, previousSpeed)
            XCTAssertGreaterThanOrEqual(state.intensity, VisualInterferenceState.minimumIntensity)
            previousIntensity = state.intensity
            previousSpeed = state.rollSpeed
        }
        XCTAssertTrue(state.isMinimal)
        XCTAssertTrue((4...7).contains(taps))
        XCTAssertEqual(state.rollSpeed, 0)
        state.acceptTap()
        XCTAssertEqual(state.intensity, 0.03)
    }

    func testUnavailableMotionCompletesAttemptAndResetStartsNewOne() {
        var state = VisualInterferenceState(seed: 1)
        state.settleAtMinimum()
        XCTAssertTrue(state.isMinimal)
        XCTAssertEqual(state.rollSpeed, 0)
        state.acceptTap()
        XCTAssertTrue(state.isMinimal)
        state.reset(seed: 2)
        XCTAssertFalse(state.isMinimal)
        XCTAssertEqual(state, VisualInterferenceState(seed: 2))
    }
}
