import Foundation

/// Stable user-facing source identities. DSP slots are an internal bridge, not persisted values.
public enum RadioNoiseType: String, CaseIterable, Codable, Sendable {
    case classic = "classicReference12.v1"
    case reference07 = "radioReference07.v1"
    case reference08 = "radioReference08.v1"
    case reference09 = "radioReference09.v1"
    case reference10 = "radioReference10.v1"
    case reference11 = "radioReference11.v1"
    case random = "randomAll.v1"

    public var titleKey: String {
        switch self {
        case .classic: "Классический"
        case .reference07: "Ретро 07"
        case .reference08: "Ретро 08"
        case .reference09: "Звон 09"
        case .reference10: "Ретро 10"
        case .reference11: "Затухание 11"
        case .random: "Случайно"
        }
    }

    public var sourceIndex: Int {
        switch self {
        case .classic: 0
        case .reference07: 1
        case .reference08: 2
        case .reference09: 3
        case .reference10: 4
        case .reference11: 5
        case .random: 6
        }
    }

    public static let sources: [RadioNoiseType] = [.classic, .reference07, .reference08, .reference09, .reference10, .reference11]

    public init?(sourceIndex: Int) {
        guard Self.sources.indices.contains(sourceIndex) else { return nil }
        self = Self.sources[sourceIndex]
    }
}

/// Saved manual radio levels and noise source selection.
public struct RadioSettings: Equatable, Sendable, Codable {
    public let effectIntensity: Int
    public let backgroundIntensity: Int
    public let noiseType: RadioNoiseType

    public var isEffectActive: Bool { effectIntensity > 0 }
    public var isBypassed: Bool { !isEffectActive }

    public init(effectIntensity: Int = 0, backgroundIntensity: Int? = nil,
                noiseType: RadioNoiseType = .classic) {
        let effect = max(0, min(10, effectIntensity))
        let background = max(0, min(10, backgroundIntensity ?? effect))
        self.effectIntensity = max(effect, background)
        self.backgroundIntensity = background
        self.noiseType = noiseType
    }

    private enum CodingKeys: String, CodingKey {
        case effectIntensity, backgroundIntensity, noiseType
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // Unknown legacy keys never reactivate obsolete behavior.
        self.init(
            effectIntensity: (try? values.decode(Int.self, forKey: .effectIntensity)) ?? 0,
            backgroundIntensity: try? values.decode(Int.self, forKey: .backgroundIntensity),
            noiseType: (try? values.decode(RadioNoiseType.self, forKey: .noiseType)) ?? .classic
        )
    }
}

public enum RadioPhase: String, Equatable, Sendable {
    case bypassed
    case receiving
    case interference
}
