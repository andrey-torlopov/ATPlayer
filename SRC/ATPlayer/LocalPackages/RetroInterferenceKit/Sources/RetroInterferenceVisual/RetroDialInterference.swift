#if canImport(UIKit) && canImport(MetalKit)
import SwiftUI

public extension View {
    /// Filter the live SwiftUI dial in one pass. The host supplies its visibility in the scroll view.
    func retroDialInterference(_ policy: RetroNoisePolicy, isVisible: Bool) -> some View {
        modifier(RetroDialInterference(policy: policy, isVisible: isVisible))
    }
}

private struct RetroDialInterference: ViewModifier {
    let policy: RetroNoisePolicy
    let isVisible: Bool
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        let animated = isVisible && policy.shouldAnimate
        // Match the half-resolution scanlines and 14-pixel peak shift of the screen roll.
        let pixelScale = max(0.5, displayScale * 0.5)
        let maxShift = policy.usesStaticNoise ? 0 : 14 * CGFloat(policy.dialIntensity) / pixelScale
        TimelineView(.animation(minimumInterval: 1 / Double(policy.boundedFPS), paused: !animated)) { frame in
            let time = animated ? frame.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4096) : 0
            let shader = ShaderLibrary.bundle(.module).retro_dial_interference(
                .float(policy.dialIntensity), .float(time), .float(Double(policy.seed % 65_521) / 65_521),
                .float(pixelScale), .float(maxShift))
            content.layerEffect(shader, maxSampleOffset: CGSize(width: maxShift, height: 0),
                                isEnabled: isVisible && policy.shouldRender)
        }
    }
}
#endif
