import CoreFoundation
import Foundation
import PlaybackDomain
import OSLog

@MainActor
struct RadioPreferences {
    static let effectIntensityKey = "atplayer.radio.effectIntensity"
    static let backgroundIntensityKey = "atplayer.radio.backgroundIntensity"
    static let noiseTypeKey = "atplayer.retro.v1.noiseTypeID"
    private static let removedFrequencySearchKey = "atplayer.retro.v1.frequencySearchEnabled"
    static let visualInterferenceKey = "atplayer.retro.v1.visualInterferenceEnabled"
    static let legacyTransitionIntensityKey = "atplayer.radio.transitionIntensity"
    static let legacyProfileIDKey = "atplayer.radio.profileID"

    private static let logger = Logger(subsystem: "ATPlayer", category: "RadioPreferences")
    let defaults: UserDefaults

    func load() -> RadioSettings {
        defaults.removeObject(forKey: Self.removedFrequencySearchKey)
        let savedType = defaults.string(forKey: Self.noiseTypeKey)
        let noiseType = savedType.flatMap(RadioNoiseType.init(rawValue:))
        if savedType != nil && noiseType == nil {
            Self.logger.notice("Unsupported saved radio source; restoring the Classic source.")
        }
        return RadioSettings(
            effectIntensity: readLevel(forKey: Self.effectIntensityKey),
            backgroundIntensity: defaults.object(forKey: Self.backgroundIntensityKey) == nil
                ? nil : readLevel(forKey: Self.backgroundIntensityKey),
            noiseType: noiseType ?? .classic
        )
    }

    func save(_ settings: RadioSettings) {
        defaults.set(settings.noiseType.rawValue, forKey: Self.noiseTypeKey)
        defaults.removeObject(forKey: Self.removedFrequencySearchKey)
        defaults.set(settings.effectIntensity, forKey: Self.effectIntensityKey)
        defaults.set(settings.backgroundIntensity, forKey: Self.backgroundIntensityKey)
        defaults.removeObject(forKey: Self.legacyTransitionIntensityKey)
        defaults.removeObject(forKey: Self.legacyProfileIDKey)
    }

    var visualInterferenceEnabled: Bool { readFlag(forKey: Self.visualInterferenceKey) }

    func saveVisualInterferenceEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.visualInterferenceKey)
    }

    private func readFlag(forKey key: String) -> Bool {
        guard let number = defaults.object(forKey: key) as? NSNumber,
              CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
        return number.boolValue
    }

    private func readLevel(forKey key: String) -> Int {
        // integer(forKey:) accepts strings and booleans. Those are not valid saved levels.
        guard let number = defaults.object(forKey: key) as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return 0 }
        let value = number.doubleValue
        guard value.isFinite, value.rounded(.towardZero) == value else { return 0 }
        if value <= 0 { return 0 }
        if value >= 10 { return 10 }
        return Int(value)
    }
}
