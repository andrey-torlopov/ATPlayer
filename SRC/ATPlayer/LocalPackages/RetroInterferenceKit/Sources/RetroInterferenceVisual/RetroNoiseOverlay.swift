#if canImport(UIKit) && canImport(MetalKit)
import MetalKit
import OSLog
import SwiftUI
import UIKit

/// Transparent grain driven by the host's actual audio interference level.
/// Keep isActive false while the host region is retained offscreen or covered by another effect.
/// This view never captures, replaces or displaces its underlying content.
@MainActor
public struct RetroNoiseOverlay: View {
    private let intensity: Double
    private let isActive: Bool
    private let preferredFPS: Int
    private let reduceMotion: Bool
    private let dimFlashingLights: Bool
    private let seed: UInt64
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityDimFlashingLights) private var systemDimFlashingLights
    @State private var isMounted = false
    @State private var hostFrame = CGRect.zero

    public init(intensity: Double, isActive: Bool, preferredFPS: Int = 30,
                reduceMotion: Bool = false, dimFlashingLights: Bool = false,
                seed: UInt64 = 0) {
        self.intensity = intensity
        self.isActive = isActive
        self.preferredFPS = preferredFPS
        self.reduceMotion = reduceMotion
        self.dimFlashingLights = dimFlashingLights
        self.seed = seed
    }

    public var body: some View {
        RetroNoiseSurface(policy: RetroNoisePolicy(
            intensity: intensity, isActive: isActive && isMounted && scenePhase == .active,
            preferredFPS: preferredFPS, reduceMotion: reduceMotion || systemReduceMotion,
            dimFlashingLights: dimFlashingLights || systemDimFlashingLights, seed: seed), hostFrame: hostFrame)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onGeometryChange(for: CGRect.self) { geometry in
                geometry.frame(in: .global)
            } action: { hostFrame = $0 }
            .onAppear { isMounted = true }
            .onDisappear { isMounted = false }
    }
}

@MainActor
private struct RetroNoiseSurface: UIViewRepresentable {
    let policy: RetroNoisePolicy
    // Position changes trigger updateUIView as a retained surface scrolls out of/back into view.
    let hostFrame: CGRect

    @MainActor
    final class Coordinator {
        private static let logger = Logger(subsystem: "RetroInterferenceKit", category: "NoiseOverlay")
        private var renderer: RetroNoiseRenderer?
        private var policy = RetroNoisePolicy(intensity: 0, isActive: false)
        private var failedForActivation = false
        private var lifecycleGeneration: UInt64 = 0

        func update(_ view: RetroNoiseDrawableView, policy: RetroNoisePolicy) {
            if !self.policy.shouldRender || !policy.shouldRender { failedForActivation = false }
            self.policy = policy
            refresh(view)
        }

        func refresh(_ view: RetroNoiseDrawableView) {
            guard policy.shouldRender, view.isHostVisible,
                  view.bounds.width > 0, view.bounds.height > 0 else {
                stop(view)
                return
            }
            guard !failedForActivation else { return }
            if renderer == nil {
                guard let device = MTLCreateSystemDefaultDevice() else {
                    fail(view)
                    return
                }
                do {
                    let renderer = try RetroNoiseRenderer(device: device)
                    lifecycleGeneration &+= 1
                    let generation = lifecycleGeneration
                    renderer.attach(to: view)
                    renderer.hostIsVisible = { [weak view] in view?.isHostVisible ?? false }
                    renderer.onHostHidden = { [weak self, weak view] in
                        guard let self, let view else { return }
                        self.stop(view)
                    }
                    renderer.onPresented = { [weak self, weak view] in
                        guard let self, let view, self.lifecycleGeneration == generation,
                              self.policy.shouldRender, view.isHostVisible else { return }
                        view.alpha = 1
                    }
                    renderer.onFailure = { [weak self, weak view] in
                        guard let self, let view, self.lifecycleGeneration == generation else { return }
                        self.fail(view)
                    }
                    self.renderer = renderer
                } catch {
                    fail(view)
                    return
                }
            }
            view.isHidden = false
            renderer?.configure(policy)
        }

        func stop(_ view: RetroNoiseDrawableView) {
            let hadResources = renderer != nil || view.device != nil || view.delegate != nil
            if hadResources {
                lifecycleGeneration &+= 1
                renderer?.stop()
                renderer = nil
                view.isPaused = true
                view.enableSetNeedsDisplay = false
                view.delegate = nil
                view.releaseDrawables()
                view.device = nil
            }
            if !view.isHidden { view.isHidden = true }
            if view.alpha != 0 { view.alpha = 0 }
        }

        private func fail(_ view: RetroNoiseDrawableView) {
            failedForActivation = true
            stop(view)
            Self.logger.error("Audio noise overlay unavailable; leaving the live content unchanged.")
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> RetroNoiseDrawableView {
        let view = RetroNoiseDrawableView(frame: .zero, device: nil)
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.autoResizeDrawable = false
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        view.isOpaque = false
        view.layer.isOpaque = false
        view.backgroundColor = .clear
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.isHidden = true
        view.alpha = 0
        view.clipsToBounds = true
        let coordinator = context.coordinator
        view.onHostChange = { [weak coordinator, weak view] in
            guard let coordinator, let view else { return }
            coordinator.refresh(view)
        }
        coordinator.update(view, policy: policy)
        return view
    }

    func updateUIView(_ view: RetroNoiseDrawableView, context: Context) {
        context.coordinator.update(view, policy: policy)
    }

    static func dismantleUIView(_ view: RetroNoiseDrawableView, coordinator: Coordinator) {
        view.onHostChange = nil
        coordinator.stop(view)
    }
}

@MainActor
private final class RetroNoiseDrawableView: MTKView {
    var onHostChange: (() -> Void)?

    var isHostVisible: Bool {
        guard let window, bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0 else { return false }
        var visibleRect = convert(bounds, to: window).intersection(window.bounds)
        // Own alpha/isHidden are controlled by readiness; only ancestors describe the host.
        var ancestor = superview
        while let current = ancestor {
            if current.isHidden || current.alpha <= 0.001 || current.layer.isHidden || current.layer.opacity <= 0.001 {
                return false
            }
            if current.clipsToBounds || current.layer.masksToBounds {
                visibleRect = visibleRect.intersection(current.convert(current.bounds, to: window))
            }
            if visibleRect.isNull || visibleRect.isEmpty { return false }
            ancestor = current.superview
        }
        return !visibleRect.isNull && !visibleRect.isEmpty
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateDrawableSize()
        onHostChange?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateDrawableSize()
        onHostChange?()
    }

    private func updateDrawableSize() {
        guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0 else { return }
        let displayScale = window?.screen.scale ?? traitCollection.displayScale
        let maximumSide = max(bounds.width, bounds.height)
        let scale = min(displayScale * 0.5, 2_048 / maximumSide)
        let size = CGSize(width: max(1, ceil(bounds.width * scale)),
                          height: max(1, ceil(bounds.height * scale)))
        if drawableSize != size { drawableSize = size }
    }
}
#endif
