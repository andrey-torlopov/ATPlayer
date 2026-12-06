public struct VisualInterferenceState: Equatable, Sendable {
    public static let minimumIntensity = 0.03

    public private(set) var seed: UInt64
    public private(set) var intensity: Double
    public private(set) var animationRate = 1.0

    public init(seed: UInt64) {
        var random = RetroRandomGenerator(seed: seed)
        self.seed = seed
        intensity = 0.60 + 0.40 * random.unitDouble()
    }

    public var isMinimal: Bool { intensity == Self.minimumIntensity }

    /// Screen heights per second; frame rate is a separate rendering decision.
    public var rollSpeed: Double {
        animationRate * 1.5 * (intensity - Self.minimumIntensity) / (1 - Self.minimumIntensity)
    }

    public mutating func reset(seed: UInt64) { self = Self(seed: seed) }

    public mutating func acceptTap() {
        if animationRate == 1 {
            animationRate = 0.5
        } else {
            settleAtMinimum()
        }
    }

    /// Sensor failure completes the attempt instead of trapping the UI in heavy distortion.
    public mutating func settleAtMinimum() {
        intensity = Self.minimumIntensity
        animationRate = 0
    }
}
