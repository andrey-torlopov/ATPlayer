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

    func testFirstTapHalvesRollSpeedAndSecondTapSettlesEveryStartingIntensity() {
        for seed in UInt64(0)...100 {
            var state = VisualInterferenceState(seed: seed)
            let start = state
            state.acceptTap()
            XCTAssertEqual(state.rollSpeed, start.rollSpeed / 2, accuracy: 1e-12)
            XCTAssertEqual(state.animationRate, 0.5)
            XCTAssertEqual(state.intensity, start.intensity)

            state.acceptTap()
            XCTAssertTrue(state.isMinimal)
            XCTAssertEqual(state.animationRate, 0)
            XCTAssertEqual(state.rollSpeed, 0)
            let settled = state
            state.acceptTap()
            XCTAssertEqual(state, settled)
            state.reset(seed: seed)
            XCTAssertEqual(state, start)
        }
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
