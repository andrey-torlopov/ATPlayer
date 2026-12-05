import PlaybackDomain

extension ATPlayerViewModel {
    func setRadioEffectIntensity(_ value: Int) {
        let level = max(0, min(10, value))
        let background = min(level, radioSettings.backgroundIntensity)
        updateRadioSettings(RadioSettings(effectIntensity: level, backgroundIntensity: background,
            noiseType: radioSettings.noiseType))
    }

    func setRadioBackgroundIntensity(_ value: Int) {
        updateRadioSettings(RadioSettings(effectIntensity: radioSettings.effectIntensity,
            backgroundIntensity: value, noiseType: radioSettings.noiseType))
    }

    func setRadioNoiseType(_ type: RadioNoiseType) {
        guard !playbackState.radioUnavailableNoiseTypes.contains(type) else { return }
        if type == .random, RadioNoiseType.sources.allSatisfy({ playbackState.radioUnavailableNoiseTypes.contains($0) }) { return }
        updateRadioSettings(RadioSettings(effectIntensity: radioSettings.effectIntensity,
            backgroundIntensity: radioSettings.backgroundIntensity, noiseType: type))
    }

    private func updateRadioSettings(_ settings: RadioSettings) {
        guard radioSettings != settings else { return }
        radioSettings = settings
        radioPreferences.save(settings)
        playbackService.applyRadioSettings(settings)
    }
}
