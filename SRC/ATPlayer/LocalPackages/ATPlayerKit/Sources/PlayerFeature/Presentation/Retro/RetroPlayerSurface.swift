import PlaybackDomain
import RetroInterferenceVisual
import SwiftUI

/// Wrap only the player surface; navigation destinations and modal presentations stay outside capture.
struct RetroPlayerSurface<Content: View>: View {
    @ObservedObject private var model: ATPlayerViewModel
    @ObservedObject private var retro: RetroEffectsController
    @ObservedObject private var playback: AudioPlaybackState
    @StateObject private var environment = AmbientEnvironmentState()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDimFlashingLights) private var dimFlashingLights
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var mounted = false
    private let isVisible: Bool
    private let content: Content

    init(viewModel: ATPlayerViewModel, isVisible: Bool, @ViewBuilder content: () -> Content) {
        model = viewModel
        retro = viewModel.retroEffects
        playback = viewModel.playbackState
        self.isVisible = isVisible
        self.content = content()
    }

    private var requiresCooling: Bool {
        switch environment.thermalState {
        case .nominal, .fair: return false
        case .serious, .critical: return true
        @unknown default: return true
        }
    }

    private var activity: RetroActivity {
        RetroActivity(isVisible: isVisible && mounted, isSceneActive: scenePhase == .active,
                      isPlaying: playback.isPlaying,
                      visualAllowed: !requiresCooling && !reduceMotion && !dimFlashingLights)
    }

    private var identity: FrameIdentity {
        FrameIdentity(track: model.selectedTrackID, title: model.nowPlayingTitle,
            preparing: model.preparingTrackTitle, error: model.importError,
            isPlaying: playback.isPlaying, isImporting: model.isImporting,
            isDark: colorScheme == .dark, language: locale.identifier, dynamicType: dynamicTypeSize)
    }

    private var snapshotConfiguration: RetroSnapshotConfiguration {
        RetroSnapshotConfiguration(
            isEnabled: retro.visualEnabled,
            isActive: activity.canUseMotion && !requiresCooling,
            preferredFPS: preferredFPS,
            snapshotInterval: 0.5,
            resolutionScale: 0.5,
            parameters: RetroVisualParameters(intensity: retro.visualIntensity, seed: retro.visualSeed,
                reduceMotion: reduceMotion, dimFlashingLights: dimFlashingLights,
                animationRate: retro.visualAnimationRate))
    }

    private var preferredFPS: Int {
        !playback.isPlaying || environment.isLowPowerModeEnabled || environment.thermalState != .nominal ? 15 : 30
    }

    private var noisePresentation: RetroNoisePolicy {
        let isActive = activity.canUseMotion && playback.isPlaying && !requiresCooling
            && model.radioSettings.isEffectActive && !playback.radioTemporarilyUnavailable
            && !snapshotConfiguration.shouldRun
        return RetroNoisePolicy(
            intensity: playback.radioNoiseAmount,
            isActive: isActive, preferredFPS: preferredFPS,
            reduceMotion: reduceMotion, dimFlashingLights: dimFlashingLights, seed: retro.visualSeed)
    }

    var body: some View {
        RetroSnapshotEffect(
            configuration: snapshotConfiguration,
            refreshID: retro.frameRevision,
            onInteraction: retro.interactionChanged,
            onAvailability: { availability in
                switch availability {
                case .unavailable: retro.setVisualUnavailable(true)
                case .ready: retro.setVisualUnavailable(false)
                case .inactive, .preparing: break
                }
            }
        ) { content.environment(\.radioDialNoise, noisePresentation) }
        .onAppear {
            mounted = true
            environment.refresh()
        }
        .onChange(of: activity, initial: true) { _, value in retro.setActivity(value) }
        .onChange(of: identity) { _, _ in retro.invalidateFrame() }
        .onChange(of: model.nowPlayingArtwork) { _, _ in retro.invalidateFrame() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { environment.refresh() }
        }
        .onDisappear {
            mounted = false
            retro.setActivity(RetroActivity())
        }
    }

    private struct FrameIdentity: Equatable {
        let track: UUID?
        let title: String
        let preparing: String?
        let error: String?
        let isPlaying: Bool
        let isImporting: Bool
        let isDark: Bool
        let language: String
        let dynamicType: DynamicTypeSize
    }
}

private struct RetroFeedbackKey: EnvironmentKey {
    static let defaultValue: @MainActor () -> Void = {}
}

extension EnvironmentValues {
    var retroWillPlayFeedback: @MainActor () -> Void {
        get { self[RetroFeedbackKey.self] }
        set { self[RetroFeedbackKey.self] = newValue }
    }
}

struct RetroAwareImpactFeedback: ViewModifier {
    @Environment(\.retroWillPlayFeedback) private var report
    let trigger: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: trigger) { _, _ in report() }
            .sensoryFeedback(.impact(weight: .light, intensity: 0.45), trigger: trigger)
    }
}

struct RetroAwareSelectionFeedback<Trigger: Equatable>: ViewModifier {
    @Environment(\.retroWillPlayFeedback) private var report
    let trigger: Trigger

    func body(content: Content) -> some View {
        content
            .onChange(of: trigger) { _, _ in report() }
            .sensoryFeedback(.selection, trigger: trigger)
    }
}
