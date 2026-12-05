import Foundation

/// Device coordinates, independent of screen rotation. Acceleration is expressed in g.
public struct MotionVector: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let z: Double

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = MotionVector(x: 0, y: 0, z: 0)
    public var isFinite: Bool { x.isFinite && y.isFinite && z.isFinite }
    public var magnitude: Double { sqrt(x * x + y * y + z * z) }

    public var normalized: MotionVector? {
        let length = magnitude
        guard isFinite, length.isFinite, length > 0.000_001 else { return nil }
        return scaled(by: 1 / length)
    }

    public func angleDegrees(to other: MotionVector) -> Double? {
        guard let a = normalized, let b = other.normalized else { return nil }
        return acos(min(1, max(-1, a.dot(b)))) * 180 / .pi
    }

    func dot(_ other: MotionVector) -> Double { x * other.x + y * other.y + z * other.z }

    func cross(_ other: MotionVector) -> MotionVector {
        MotionVector(x: y * other.z - z * other.y,
                     y: z * other.x - x * other.z,
                     z: x * other.y - y * other.x)
    }

    func scaled(by factor: Double) -> MotionVector {
        MotionVector(x: x * factor, y: y * factor, z: z * factor)
    }

    func adding(_ other: MotionVector) -> MotionVector {
        MotionVector(x: x + other.x, y: y + other.y, z: z + other.z)
    }
}

/// timestamp uses monotonic system uptime seconds, not wall-clock dates.
public struct MotionSample: Equatable, Sendable {
    public let timestamp: TimeInterval
    public let gravity: MotionVector
    public let userAcceleration: MotionVector

    public init(timestamp: TimeInterval, gravity: MotionVector, userAcceleration: MotionVector) {
        self.timestamp = timestamp
        self.gravity = gravity
        self.userAcceleration = userAcceleration
    }

    public var isValid: Bool {
        timestamp.isFinite && timestamp >= 0 && gravity.normalized != nil
            && userAcceleration.isFinite && userAcceleration.magnitude.isFinite
    }
}
