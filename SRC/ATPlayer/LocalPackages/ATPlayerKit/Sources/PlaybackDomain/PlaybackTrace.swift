import Foundation
import os

/// On-device diagnostics. Callers pass only event names, anonymous IDs, state and error codes.
public enum PlaybackTrace {
    @TaskLocal public static var requestID: UUID?
    @TaskLocal public static var commandID: UInt64?

    private static let sequence = OSAllocatedUnfairLock(initialState: UInt64(0))
    private static let logger = Logger(subsystem: "dev.torlopov.atplayer.ios", category: "Playback")

    @discardableResult
    public static func event(_ message: String) -> UInt64 {
        sequence.withLock { next in
            next &+= 1
            let number = next
            let uptime = ProcessInfo.processInfo.systemUptime
            let request = requestID?.uuidString ?? "-"
            let command = commandID.map(String.init) ?? "-"
            logger.notice("ATPlayerTrace seq=\(number, privacy: .public) uptime=\(uptime, privacy: .public) cmd=\(command, privacy: .public) request=\(request, privacy: .public) \(message, privacy: .public)")
            return number
        }
    }
}

public extension PlaybackCommand {
    var traceName: String {
        switch self {
        case .play: "play"
        case .pause: "pause"
        case .toggle: "toggle"
        case .previous: "previous"
        case .next: "next"
        case .seek: "seek"
        }
    }
}
