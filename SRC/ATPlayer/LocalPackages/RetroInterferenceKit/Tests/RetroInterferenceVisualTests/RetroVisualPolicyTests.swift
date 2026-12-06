import XCTest
@testable import RetroInterferenceVisual

final class RetroVisualPolicyTests: XCTestCase {
    func testSlowStageAdvancesTheRollAndGrainClockAtHalfRateAcrossFrameRates() {
        var parameters = RetroVisualParameters(intensity: 0.8, seed: 1)
        for fps in [15.0, 30.0] {
            let frame = 1 / fps
            parameters.animationRate = 1
            XCTAssertEqual(parameters.animationDelta(for: frame), frame)
            parameters.animationRate = 0.5
            XCTAssertEqual(parameters.animationDelta(for: frame), frame / 2)
            parameters.animationRate = 0
            XCTAssertEqual(parameters.animationDelta(for: frame), 0)
        }
    }

    func testMinimumReleasesSnapshotSurfaceWithoutChangingEnabledPreference() {
        var configuration = RetroSnapshotConfiguration(
            isEnabled: true, isActive: true,
            parameters: RetroVisualParameters(intensity: 0.6, seed: 1))
        XCTAssertTrue(configuration.shouldRun)
        for intensity in [0.05, 0.04, 0.03, 0, -.infinity, .nan] {
            configuration.parameters.intensity = intensity
            XCTAssertFalse(configuration.shouldRun, "A faint or invalid snapshot must reveal the live UI")
            XCTAssertTrue(configuration.isEnabled, "Rendering cutoff must not erase the user's preference")
        }
        configuration.parameters.intensity = 0.051
        XCTAssertTrue(configuration.shouldRun)
    }

    func testAccessibilityMinimumAlsoShowsLiveContentWithoutAStaticSnapshot() {
        var configuration = RetroSnapshotConfiguration(
            isEnabled: true, isActive: true,
            parameters: RetroVisualParameters(intensity: 0.9, seed: 1, reduceMotion: true))
        XCTAssertFalse(configuration.shouldRun)
        configuration.parameters.reduceMotion = false
        configuration.parameters.dimFlashingLights = true
        XCTAssertFalse(configuration.shouldRun)
        configuration.parameters.dimFlashingLights = false
        XCTAssertTrue(configuration.shouldRun, "The requested intensity is retained when system settings change")
    }

    func testAccessibilityAlwaysUsesStableMinimumWithoutOverwritingRequestedIntensity() {
        var value = RetroVisualParameters(intensity: 0.9, seed: 7, reduceMotion: true)
        XCTAssertEqual(value.effectiveIntensity, 0.03)
        XCTAssertEqual(value.intensity, 0.9)
        value.reduceMotion = false
        XCTAssertEqual(value.effectiveIntensity, 0.9)
        value.dimFlashingLights = true
        XCTAssertTrue(value.usesStaticPicture)
        XCTAssertEqual(value.effectiveIntensity, 0.03)
    }

    func testMalformedParametersCannotReachGPUOrCreateAnUnboundedCaptureLoop() {
        let values = [Double.nan, Double.infinity, -.infinity]
        for value in values {
            let parameters = RetroVisualParameters(intensity: value, seed: 0)
            XCTAssertEqual(parameters.effectiveIntensity, 0.03)
            let configuration = RetroSnapshotConfiguration(
                isEnabled: true, isActive: true, preferredFPS: Int.max,
                snapshotInterval: value, resolutionScale: value,
                maximumTextureDimension: Int.max, parameters: parameters)
            XCTAssertEqual(configuration.boundedFPS, 30)
            XCTAssertEqual(configuration.boundedSnapshotInterval, 0.5)
            XCTAssertEqual(configuration.boundedResolutionScale, 0.5)
            XCTAssertEqual(configuration.boundedMaximumTextureDimension, 4_096)
        }
    }

