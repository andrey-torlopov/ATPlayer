# RetroInterferenceKit

Independent retro visual effects for iOS hosts, with motion input for visual tap detection only. No target imports ATPlayer, its playback domain, its audio graph, or its persistence. The pure models also support macOS for deterministic verification. The visual target accepts host-provided textures; snapshot acquisition and video decoding belong to the host.

## Products

| Product | Responsibility |
| --- | --- |
| `RetroInterferenceCore` | Device-coordinate vectors, immutable motion samples, completed-impulse detection, seeded visual intensity state |
| `RetroInterferenceMotion` | A MainActor-owned Core Motion service for visual tap detection |
| `RetroInterferenceVisual` | Metal texture processing and UIKit/SwiftUI presentation; its input is independent of the frame producer |

Minimum platform declarations are iOS 18 and macOS 14. Hardware motion collection runs on iOS; `MotionStream.isAvailable` is false on other platforms. Pure Core algorithms and visual configuration remain usable without sensor hardware.

## Motion ownership and time

The host owns one `MotionStream`, checks `isAvailable`, and starts it using `start(onSample:onUnavailable:)`. Both callbacks are MainActor-isolated. Samples use monotonic system uptime seconds, as does `ProcessInfo.processInfo.systemUptime`; do not pass wall-clock dates to the algorithms. `stop()` invalidates the subscription generation and ignores already-queued callbacks. The manager owner also stops updates when released.

The stream requests 100 Hz by default. Delivered timestamps, rather than a presumed rate, determine all elapsed durations. Unavailable hardware and sensor errors are reported explicitly. The host should use weak captures if its lifetime owns the stream.

Deliver each immutable sample to the tap detector only while the full-screen visual effect needs it. Stop the stream at the visual cutoff or when the effect is inactive, hidden or backgrounded. Radio audio and the local grain overlay never request motion data. Pause policies belong to the host; a visible full-screen effect above the cutoff may still accept taps while playback is paused. A sample is invalid if its timestamp, gravity or acceleration is nonfinite, or gravity cannot be normalized.

## Tap detection and visual state

`TapDetector.process(_:)` returns true once at the release of a short user-acceleration impulse. It requires a quiet lead-in, a peak of at least 0.18 g, return below 0.09 g within 120 ms and a 300 ms cooldown. Missing samples, sustained motion and repeated samples cannot manufacture an accepted tap.

Call `suppress(until:)` throughout UI touch/drag gestures and for 200 ms following the host's own haptic feedback. Suppression cancels a partially detected impulse. A detected event conveys no force multiplier: strong impacts earn no larger improvement.

`VisualInterferenceState(seed:)` starts reproducibly in 0.60–1.00. Each `acceptTap()` subtracts 0.15 down to 0.03. `rollSpeed` expresses screen heights per second and reaches zero at the minimum. The snapshot host stops rendering at effective intensity 0.05 or below and shows live content, preventing a faint old snapshot from lingering over a scrolling interface. `settleAtMinimum()` completes an attempt if hardware becomes unavailable. `reset(seed:)` starts a new attempt explicitly. Transport, orientation, new frames and lifecycle events must not call reset.

These are initial calibration values. Tap classification is inherently imperfect and must be checked with real hardware, ordinary control interactions, haptic feedback, cases and external vibration. Core Motion is not a microphone-based tap recognizer.

## Visual integration

`RetroSnapshotEffect(configuration:refreshID:onInteraction:onAvailability:content:)` hosts a real SwiftUI source and its noninteractive Metal sibling. The wrapper carries the SwiftUI environment into the hosted source, snapshots only that source and invalidates obsolete layout generations. Set `RetroSnapshotConfiguration.isActive` from visibility and lifecycle policy; disabling the effect reveals the real view. Raise `refreshID` for a new track, a transport command, theme/locale or other externally known changes. Feed `onInteraction` into the host's tap-suppression policy. Observe typed availability instead of assuming every snapshot/Metal layer can be captured.

`RetroSnapshotConfiguration.shouldRun` also requires effective intensity above `RetroVisualParameters.visibilityThreshold` (0.05). At or below it, capture timers and renderer resources stop, and obsolete GPU completions cannot show the old picture again. The enabled preference and attempt intensity remain intact. Reduce Motion and Dim Flashing Lights map to the minimum and therefore show live content too. The host stops the motion stream at the cutoff; no radio motion consumer remains.

`RetroNoiseOverlay(intensity:isActive:preferredFPS:reduceMotion:dimFlashingLights:seed:)` adds transparent grain over live content without snapshots or input textures. Supply the actual audio interference envelope, normalized to 0–1. It has an exact zero, releases GPU resources while inactive or offscreen, preserves underlying controls and supports a limited static accessibility mode. Deactivate this local overlay before full-screen snapshot capture; it is not a snapshot layer provider.

ATPlayer applies it only inside the central time disc of V1, with a circular mask of radius `0.29 × side` inside the progress ring at radius `0.305 × side`. Render the time labels above the grain so they remain readable. The spectrum and progress ring are outside this layer, and V0 has no local grain overlay or added disc. The shader preserves the existing white/light-gray flecks and sparse darker flecks for light backgrounds; it never shifts the picture, scanlines or geometry. Hide it on pause, stop, bypass/zero maximum, radio unavailability or when the player is not active. Audio remains controlled by the existing manual background/maximum settings and selected/random source; the visual meter does not change audio behavior.

The texture-only integration uses `RetroMetalRenderer(device:)`, `attach(to:)`, `configure(parameters:isActive:preferredFPS:)` and `setFrame(_:)`. `RetroVisualFrame` carries a device-compatible 2D SDR BGRA8/RGBA8 unorm texture with encoded sRGB values, monotonic timestamp, layout generation and orientation. Conversion from HDR/YUV and media synchronization belong to the frame producer. Call `invalidateFrames(before:)` for obsolete layouts, and do not overwrite a texture unless `canReplaceTexture(_:)` returns true. `stop()` detaches the surface and releases frame ownership after GPU use.

For UI containing a Metal layer, its UIView can adopt `RetroSnapshotLayerProviding`. `retroSnapshotImage()` returns its cached offscreen image, or nil while preparing; the snapshot host keeps the live UI visible until complete. `retroSnapshotDidStop()` lets the provider stop auxiliary capture work. Neither path captures the effect's own output recursively.

## Verification

Code is prepared; a build and current runtime acceptance on simulator or hardware are not confirmed. Documentation and static inspection do not establish framebuffer or gesture correctness.

`RetroInterferenceCoreTests` covers malformed/out-of-order inputs, impulse recovery, tap lifecycle/suppression, reproducible visual starting intensity and minimum visual intensity. Tests use synthetic timestamps and do not sleep or access hardware. `RetroInterferenceVisualTests` covers independent visual configuration, the full-screen cutoff and local noise policy, including exact zero and limited static accessibility behavior.

Focused command when a build is authorized:

```sh
swift test --package-path SRC/ATPlayer/LocalPackages/RetroInterferenceKit
```

Core unit tests cannot establish actual sensor sensitivity, framebuffer completeness, GPU performance, audio quality or physical-device interaction. Those remain integration checks in the host app.
