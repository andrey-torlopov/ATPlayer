import Foundation
import RadioNoiseKit
import XCTest

final class RadioTextureBankTests: XCTestCase {
    private func bank(seed: UInt64 = 41, rate: Double = 8_000, sources: Int = 6) throws -> OpaquePointer {
        let bank = try XCTUnwrap(RadioTextureBankCreate(rate, seed))
        do {
            for index in 0..<sources {
                let frames = Int(rate / 10)
                let samples = (0..<frames).map { Float(sin(Double($0) * Double(index + 1) * 0.08)) * 0.03 }
                let installed = samples.withUnsafeBufferPointer {
                    RadioTextureBankSetSample(bank, UInt32(index), $0.baseAddress, UInt64($0.count))
                }
                guard installed else { throw NSError(domain: "RadioTextureBankTests", code: 1) }
            }
            return bank
        } catch { RadioTextureBankDestroy(bank); throw error }
    }

    func testShuffleCoversEachSourceExactlyOnceAndNeverRepeatsAcrossCycles() throws {
        let bank = try bank()
        defer { RadioTextureBankDestroy(bank) }
        XCTAssertTrue(RadioTextureBankSelect(bank, 6))
        var sequence: [UInt32] = []
        for _ in 0..<20_000 {
            let frame = RadioTextureBankNextFrame(bank)
            if sequence.last != frame.sourceIndex { sequence.append(frame.sourceIndex) }
            if sequence.count == 18 { break }
        }
        XCTAssertEqual(sequence.count, 18)
        guard sequence.count == 18 else { return }
        for offset in stride(from: 0, to: 18, by: 6) {
            XCTAssertEqual(Set(sequence[offset..<(offset + 6)]), Set(UInt32(0)...UInt32(5)))
        }
        for (a, b) in zip(sequence, sequence.dropFirst()) { XCTAssertNotEqual(a, b) }
    }

    func testSnapshotRestoresExactSequenceAndCrossfadeWithoutReplayingFirstCycle() throws {
        let first = try bank(seed: 700)
        let restored = try bank(seed: 999)
        defer { RadioTextureBankDestroy(first); RadioTextureBankDestroy(restored) }
        XCTAssertTrue(RadioTextureBankSelect(first, 6))
        for _ in 0..<1_821 { _ = RadioTextureBankNextFrame(first) }
        var snapshot = RadioTextureBankState()
        XCTAssertTrue(RadioTextureBankGetState(first, &snapshot))
        XCTAssertTrue(RadioTextureBankRestoreState(restored, &snapshot))
        for _ in 0..<10_000 {
            let a = RadioTextureBankNextFrame(first)
            let b = RadioTextureBankNextFrame(restored)
            XCTAssertEqual(a.sourceIndex, b.sourceIndex)
            XCTAssertEqual(a.sample, b.sample)
            XCTAssertEqual(a.rms, b.rms)
        }
    }

    func testGraphRateChangeKeepsOrderAndFractionalPosition() throws {
        let first = try bank(rate: 8_000)
        let restored = try bank(rate: 16_000)
        defer { RadioTextureBankDestroy(first); RadioTextureBankDestroy(restored) }
        XCTAssertTrue(RadioTextureBankSelect(first, 6))
        for _ in 0..<1_821 { _ = RadioTextureBankNextFrame(first) }
        var snapshot = RadioTextureBankState()
        XCTAssertTrue(RadioTextureBankGetState(first, &snapshot))
        XCTAssertTrue(RadioTextureBankRestoreState(restored, &snapshot))
        var actual = RadioTextureBankState()
        XCTAssertTrue(RadioTextureBankGetState(restored, &actual))
        XCTAssertEqual(actual.current, snapshot.current)
        XCTAssertEqual(actual.bagIndex, snapshot.bagIndex)
        XCTAssertEqual(actual.randomState, snapshot.randomState)
        XCTAssertEqual(actual.fadeDuration, snapshot.fadeDuration, accuracy: 1.0 / 16_000)
    }

    func testMissingSourceKeepsWorkingSelectionAndInvalidSnapshotIsRejected() throws {
        let bank = try bank(sources: 1)
        defer { RadioTextureBankDestroy(bank) }
        XCTAssertFalse(RadioTextureBankSelect(bank, 4))
        XCTAssertFalse(RadioTextureBankSetSample(bank, 0, nil, 0))
        XCTAssertEqual(RadioTextureBankAvailableMask(bank), 1)
        XCTAssertTrue(RadioTextureBankSelect(bank, 6))
        for _ in 0..<4_000 {
            let frame = RadioTextureBankNextFrame(bank)
            XCTAssertEqual(frame.sourceIndex, 0)
            XCTAssertTrue(frame.sample.isFinite)
        }
        var snapshot = RadioTextureBankState()
        XCTAssertTrue(RadioTextureBankGetState(bank, &snapshot))
        snapshot.current = 22
        XCTAssertFalse(RadioTextureBankRestoreState(bank, &snapshot))
        XCTAssertEqual(RadioTextureBankCurrentSource(bank), 0)
    }

    func testClassicPCMIsIdenticalToOriginalSamplePlayer() throws {
        let bank = try XCTUnwrap(RadioTextureBankCreate(8_000, 41))
        let pcm = (0..<800).map { Float(sin(Double($0) * 0.08)) * 0.03 }
        let player = try XCTUnwrap(pcm.withUnsafeBufferPointer {
            RadioSampleCreate(8_000, $0.baseAddress, UInt64($0.count), 41 ^ 0x94d049bb133111eb)
        })
        defer { RadioTextureBankDestroy(bank); RadioSampleDestroy(player) }
        XCTAssertTrue(pcm.withUnsafeBufferPointer { RadioTextureBankSetSample(bank, 0, $0.baseAddress, UInt64($0.count)) })
        for _ in 0..<5_000 {
            let frame = RadioTextureBankNextFrame(bank)
            XCTAssertEqual(frame.sample, RadioSampleNextFrame(player))
            XCTAssertEqual(frame.rms, RadioSampleRMS(player))
        }
    }

    func testManualChangesCoalesceUntilSmoothTransitionFinishes() throws {
        let bank = try bank()
        defer { RadioTextureBankDestroy(bank) }
        XCTAssertTrue(RadioTextureBankSelect(bank, 1))
        _ = RadioTextureBankNextFrame(bank)
        XCTAssertTrue(RadioTextureBankSelect(bank, 3))
        XCTAssertTrue(RadioTextureBankSelect(bank, 5))
        for _ in 0..<300 { XCTAssertTrue(RadioTextureBankNextFrame(bank).sample.isFinite) }
        XCTAssertEqual(RadioTextureBankCurrentSource(bank), 5)
    }
}
