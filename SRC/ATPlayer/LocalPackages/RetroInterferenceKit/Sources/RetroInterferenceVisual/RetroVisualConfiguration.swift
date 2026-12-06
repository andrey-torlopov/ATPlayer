import Foundation

/// Values describe picture damage, independently of audio playback or frame delivery.
public struct RetroVisualParameters: Equatable, Sendable {
    /// Below this level the host shows its live content and releases snapshot rendering.
    public static let visibilityThreshold = 0.05
    public var intensity: Double
    public var seed: UInt64
    public var reduceMotion: Bool
    public var dimFlashingLights: Bool
    public var animationRate: Double

    public init(intensity: Double, seed: UInt64, reduceMotion: Bool = false,
                dimFlashingLights: Bool = false, animationRate: Double = 1) {
        self.intensity = intensity
        self.seed = seed
        self.reduceMotion = reduceMotion
        self.dimFlashingLights = dimFlashingLights
        self.animationRate = animationRate
    }

    func animationDelta(for elapsed: TimeInterval) -> TimeInterval {
        guard !usesStaticPicture, animationRate.isFinite else { return 0 }
        return elapsed * min(1, max(0, animationRate))
    }

    public var usesStaticPicture: Bool { reduceMotion || dimFlashingLights }
    public var effectiveIntensity: Double {
        guard !usesStaticPicture, intensity.isFinite else { return 0.03 }
        return min(1, max(0.03, intensity))
    }

    public var hasVisibleInterference: Bool { effectiveIntensity > Self.visibilityThreshold }
}

public struct RetroSnapshotConfiguration: Equatable, Sendable {
    public var isEnabled: Bool
    public var isActive: Bool
    public var preferredFPS: Int
    public var snapshotInterval: TimeInterval
    public var resolutionScale: Double
    public var maximumTextureDimension: Int
    public var parameters: RetroVisualParameters

    public init(isEnabled: Bool, isActive: Bool, preferredFPS: Int = 30,
                snapshotInterval: TimeInterval = 0.5, resolutionScale: Double = 0.5,
                maximumTextureDimension: Int = 2_048,
                parameters: RetroVisualParameters) {
        self.isEnabled = isEnabled
        self.isActive = isActive
        self.preferredFPS = preferredFPS
        self.snapshotInterval = snapshotInterval
        self.resolutionScale = resolutionScale
        self.maximumTextureDimension = maximumTextureDimension
        self.parameters = parameters
    }

    public var shouldRun: Bool { isEnabled && isActive && parameters.hasVisibleInterference }
    public var boundedFPS: Int { min(30, max(1, preferredFPS)) }
    public var boundedSnapshotInterval: TimeInterval {
        snapshotInterval.isFinite ? min(10, max(0.1, snapshotInterval)) : 0.5
    }
    public var boundedResolutionScale: Double {
        resolutionScale.isFinite ? min(1, max(0.25, resolutionScale)) : 0.5
    }
    public var boundedMaximumTextureDimension: Int {
        min(4_096, max(256, maximumTextureDimension))
    }
}

public enum RetroVisualFailure: String, Equatable, Sendable {
    case metalUnavailable
    case shaderUnavailable
    case incompleteSnapshot
    case unsupportedLayer
    case textureUnavailable
    case gpuFailure
}

public enum RetroVisualAvailability: Equatable, Sendable {
    case inactive
    case preparing
    case ready
    case unavailable(RetroVisualFailure)
}

/// The latest requested picture revision wins. A late capture cannot reopen an old layout.
public struct RetroFrameGate: Equatable, Sendable {
    public private(set) var generation: UInt64 = 0
    public private(set) var isActive = false
    public private(set) var acceptedTimestamp: TimeInterval?

    public init() {}

    @discardableResult
    public mutating func invalidate(isActive: Bool) -> UInt64 {
        generation &+= 1
        self.isActive = isActive
        acceptedTimestamp = nil
        return generation
    }

    /// Presentation requires a successfully accepted capture from this generation.
    public func canPresent(generation: UInt64) -> Bool {
        isActive && generation == self.generation && acceptedTimestamp != nil
    }

    public mutating func accept(generation: UInt64, timestamp: TimeInterval) -> Bool {
        guard isActive, generation == self.generation, timestamp.isFinite,
              timestamp >= 0,
              acceptedTimestamp.map({ timestamp >= $0 }) ?? true else { return false }
        acceptedTimestamp = timestamp
        return true
    }
}
