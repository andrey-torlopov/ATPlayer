#include "RadioTextureBank.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <new>

namespace {
constexpr double pi = 3.14159265358979323846;
constexpr uint32_t count = RadioTextureSourceCount;
struct Random {
    uint64_t state;
    uint64_t next() {
        uint64_t z = (state += 0x9e3779b97f4a7c15ULL);
        z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
        return z ^ (z >> 31);
    }
};
}
struct RadioTextureBank {
    double rate;
    Random random;
    std::array<RadioSamplePlayer *, count> samples{};
    std::array<uint32_t, count> bag{};
    uint32_t mask = 0, selection = 0, current = 0, previous = 0;
    uint32_t bagCount = 0, bagIndex = 0;
    uint64_t fadeLength = 0, fadePosition = 0;
    bool pendingSelection = false;

    RadioTextureBank(double sampleRate, uint64_t seed) : rate(sampleRate), random{seed} {}
    ~RadioTextureBank() { for (auto *sample : samples) RadioSampleDestroy(sample); }
    bool available(uint32_t index) const { return index < count && (mask & (1u << index)); }
    uint32_t first() const {
        for (uint32_t index = 0; index < count; ++index) if (available(index)) return index;
        return 0;
    }
    void shuffle(uint32_t last) {
        bagCount = bagIndex = 0;
        for (uint32_t index = 0; index < count; ++index) if (available(index)) bag[bagCount++] = index;
        for (uint32_t i = bagCount; i > 1; --i) std::swap(bag[i - 1], bag[random.next() % i]);
        if (bagCount > 1 && bag[0] == last) std::swap(bag[0], bag[1 + random.next() % (bagCount - 1)]);
    }
    uint32_t take() {
        if (bagIndex >= bagCount) shuffle(current);
        return bagCount ? bag[bagIndex++] : current;
    }
    uint64_t transitionLength() const {
        return std::max<uint64_t>(1, std::min<uint64_t>(uint64_t(rate * 0.2),
                                                     RadioSampleFrameCount(samples[current]) / 8));
    }
    void switchTo(uint32_t next) {
        if (next == current || !available(next)) return;
        previous = current;
        fadeLength = transitionLength();
        fadePosition = 0;
        current = next;
        // A whole long passage follows every selection; no short-grain shuffling.
        RadioSampleReset(samples[current], random.next());
    }
    RadioTextureFrame next(bool allowsSelection = true) {
        if (!mask) return {0, 0, 0};
        if (!available(current)) current = first();
        if (allowsSelection && fadeLength == 0) {
            if (pendingSelection) {
                pendingSelection = false;
                if (selection == RadioTextureRandomSelection) {
                    shuffle(count); // All available sources, including the current one, enter the new cycle.
                    switchTo(take());
                } else switchTo(selection);
            } else if (selection == RadioTextureRandomSelection
                       && RadioSampleFramesUntilEnd(samples[current]) <= transitionLength()) {
                switchTo(take());
            }
        }
        const float incoming = RadioSampleNextFrame(samples[current]);
        const float incomingRMS = RadioSampleRMS(samples[current]);
        if (!fadeLength) return {incoming, incomingRMS, current};
        const float outgoing = RadioSampleNextFrame(samples[previous]);
        const float outgoingRMS = RadioSampleRMS(samples[previous]);
        const float weight = fadeLength == 1 ? 1
            : float(0.5 - 0.5 * std::cos(pi * double(fadePosition) / double(fadeLength - 1)));
        // Crossfade equally calibrated sources. Only fades use this common scale;
        // an unchanged Classic path keeps the exact old PCM / RMS calculation.
        const float a = std::clamp(outgoing / std::max(0.0001f, outgoingRMS), -32.0f, 32.0f);
        const float b = std::clamp(incoming / std::max(0.0001f, incomingRMS), -32.0f, 32.0f);
        const float output = 0.03f * ((1 - weight) * a + weight * b);
        if (++fadePosition >= fadeLength) { fadeLength = fadePosition = 0; }
        return {output, 0.03f, current};
    }
};
RadioTextureBank *RadioTextureBankCreate(double rate, uint64_t seed) {
    if (!std::isfinite(rate) || rate < 8000 || rate > 384000) return nullptr;
    return new (std::nothrow) RadioTextureBank(rate, seed);
}
void RadioTextureBankDestroy(RadioTextureBank *bank) { delete bank; }
bool RadioTextureBankSetSample(RadioTextureBank *bank, uint32_t index, const float *pcm, uint64_t frames) {
    if (!bank || index >= count) return false;
    auto *sample = RadioSampleCreate(bank->rate, pcm, frames, bank->random.state ^ (0x94d049bb133111ebULL * (index + 1)));
    if (!sample || RadioSampleRMS(sample) <= 0) { RadioSampleDestroy(sample); return false; }
    RadioSampleDestroy(bank->samples[index]);
    bank->samples[index] = sample;
    bank->mask |= 1u << index;
    if (!bank->available(bank->current)) bank->current = bank->first();
    return true;
}
uint32_t RadioTextureBankAvailableMask(const RadioTextureBank *bank) { return bank ? bank->mask : 0; }
bool RadioTextureBankSelect(RadioTextureBank *bank, uint32_t selection) {
    if (!bank || !bank->mask || (selection != RadioTextureRandomSelection && !bank->available(selection))) return false;
    if (selection == bank->selection) return true;
    bank->selection = selection;
    bank->pendingSelection = true;
    return true;
}
RadioTextureFrame RadioTextureBankNextFrame(RadioTextureBank *bank) {
    return bank ? bank->next() : RadioTextureFrame{0, 0, 0};
}
RadioTextureFrame RadioTextureBankNextFrameHoldingSelection(RadioTextureBank *bank) {
    return bank ? bank->next(false) : RadioTextureFrame{0, 0, 0};
}
uint32_t RadioTextureBankCurrentSource(const RadioTextureBank *bank) { return bank ? bank->current : 0; }
bool RadioTextureBankGetState(const RadioTextureBank *bank, RadioTextureBankState *state) {
    if (!bank || !state || !bank->mask) return false;
    *state = {};
    state->version = 1; state->availableMask = bank->mask;
    state->selection = bank->selection; state->current = bank->current; state->previous = bank->previous;
    state->bagCount = bank->bagCount; state->bagIndex = bank->bagIndex;
    state->randomState = bank->random.state; state->pendingSelection = bank->pendingSelection;
    state->fadeDuration = double(bank->fadeLength) / bank->rate;
    state->fadeProgress = bank->fadeLength ? double(bank->fadePosition) / double(bank->fadeLength) : 0;
    for (uint32_t index = 0; index < count; ++index) {
        state->bag[index] = bank->bag[index];
        if (bank->available(index)) RadioSampleGetPlaybackState(bank->samples[index], &state->samples[index]);
    }
    return true;
}
bool RadioTextureBankRestoreState(RadioTextureBank *bank, const RadioTextureBankState *state) {
    if (!bank || !state || state->version != 1 || state->availableMask != bank->mask
        || !bank->available(state->current) || state->selection > RadioTextureRandomSelection
        || (state->selection != RadioTextureRandomSelection && !bank->available(state->selection))
        || state->bagCount > count || state->bagIndex > state->bagCount
        || !std::isfinite(state->fadeDuration) || state->fadeDuration < 0 || state->fadeDuration > 0.201
        || !std::isfinite(state->fadeProgress) || state->fadeProgress < 0 || state->fadeProgress >= 1
        || (state->fadeDuration > 0 && !bank->available(state->previous))) return false;
    uint32_t seen = 0;
    for (uint32_t index = 0; index < state->bagCount; ++index) {
        const uint32_t item = state->bag[index];
        if (!bank->available(item) || (seen & (1u << item))) return false;
        seen |= 1u << item;
    }
    for (uint32_t index = 0; index < count; ++index) {
        if (bank->available(index)) {
            const auto &s = state->samples[index];
            if (!std::isfinite(s.positionFraction) || s.positionFraction < 0 || s.positionFraction >= 1
                || !std::isfinite(s.incomingFraction) || s.incomingFraction < 0 || s.incomingFraction > 0.26) return false;
        }
    }
    bank->selection = state->selection; bank->current = state->current; bank->previous = state->previous;
    bank->bagCount = state->bagCount; bank->bagIndex = state->bagIndex;
    bank->random.state = state->randomState; bank->pendingSelection = state->pendingSelection;
    bank->fadeLength = uint64_t(std::llround(state->fadeDuration * bank->rate));
    bank->fadePosition = bank->fadeLength ? std::min(bank->fadeLength - 1,
        uint64_t(std::llround(state->fadeProgress * double(bank->fadeLength)))) : 0;
    for (uint32_t index = 0; index < count; ++index) {
        bank->bag[index] = state->bag[index];
        if (bank->available(index)) RadioSampleSetPlaybackState(bank->samples[index], &state->samples[index]);
    }
    return true;
}
