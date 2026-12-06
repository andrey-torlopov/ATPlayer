import Foundation

/// Detects completed short acceleration impulses. Call suppress(until:) for UI touches/haptics.
public struct TapDetector: Sendable {
    private var lastTimestamp: TimeInterval?
    private var quietSince: TimeInterval?
    private var impulseSince: TimeInterval?
    private var impulseReachedThreshold = false
    private var cooldownUntil: TimeInterval = 0
    private var suppressedUntil: TimeInterval = 0
    private var isArmed = false

    public init() {}

    public mutating func reset() { self = TapDetector() }

    public mutating func suppress(until timestamp: TimeInterval) {
        guard timestamp.isFinite, timestamp >= 0 else { return }
        suppressedUntil = max(suppressedUntil, timestamp)
        discardImpulse()
    }

    /// True once on the release edge, never repeatedly while acceleration stays high.
    @discardableResult
    public mutating func process(_ sample: MotionSample) -> Bool {
        guard sample.isValid else { discardImpulse(); return false }
        if let previous = lastTimestamp {
            guard sample.timestamp > previous else { return false }
            if sample.timestamp - previous > 0.05 { discardImpulse() }
        }
        lastTimestamp = sample.timestamp
        guard sample.timestamp > suppressedUntil else { discardImpulse(); return false }

        let acceleration = sample.userAcceleration.magnitude
        if let start = impulseSince {
            if sample.timestamp - start > 0.12 {
                discardImpulse()
                return false
            }
            if acceleration >= 0.18 { impulseReachedThreshold = true }
            if acceleration < 0.09 {
                let accepted = impulseReachedThreshold
                impulseSince = nil
                impulseReachedThreshold = false
                isArmed = false
                quietSince = sample.timestamp
                // Allow a deliberate second knock while rejecting immediate mechanical rebound.
                if accepted { cooldownUntil = sample.timestamp + 0.18 }
                return accepted
            }
            return false
        }

        if acceleration < 0.09 {
            if quietSince == nil { quietSince = sample.timestamp }
            if let since = quietSince, sample.timestamp - since >= 0.10,
               sample.timestamp >= cooldownUntil { isArmed = true }
        } else {
            if isArmed, sample.timestamp >= cooldownUntil {
                impulseSince = sample.timestamp
                impulseReachedThreshold = acceleration >= 0.18
            } else { isArmed = false }
            quietSince = nil
        }
        return false
    }

    private mutating func discardImpulse() {
        impulseSince = nil
        impulseReachedThreshold = false
        quietSince = nil
        isArmed = false
    }
}
