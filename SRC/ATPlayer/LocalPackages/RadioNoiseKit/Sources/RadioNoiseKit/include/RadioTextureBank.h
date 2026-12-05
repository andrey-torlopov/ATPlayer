#ifndef RADIO_TEXTURE_BANK_H
#define RADIO_TEXTURE_BANK_H
#include "RadioSamplePlayer.h"
#include <stdbool.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

enum { RadioTextureSourceCount = 6, RadioTextureRandomSelection = 6 };
typedef struct RadioTextureBank RadioTextureBank;
typedef struct {
    float sample;
    float rms;
    uint32_t sourceIndex;
} RadioTextureFrame;
typedef struct {
    uint32_t version;
    uint32_t availableMask;
    uint32_t selection;
    uint32_t current;
    uint32_t previous;
    uint32_t bag[RadioTextureSourceCount];
    uint32_t bagCount;
    uint32_t bagIndex;
    uint64_t randomState;
    bool pendingSelection;
    double fadeDuration;
    double fadeProgress;
    RadioSamplePlaybackState samples[RadioTextureSourceCount];
} RadioTextureBankState;

/// Allocation, sample installation and destruction are stopped-host only.
RadioTextureBank *RadioTextureBankCreate(double sampleRate, uint64_t seed);
void RadioTextureBankDestroy(RadioTextureBank *bank);
bool RadioTextureBankSetSample(RadioTextureBank *bank, uint32_t index, const float *pcm, uint64_t frames);
uint32_t RadioTextureBankAvailableMask(const RadioTextureBank *bank);
/// Render-owner (or stopped-host) only. A missing selection keeps the previous source.
bool RadioTextureBankSelect(RadioTextureBank *bank, uint32_t selection);
/// No allocation, locks, I/O or callbacks. Do not call while playback is paused.
RadioTextureFrame RadioTextureBankNextFrame(RadioTextureBank *bank);
/// Render the current fading-out source without advancing the selection/bag.
RadioTextureFrame RadioTextureBankNextFrameHoldingSelection(RadioTextureBank *bank);
uint32_t RadioTextureBankCurrentSource(const RadioTextureBank *bank);
/// Stopped-host/render-owner only. Carries the shuffle and fractional playback positions across sample rates.
bool RadioTextureBankGetState(const RadioTextureBank *bank, RadioTextureBankState *state);
bool RadioTextureBankRestoreState(RadioTextureBank *bank, const RadioTextureBankState *state);
#ifdef __cplusplus
}
#endif
#endif
