import RetroInterferenceVisual
import SwiftUI

/// Radio feedback scoped to the visible player and rendered inside its central dial.
struct RadioDialNoisePresentation: Equatable {
    var intensity: Double = 0
    var isActive = false
    var preferredFPS = 30
    var reduceMotion = false
    var dimFlashingLights = false
    var seed: UInt64 = 0
}

private struct RadioDialNoiseKey: EnvironmentKey {
    static let defaultValue = RadioDialNoisePresentation()
}

extension EnvironmentValues {
    var radioDialNoise: RadioDialNoisePresentation {
        get { self[RadioDialNoiseKey.self] }
        set { self[RadioDialNoiseKey.self] = newValue }
    }
}

struct RadioDialNoise: View {
    @Environment(\.radioDialNoise) private var presentation

    var body: some View {
        RetroNoiseOverlay(intensity: presentation.intensity, isActive: presentation.isActive,
                          preferredFPS: presentation.preferredFPS,
                          reduceMotion: presentation.reduceMotion,
                          dimFlashingLights: presentation.dimFlashingLights,
                          seed: presentation.seed)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
