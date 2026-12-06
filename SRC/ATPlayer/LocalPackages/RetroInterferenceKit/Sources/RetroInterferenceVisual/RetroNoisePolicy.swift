import Foundation

/// Audio feedback has an exact zero; it does not inherit the full-screen effect's residual floor.
public struct RetroNoisePolicy: Equatable, Sendable {
    static let negligibleIntensity = 0.0001
    static let maximumStaticIntensity = 0.08

    let intensity: Double
    let isActive: Bool
    let preferredFPS: Int
    let reduceMotion: Bool
    let dimFlashingLights: Bool
    let seed: UInt64

    public init(intensity: Double, isActive: Bool, preferredFPS: Int = 30,
                reduceMotion: Bool = false, dimFlashingLights: Bool = false, seed: UInt64 = 0) {
        self.intensity = intensity
        self.isActive = isActive
        self.preferredFPS = preferredFPS
        self.reduceMotion = reduceMotion
        self.dimFlashingLights = dimFlashingLights
        self.seed = seed
    }

    var normalizedIntensity: Double {
        intensity.isFinite ? min(1, max(0, intensity)) : 0
    }

    var usesStaticNoise: Bool { reduceMotion || dimFlashingLights }
    var renderIntensity: Double {
        usesStaticNoise ? min(Self.maximumStaticIntensity, normalizedIntensity) : normalizedIntensity
    }
    var shouldRender: Bool { isActive && renderIntensity > Self.negligibleIntensity }
    var shouldAnimate: Bool { shouldRender && !usesStaticNoise }
    var boundedFPS: Int { min(30, max(1, preferredFPS)) }

    /// Lift quiet interference on the dial while retaining a continuous fade to silence.
    var dialIntensity: Double {
        let level = renderIntensity
        return usesStaticNoise ? level : level + 0.35 * level * (1 - level)
    }

    /// In a static accessibility mode, audio levels above the cap cannot trigger repeated draws.
    func hasSamePicture(as other: Self) -> Bool {
        renderIntensity == other.renderIntensity && seed == other.seed && usesStaticNoise == other.usesStaticNoise
    }
}
