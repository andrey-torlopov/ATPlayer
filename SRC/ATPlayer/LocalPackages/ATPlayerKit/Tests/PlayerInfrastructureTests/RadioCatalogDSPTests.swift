import Foundation
import PlaybackDomain
import RadioDSP
import XCTest

final class RadioCatalogDSPTests: XCTestCase {
    private func makeDSP() throws -> OpaquePointer {
        let dsp = try XCTUnwrap(RadioDSPCreate(8_000, 2, 41))
        let pcm = [Float](repeating: 0.03, count: 8_000)
        for source in 0..<6 {
            let installed = pcm.withUnsafeBufferPointer {
                RadioDSPSetNoiseSource(dsp, UInt32(source), $0.baseAddress, UInt64($0.count))
            }
            guard installed else { RadioDSPDestroy(dsp); throw NSError(domain: "RadioCatalogDSPTests", code: 1) }
        }
        return dsp
    }

    private func render(_ dsp: OpaquePointer, frames: Int = 800, time: Int64 = 0) -> (Float, Float) {
        var left = [Float](repeating: 0.2, count: frames)
        var right = [Float](repeating: -0.2, count: frames)
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                _ = RadioDSPProcess(dsp, l.baseAddress, r.baseAddress, UInt32(frames), time)
            }
        }
        return (left.last ?? 0, right.last ?? 0)
    }

    func testNoiseAmountTracksManualBackgroundAtDifferentIntensities() throws {
        var noiseLevels: [Float] = []
        for intensity in [Int32(1), 5, 10] {
            let dsp = try makeDSP()
            defer { RadioDSPDestroy(dsp) }
            RadioDSPSetSettings(dsp, intensity, intensity)
            // The existing end-of-track rule prevents new events while the
            // reference settles, isolating the manually selected background.
            RadioDSPResetReception(dsp, 1)
            RadioDSPSetTransport(dsp, true)
            var output: (Float, Float) = (0, 0)
            for block in 0..<100 { output = render(dsp, time: Int64(block * 800)) }
            noiseLevels.append((output.0 + output.1) / 2)
            // Anti-phase music cancels; the unit-RMS constant texture exposes
            // the actual noise/reference ratio independently of settings.
            let audibleRatio = Double((output.0 + output.1) / 2) / 0.2
            XCTAssertEqual(RadioDSPNoiseAmount(dsp), audibleRatio / 0.675, accuracy: 0.001)
            XCTAssertEqual(RadioDSPInterferenceCount(dsp), 0)
            XCTAssertGreaterThan(output.0 - output.1, 0, "Music stays present with the selected background")
        }
        XCTAssertGreaterThan(noiseLevels[0], 0)
        XCTAssertLessThan(noiseLevels[0], noiseLevels[1])
        XCTAssertLessThan(noiseLevels[1], noiseLevels[2])
        XCTAssertEqual(noiseLevels[0], 0.028, accuracy: 0.0001)
    }

    func testNoiseAmountTracksActualRandomEnvelopeWithUnchangedSettings() throws {
        let dsp = try makeDSP()
        defer { RadioDSPDestroy(dsp) }
        XCTAssertEqual(RadioDSPNoiseAmount(nil), 0)
        XCTAssertEqual(RadioDSPNoiseAmount(dsp), 0)
        RadioDSPSetSettings(dsp, 10, 0)
        RadioDSPSetTransport(dsp, true)
        _ = render(dsp)
        XCTAssertEqual(RadioDSPNoiseAmount(dsp), 0, "Enabled radio alone must not show visual interference")
        var peak = 0.0
        var returnedToSilence = false
        for block in 1..<250 {
            _ = render(dsp, time: Int64(block * 800))
            let amount = RadioDSPNoiseAmount(dsp)
            XCTAssertTrue(amount.isFinite && (0...1).contains(amount))
            peak = max(peak, amount)
            if peak > 0.99, amount == 0 {
                returnedToSilence = true
                break
            }
        }
        XCTAssertGreaterThan(peak, 0.99, "A full event must reach the normalized maximum")
        XCTAssertTrue(returnedToSilence, "The meter must return to zero between bursts without changing settings")
        XCTAssertEqual(RadioDSPInterferenceCount(dsp), 1)
    }

    func testTransportAndSettledZeroFreezeSourceOrderAndPositions() throws {
        let dsp = try makeDSP()
        defer { RadioDSPDestroy(dsp) }
        XCTAssertTrue(RadioDSPSetNoiseType(dsp, 6))
        RadioDSPSetSettings(dsp, 7, 7)
        RadioDSPSetTransport(dsp, true)
        for block in 0..<30 { _ = render(dsp, time: Int64(block * 800)) }
        RadioDSPSetTransport(dsp, false)
        var stopped = RadioDSPSourceState()
        XCTAssertTrue(RadioDSPGetSourceState(dsp, &stopped))
        for block in 30..<60 {
            let sample = render(dsp, time: Int64(block * 800))
            XCTAssertEqual(sample.0, 0)
            XCTAssertEqual(sample.1, 0)
        }
        var afterStop = RadioDSPSourceState()
        XCTAssertTrue(RadioDSPGetSourceState(dsp, &afterStop))
        XCTAssertEqual(afterStop.current, stopped.current)
        XCTAssertEqual(afterStop.bagIndex, stopped.bagIndex)
        XCTAssertEqual(afterStop.samples.0.positionFraction, stopped.samples.0.positionFraction)
        RadioDSPSetSettings(dsp, 0, 0)
        RadioDSPSetTransport(dsp, true)
        _ = render(dsp, frames: 4_000, time: 48_000)
        var zero = RadioDSPSourceState()
        XCTAssertTrue(RadioDSPGetSourceState(dsp, &zero))
        _ = render(dsp, frames: 16_000, time: 52_000)
        var afterZero = RadioDSPSourceState()
        XCTAssertTrue(RadioDSPGetSourceState(dsp, &afterZero))
        XCTAssertEqual(afterZero.current, zero.current)
        XCTAssertEqual(afterZero.bagIndex, zero.bagIndex)
        XCTAssertEqual(afterZero.samples.0.positionFraction, zero.samples.0.positionFraction)
    }

    func testDisablingMaximumFreezesTimelineWhileAudioFadesOut() throws {
        let dsp = try makeDSP()
        defer { RadioDSPDestroy(dsp) }
        XCTAssertTrue(RadioDSPSetNoiseType(dsp, 6))
        RadioDSPSetSettings(dsp, 7, 7)
        RadioDSPSetTransport(dsp, true)
        for block in 0..<20 { _ = render(dsp, time: Int64(block * 800)) }
        XCTAssertGreaterThan(RadioDSPNoiseAmount(dsp), 0)
        var before = RadioDSPSourceState()
        XCTAssertTrue(RadioDSPGetSourceState(dsp, &before))
        RadioDSPSetSettings(dsp, 0, 0)
        XCTAssertEqual(RadioDSPNoiseAmount(dsp), 0, "Bypass hides the meter before the next render")
        _ = render(dsp, frames: 4_000, time: 16_000)
        XCTAssertEqual(RadioDSPNoiseAmount(dsp), 0)
        var after = RadioDSPSourceState()
        XCTAssertTrue(RadioDSPGetSourceState(dsp, &after))
        XCTAssertEqual(after.current, before.current)
        XCTAssertEqual(after.bagIndex, before.bagIndex)
        XCTAssertEqual(after.randomState, before.randomState)
        XCTAssertEqual(after.samples.0.positionFraction, before.samples.0.positionFraction)
        XCTAssertEqual(after.samples.1.positionFraction, before.samples.1.positionFraction)
        XCTAssertEqual(after.samples.2.positionFraction, before.samples.2.positionFraction)
        XCTAssertEqual(after.samples.3.positionFraction, before.samples.3.positionFraction)
        XCTAssertEqual(after.samples.4.positionFraction, before.samples.4.positionFraction)
        XCTAssertEqual(after.samples.5.positionFraction, before.samples.5.positionFraction)
    }

    func testSourceStateSurvivesFreshGraphWithSameSettings() throws {
        let first = try makeDSP()
        let second = try makeDSP()
        defer { RadioDSPDestroy(first); RadioDSPDestroy(second) }
        RadioDSPSetSettings(first, 7, 4)
        XCTAssertTrue(RadioDSPSetNoiseType(first, 6))
        RadioDSPSetTransport(first, true)
        for block in 0..<36 { _ = render(first, time: Int64(block * 800)) }
        RadioDSPSetTransport(first, false)
        var before = RadioDSPSourceState()
        XCTAssertTrue(RadioDSPGetSourceState(first, &before))
        XCTAssertTrue(RadioDSPRestoreSourceState(second, &before))
        RadioDSPSetSettings(second, 7, 4)
        XCTAssertTrue(RadioDSPSetNoiseType(second, 6))
        var restored = RadioDSPSourceState()
        XCTAssertTrue(RadioDSPGetSourceState(second, &restored))
        XCTAssertEqual(restored.current, before.current)
        XCTAssertEqual(restored.bagIndex, before.bagIndex)
        XCTAssertEqual(restored.randomState, before.randomState)
        XCTAssertEqual(restored.samples.0.positionFraction, before.samples.0.positionFraction)
        XCTAssertEqual(RadioDSPCurrentNoiseSource(second), before.current)
    }

    func testLegacySettingsKeepClassicAndNewSettingsRoundTrip() throws {
        let legacy = Data(#"{"effectIntensity":7,"backgroundIntensity":3,"profileID":"fmAnalog.v1"}"#.utf8)
        let migrated = try JSONDecoder().decode(RadioSettings.self, from: legacy)
        XCTAssertEqual(migrated.noiseType, .classic)
        let settings = RadioSettings(effectIntensity: 7, backgroundIntensity: 3,
                                     noiseType: .random)
        let encoded = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(RadioSettings.self, from: encoded), settings)
        XCTAssertEqual(Set(RadioNoiseType.sources.map(\.rawValue)).count, 6)
        XCTAssertEqual(RadioNoiseType.classic.sourceIndex, 0)
        XCTAssertEqual(RadioNoiseType.random.rawValue, "randomAll.v1")
    }

    func testRemovedSearchFlagIsIgnoredAndNotEncoded() throws {
        let expected = RadioSettings(effectIntensity: 7, backgroundIntensity: 3, noiseType: .random)
        for oldFlag in ["true", "false", #""obsolete""#] {
            let legacy = Data(#"{"effectIntensity":7,"backgroundIntensity":3,"noiseType":"randomAll.v1","frequencySearchEnabled":\#(oldFlag)}"#.utf8)
            let migrated = try JSONDecoder().decode(RadioSettings.self, from: legacy)
            XCTAssertEqual(migrated, expected, "An obsolete flag must not change manual levels or source selection")
            let encoded = try JSONEncoder().encode(migrated)
            let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            XCTAssertEqual(Set(fields.keys), ["effectIntensity", "backgroundIntensity", "noiseType"])
        }
    }
}