    func testLateFrameCannotRestoreAnOldLayoutOrAnInactiveSurface() {
        var gate = RetroFrameGate()
        let old = gate.invalidate(isActive: true)
        XCTAssertTrue(gate.accept(generation: old, timestamp: 10))
        let current = gate.invalidate(isActive: true)
        XCTAssertFalse(gate.accept(generation: old, timestamp: 11))
        XCTAssertTrue(gate.accept(generation: current, timestamp: 11))
        gate.invalidate(isActive: false)
        XCTAssertFalse(gate.accept(generation: current, timestamp: 12))
        XCTAssertFalse(gate.accept(generation: gate.generation, timestamp: 12))
    }

    func testFailedCaptureRevokesPresentedFrameUntilAFreshCaptureSucceeds() {
        var gate = RetroFrameGate()
        let first = gate.invalidate(isActive: true)
        XCTAssertFalse(gate.canPresent(generation: first))
        XCTAssertTrue(gate.accept(generation: first, timestamp: 1))
        XCTAssertTrue(gate.canPresent(generation: first))

        // The failure/pending path invalidates without scheduling another immediate capture.
        let retry = gate.invalidate(isActive: true)
        XCTAssertFalse(gate.canPresent(generation: first))
        XCTAssertFalse(gate.canPresent(generation: retry))
        XCTAssertFalse(gate.accept(generation: first, timestamp: 2))
        XCTAssertTrue(gate.accept(generation: retry, timestamp: 3))
        XCTAssertTrue(gate.canPresent(generation: retry))
        gate.invalidate(isActive: false)
        XCTAssertFalse(gate.canPresent(generation: retry))
    }

    func testOutOfOrderAndMalformedTimestampsCannotReplaceCurrentPicture() {
        var gate = RetroFrameGate()
        let generation = gate.invalidate(isActive: true)
        XCTAssertFalse(gate.accept(generation: generation, timestamp: .nan))
        XCTAssertFalse(gate.accept(generation: generation, timestamp: .infinity))
        XCTAssertFalse(gate.accept(generation: generation, timestamp: -1))
        XCTAssertTrue(gate.accept(generation: generation, timestamp: 1))
        XCTAssertFalse(gate.accept(generation: generation, timestamp: 0.5))
        XCTAssertTrue(gate.accept(generation: generation, timestamp: 2))
        XCTAssertEqual(gate.acceptedTimestamp, 2)
    }
}

#if canImport(UIKit) && canImport(MetalKit)
import CoreGraphics
import MetalKit

@MainActor
final class RetroSnapshotUploadTests: XCTestCase {
    func testSnapshotUploadPreservesTopRowAndCurrentTextureIsNotReusable() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable") }
        let renderer = try RetroMetalRenderer(device: device)
        let pool = RetroSnapshotTexturePool(device: device)
        // First scanline is red; second is green. A vertical flip would move a control's hit target.
        let rgba = Data([255, 0, 0, 255, 0, 255, 0, 255])
        let provider = try XCTUnwrap(CGDataProvider(data: rgba as CFData))
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let image = try XCTUnwrap(CGImage(width: 1, height: 2, bitsPerComponent: 8,
            bitsPerPixel: 32, bytesPerRow: 4, space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let texture = try XCTUnwrap(pool.upload(image, renderer: renderer))
        var bgra = [UInt8](repeating: 0, count: 8)
        bgra.withUnsafeMutableBytes { bytes in
            if let base = bytes.baseAddress {
                texture.getBytes(base, bytesPerRow: 4,
                                 from: MTLRegionMake2D(0, 0, 1, 2), mipmapLevel: 0)
            }
        }
        XCTAssertEqual(bgra, [0, 0, 255, 255, 0, 255, 0, 255])
        XCTAssertTrue(renderer.canReplaceTexture(texture))
        XCTAssertTrue(renderer.setFrame(RetroVisualFrame(texture: texture, timestamp: 1, generation: 1)))
        XCTAssertFalse(renderer.canReplaceTexture(texture))
        renderer.stop()
        XCTAssertTrue(renderer.canReplaceTexture(texture))
    }
}
#endif
