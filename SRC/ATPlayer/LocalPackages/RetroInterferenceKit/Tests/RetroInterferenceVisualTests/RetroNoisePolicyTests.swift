import XCTest
@testable import RetroInterferenceVisual

final class RetroNoisePolicyTests: XCTestCase {
    func testSilenceAndMalformedAudioLevelsNeverLeaveResidualGrain() {
        for level in [0.0, -1.0, Double.nan, Double.infinity, -.infinity,
                      RetroNoisePolicy.negligibleIntensity] {
            for staticMode in [false, true] {
                let policy = RetroNoisePolicy(intensity: level, isActive: true, reduceMotion: staticMode)
                XCTAssertFalse(policy.shouldRender)
                XCTAssertFalse(policy.shouldAnimate)
            }
        }
    }

    func testInactiveHostReleasesDrawingRegardlessOfAudioLevel() {
        let policy = RetroNoisePolicy(intensity: 1, isActive: false)
        XCTAssertFalse(policy.shouldRender)
        XCTAssertFalse(policy.shouldAnimate)
    }

    func testAccessibilityKeepsPatternStaticAndBoundsOpacityWithoutCreatingNoiseAtZero() {
        let motion = RetroNoisePolicy(intensity: 0.9, isActive: true, reduceMotion: true)
        let flashes = RetroNoisePolicy(intensity: 0.9, isActive: true, dimFlashingLights: true)
        XCTAssertTrue(motion.shouldRender)
        XCTAssertFalse(motion.shouldAnimate)
        XCTAssertEqual(motion.renderIntensity, RetroNoisePolicy.maximumStaticIntensity)
        XCTAssertEqual(flashes.renderIntensity, motion.renderIntensity)
        XCTAssertFalse(flashes.shouldAnimate)
        XCTAssertFalse(RetroNoisePolicy(intensity: 0, isActive: true, dimFlashingLights: true).shouldRender)
    }

    func testStaticAudioVariationAboveCapDoesNotRequireAnotherGPUFrame() {
        let previous = RetroNoisePolicy(intensity: 0.2, isActive: true, reduceMotion: true, seed: 7)
        let louder = RetroNoisePolicy(intensity: 0.9, isActive: true, reduceMotion: true, seed: 7)
        let quieter = RetroNoisePolicy(intensity: 0.01, isActive: true, reduceMotion: true, seed: 7)
        let newSeed = RetroNoisePolicy(intensity: 0.2, isActive: true, reduceMotion: true, seed: 8)
        XCTAssertTrue(previous.hasSamePicture(as: louder))
        XCTAssertFalse(previous.hasSamePicture(as: quieter))
        XCTAssertFalse(previous.hasSamePicture(as: newSeed))
    }

    func testActiveNoiseTracksBoundedAudioIntensityAndFrameBudget() {
        let policy = RetroNoisePolicy(intensity: 0.4, isActive: true, preferredFPS: Int.max)
        XCTAssertTrue(policy.shouldRender)
        XCTAssertTrue(policy.shouldAnimate)
        XCTAssertEqual(policy.renderIntensity, 0.4)
        XCTAssertEqual(policy.boundedFPS, 30)
        XCTAssertEqual(RetroNoisePolicy(intensity: 2, isActive: true).renderIntensity, 1)
        XCTAssertEqual(RetroNoisePolicy(intensity: 0.4, isActive: true, preferredFPS: -1).boundedFPS, 1)
    }

    func testDialBoostsQuietRadioWithoutLiftingSilenceOrStaticAccessibilityCap() {
        let quiet = RetroNoisePolicy(intensity: 0.2, isActive: true)
        XCTAssertGreaterThan(quiet.dialIntensity, quiet.normalizedIntensity)
        XCTAssertEqual(RetroNoisePolicy(intensity: 0, isActive: true).dialIntensity, 0)
        XCTAssertEqual(RetroNoisePolicy(intensity: 1, isActive: true).dialIntensity, 1)
        for staticMode in [RetroNoisePolicy(intensity: 1, isActive: true, reduceMotion: true),
                           RetroNoisePolicy(intensity: 1, isActive: true, dimFlashingLights: true)] {
            XCTAssertEqual(staticMode.dialIntensity, RetroNoisePolicy.maximumStaticIntensity)
            XCTAssertFalse(staticMode.shouldAnimate)
        }
    }
}
