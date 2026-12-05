@testable import PlayerFeature
import XCTest

final class RetroActivityTests: XCTestCase {
    func testBackgroundAndHiddenPlayerNeverRequestSensors() {
        for activity in [RetroActivity(isVisible: false, isSceneActive: true, isPlaying: true),
                         RetroActivity(isVisible: true, isSceneActive: false, isPlaying: true)] {
            XCTAssertFalse(activity.needsVisualMotion(enabled: true))
        }
    }

    func testVisualTapsRemainAvailableOnPauseButDisabledEffectDoesNotRequestMotion() {
        for isPlaying in [false, true] {
            let activity = RetroActivity(isVisible: true, isSceneActive: true, isPlaying: isPlaying)
            XCTAssertTrue(activity.needsVisualMotion(enabled: true))
            XCTAssertFalse(activity.needsVisualMotion(enabled: false))
        }
    }

    func testVisualPolicySuspendsMotionRegardlessOfPlayback() {
        for isPlaying in [false, true] {
            let activity = RetroActivity(isVisible: true, isSceneActive: true,
                                         isPlaying: isPlaying, visualAllowed: false)
            XCTAssertFalse(activity.needsVisualMotion(enabled: true))
        }
    }
}
