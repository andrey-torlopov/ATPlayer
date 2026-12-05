import Foundation
import MediaPlayer
import PlaybackDomain
import XCTest
@testable import PlayerInfrastructure

@MainActor
final class RemoteCommandTests: XCTestCase {
    func testPauseThenPlayReachModelInOrderWithSeparateTraceIDs() async {
        let service = NowPlayingService()
        defer { service.clear() }
        XCTAssertEqual(service.receive(.play), .noActionableNowPlayingItem)
        let track = PlaybackSnapshot(
            trackID: UUID(), title: "Test", artist: "", duration: 60, currentTime: 12,
            isPlaying: true, canPlayPrevious: false, canPlayNext: false
        )
        service.update(track)
        let delivered = expectation(description: "Both media commands delivered")
        delivered.expectedFulfillmentCount = 2
        var commands: [String] = []
        var ids: [UInt64] = []
        service.handleCommand = { command in
            commands.append(command.traceName)
            if let id = PlaybackTrace.commandID { ids.append(id) }
            delivered.fulfill()
        }
        let statuses = await Task.detached {
            [service.receive(.pause), service.receive(.play)]
        }.value
        XCTAssertEqual(statuses, [.success, .success])
        await fulfillment(of: [delivered], timeout: 3)
        XCTAssertEqual(commands, ["pause", "play"])
        XCTAssertEqual(ids.count, 2)
        if let first = ids.first, let last = ids.last { XCTAssertLessThan(first, last) }
        service.clear()
        XCTAssertEqual(service.receive(.toggle), .noActionableNowPlayingItem)
    }
}
