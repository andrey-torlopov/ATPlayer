import RetroInterferenceVisual
import SwiftUI

private struct RadioDialNoiseKey: EnvironmentKey {
    static let defaultValue = RetroNoisePolicy(intensity: 0, isActive: false)
}

extension EnvironmentValues {
    var radioDialNoise: RetroNoisePolicy {
        get { self[RadioDialNoiseKey.self] }
        set { self[RadioDialNoiseKey.self] = newValue }
    }
}
