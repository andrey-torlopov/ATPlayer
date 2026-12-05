#if canImport(UIKit) && canImport(MetalKit)
import MetalKit
import QuartzCore
import SwiftUI
import UIKit

/// Adopt on a UIView whose CAMetalLayer is not included by drawHierarchy.
/// Return a cached, correctly oriented SDR image, starting asynchronous preparation as needed.
/// nil means preparing: the live UI remains visible and the next capture retries.
@MainActor
public protocol RetroSnapshotLayerProviding: AnyObject {
    func retroSnapshotImage() -> CGImage?
    func retroSnapshotDidStop()
}

public extension RetroSnapshotLayerProviding {
    func retroSnapshotDidStop() {}
}

/// The hosted source and Metal surface are siblings. A capture never contains the effect itself.
@MainActor
public struct RetroSnapshotEffect<Content: View>: UIViewControllerRepresentable {
    private let configuration: RetroSnapshotConfiguration
    private let refreshID: UInt64
    private let onInteraction: (Bool) -> Void
    private let onAvailability: (RetroVisualAvailability) -> Void
    private let content: Content

    public init(configuration: RetroSnapshotConfiguration, refreshID: UInt64 = 0,
                onInteraction: @escaping (Bool) -> Void = { _ in },
                onAvailability: @escaping (RetroVisualAvailability) -> Void = { _ in },
                @ViewBuilder content: () -> Content) {
        self.configuration = configuration
        self.refreshID = refreshID
        self.onInteraction = onInteraction
        self.onAvailability = onAvailability
        self.content = content()
    }

    public func makeUIViewController(context: Context) -> RetroSnapshotViewController {
        let controller = RetroSnapshotViewController()
        controller.update(content: AnyView(content.environment(\.self, context.environment)),
                          configuration: configuration, refreshID: refreshID,
                          onInteraction: onInteraction, onAvailability: onAvailability)
        return controller
    }

    public func updateUIViewController(_ controller: RetroSnapshotViewController, context: Context) {
        controller.update(content: AnyView(content.environment(\.self, context.environment)),
                          configuration: configuration, refreshID: refreshID,
                          onInteraction: onInteraction, onAvailability: onAvailability)
    }

    public static func dismantleUIViewController(_ controller: RetroSnapshotViewController,
                                                coordinator: ()) {
        controller.stop()
    }
}

@MainActor
public final class RetroSnapshotViewController: UIViewController {
    private let source = UIHostingController(rootView: AnyView(EmptyView()))
    private let surface = MTKView(frame: .zero)
    private var renderer: RetroMetalRenderer?
    private var texturePool: RetroSnapshotTexturePool?
    private var configuration = RetroSnapshotConfiguration(
        isEnabled: false, isActive: false, parameters: RetroVisualParameters(intensity: 0.03, seed: 0))
    private var refreshID: UInt64 = 0
    private var onInteraction: (Bool) -> Void = { _ in }
    private var onAvailability: (RetroVisualAvailability) -> Void = { _ in }
    private var availability: RetroVisualAvailability = .inactive
    private var gate = RetroFrameGate()
    private var captureTimer: Timer?
    private var captureScheduled = false
    private var isCapturing = false
    private var touchesActive = false
    private var touchRecognizer: RetroInteractionRecognizer?
    private var layoutSize: CGSize = .zero
    private var imageRenderer: UIGraphicsImageRenderer?
    private var imageRendererScale: CGFloat = 0
    private var isVisible = false
    private var metalSetupFailure: RetroVisualFailure?
    private let snapshotProviders = NSHashTable<UIView>.weakObjects()

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        addChild(source)
        source.view.backgroundColor = .clear
        source.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(source.view)
        source.didMove(toParent: self)
        surface.translatesAutoresizingMaskIntoConstraints = false
        surface.isHidden = true
        surface.alpha = 0
        surface.isUserInteractionEnabled = false
        surface.accessibilityElementsHidden = true
        view.addSubview(surface)
        NSLayoutConstraint.activate([
            source.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            source.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            source.view.topAnchor.constraint(equalTo: view.topAnchor),
            source.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            surface.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            surface.topAnchor.constraint(equalTo: view.topAnchor),
            surface.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        let recognizer = RetroInteractionRecognizer { [weak self] active in
            self?.interactionChanged(active)
        }
        source.view.addGestureRecognizer(recognizer)
        touchRecognizer = recognizer
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isVisible = true
        metalSetupFailure = nil
        refreshActivity(invalidate: true)
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isVisible = false
        refreshActivity(invalidate: true)
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = source.view.bounds.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
        if layoutSize != size {
            layoutSize = size
            imageRenderer = nil
            invalidatePicture()
        }
        let scale = captureScale
        surface.autoResizeDrawable = false
        let newSize = CGSize(width: max(1, ceil(size.width * scale)),
                             height: max(1, ceil(size.height * scale)))
        if surface.drawableSize != newSize { surface.drawableSize = newSize }
    }

    fileprivate func update(content: AnyView, configuration: RetroSnapshotConfiguration,
                            refreshID: UInt64, onInteraction: @escaping (Bool) -> Void,
                            onAvailability: @escaping (RetroVisualAvailability) -> Void) {
        let previous = self.configuration
        let refreshChanged = self.refreshID != refreshID
        self.configuration = configuration
        self.refreshID = refreshID
        self.onInteraction = onInteraction
        self.onAvailability = onAvailability
        source.rootView = content
        guard isViewLoaded else { return }
        if (!previous.isEnabled && configuration.isEnabled) ||
            (!previous.shouldRun && configuration.shouldRun) {
            metalSetupFailure = nil
        }
        if previous.resolutionScale != configuration.resolutionScale ||
            previous.maximumTextureDimension != configuration.maximumTextureDimension {
            imageRenderer = nil
            view.setNeedsLayout()
        }
        if previous.boundedSnapshotInterval != configuration.boundedSnapshotInterval {
            captureTimer?.invalidate()
            captureTimer = nil
        }
        refreshActivity(invalidate: refreshChanged || previous.shouldRun != configuration.shouldRun)
    }

    public func stop() {
        isVisible = false
        captureTimer?.invalidate()
        captureTimer = nil
        captureScheduled = false
        gate.invalidate(isActive: false)
        renderer?.stop()
        renderer = nil
        texturePool?.removeAll()
        texturePool = nil
        imageRenderer = nil
        stopSnapshotProviders()
        if isViewLoaded {
            surface.isHidden = true
            surface.alpha = 0
        }
        if touchesActive {
            touchesActive = false
            onInteraction(false)
        }
        publish(.inactive)
    }

    private var shouldRun: Bool { configuration.shouldRun && isVisible && viewIfLoaded?.window != nil }

    private func refreshActivity(invalidate: Bool) {
        guard isViewLoaded else { return }
        guard shouldRun else {
            captureTimer?.invalidate()
            captureTimer = nil
            gate.invalidate(isActive: false)
            renderer?.stop()
            renderer = nil
            texturePool?.removeAll()
            texturePool = nil
            imageRenderer = nil
            stopSnapshotProviders()
            surface.alpha = 0
            surface.isHidden = true
            if touchesActive {
                touchesActive = false
                onInteraction(false)
            }
            publish(.inactive)
            return
        }
        if let metalSetupFailure {
            surface.alpha = 0
            publish(.unavailable(metalSetupFailure))
            return
        }
        if renderer == nil { prepareMetal() }
        guard let renderer else { return }
        surface.isHidden = false
        renderer.configure(parameters: configuration.parameters, isActive: true,
                           preferredFPS: configuration.boundedFPS)
        if !gate.isActive || invalidate { invalidatePicture() }
        if captureTimer == nil {
            let timer = Timer(timeInterval: configuration.boundedSnapshotInterval, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in self?.capturePicture() }
            }
            RunLoop.main.add(timer, forMode: .common)
            captureTimer = timer
        }
    }

    private func prepareMetal() {
        if let metalSetupFailure { publish(.unavailable(metalSetupFailure)); return }
        guard let device = MTLCreateSystemDefaultDevice() else {
            metalSetupFailure = .metalUnavailable
            publish(.unavailable(.metalUnavailable))
            return
        }
        do {
            let renderer = try RetroMetalRenderer(device: device)
            renderer.attach(to: surface)
            renderer.onPresented = { [weak self] generation in
                guard let self, self.shouldRun, self.gate.canPresent(generation: generation),
                      !self.touchesActive, !self.hasActiveScroll(in: self.source.view) else { return }
                self.surface.alpha = 1
                self.publish(.ready)
            }
            renderer.onFailure = { [weak self] reason in
                guard let self else { return }
                self.surface.alpha = 0
                self.captureTimer?.invalidate()
                self.captureTimer = nil
                self.metalSetupFailure = reason
                self.publish(.unavailable(reason))
            }
            self.renderer = renderer
            texturePool = RetroSnapshotTexturePool(device: device)
        } catch {
            metalSetupFailure = .shaderUnavailable
            publish(.unavailable(.shaderUnavailable))
        }
    }

    private func invalidatePicture() {
        guard isViewLoaded else { return }
        let generation = gate.invalidate(isActive: shouldRun)
        renderer?.invalidateFrames(before: generation)
        surface.alpha = 0
        if shouldRun { publish(.preparing); scheduleCapture() }
    }

    /// A failed or pending capture revokes the old GPU frame as well as hiding the view.
    /// Retry remains owned by the periodic timer or a later host invalidation.
    private func hideAfterCapture(_ availability: RetroVisualAvailability) {
        let generation = gate.invalidate(isActive: shouldRun)
        renderer?.invalidateFrames(before: generation)
        surface.alpha = 0
        publish(availability)
    }

    private func scheduleCapture() {
        guard !captureScheduled else { return }
        captureScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.captureScheduled = false
            self.capturePicture()
        }
    }

    private func interactionChanged(_ active: Bool) {
        guard touchesActive != active else { return }
        touchesActive = active
        onInteraction(active)
        if active {
            surface.alpha = 0
            let generation = gate.invalidate(isActive: shouldRun)
            renderer?.invalidateFrames(before: generation)
        } else {
            invalidatePicture()
        }
    }

    private var captureScale: CGFloat {
        let screenScale = view.window?.screen.scale ?? traitCollection.displayScale
        let preferred = screenScale * CGFloat(configuration.boundedResolutionScale)
        let largestSide = max(max(layoutSize.width, layoutSize.height), 1)
        return min(preferred, CGFloat(configuration.boundedMaximumTextureDimension) / largestSide)
    }

    private func capturePicture() {
        guard shouldRun, !isCapturing, !touchesActive,
              let renderer, let texturePool, metalSetupFailure == nil else { return }
        if hasActiveScroll(in: source.view) {
            hideAfterCapture(.preparing)
            return
        }
        guard layoutSize.width > 0, layoutSize.height > 0 else { return }
        source.view.layoutIfNeeded()
        guard source.view.bounds.size == layoutSize else {
            hideAfterCapture(.preparing)
            view.setNeedsLayout()
            return
        }
        let generation = gate.generation
        let timestamp = CACurrentMediaTime()
        isCapturing = true
        defer { isCapturing = false }

        let layers = visibleMetalViews(in: source.view)
        var replacements: [(view: UIView, image: UIImageView, wasHidden: Bool)] = []
        for metalView in layers {
            guard let provider = metalView as? any RetroSnapshotLayerProviding else {
                hideAfterCapture(.unavailable(.unsupportedLayer))
                return
            }
            snapshotProviders.add(metalView)
            guard let image = provider.retroSnapshotImage() else {
                hideAfterCapture(.preparing)
                return
            }
            let replacement = UIImageView(image: UIImage(cgImage: image))
            replacement.isUserInteractionEnabled = false
            replacement.isAccessibilityElement = false
            replacement.contentMode = .scaleToFill
            replacement.bounds = metalView.bounds
            replacement.center = metalView.center
            replacement.transform = metalView.transform
            replacement.alpha = metalView.alpha
            replacement.clipsToBounds = metalView.clipsToBounds
            replacement.layer.cornerRadius = metalView.layer.cornerRadius
            replacements.append((metalView, replacement, metalView.isHidden))
        }
        for entry in replacements {
            entry.view.superview?.insertSubview(entry.image, aboveSubview: entry.view)
            entry.view.isHidden = true
        }
        defer {
            for entry in replacements {
                entry.view.isHidden = entry.wasHidden
                entry.image.removeFromSuperview()
            }
        }
        let scale = captureScale
        if imageRenderer == nil || imageRendererScale != scale {
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.preferredRange = .standard
            format.opaque = false
            imageRenderer = UIGraphicsImageRenderer(size: layoutSize, format: format)
            imageRendererScale = scale
        }
        guard let imageRenderer else { return }
        var complete = false
        let image = imageRenderer.image { _ in
            complete = source.view.drawHierarchy(in: source.view.bounds, afterScreenUpdates: true)
        }
        guard complete, let cgImage = image.cgImage else {
            hideAfterCapture(.unavailable(.incompleteSnapshot))
            return
        }
        guard let texture = texturePool.upload(cgImage, renderer: renderer) else {
            hideAfterCapture(.unavailable(.textureUnavailable))
            return
        }
        guard gate.accept(generation: generation, timestamp: timestamp) else { return }
        if !renderer.setFrame(RetroVisualFrame(texture: texture, timestamp: timestamp, generation: generation)) {
            hideAfterCapture(.unavailable(.textureUnavailable))
        }
    }

    private func stopSnapshotProviders() {
        for view in snapshotProviders.allObjects {
            (view as? any RetroSnapshotLayerProviding)?.retroSnapshotDidStop()
        }
        snapshotProviders.removeAllObjects()
    }

    private func visibleMetalViews(in root: UIView) -> [UIView] {
        guard !root.isHidden, root.alpha > 0.01, !root.layer.isHidden, root.layer.opacity > 0.01 else { return [] }
        let rectangle = root.convert(root.bounds, to: source.view)
        guard rectangle.intersects(source.view.bounds) else { return [] }
        if root.layer is CAMetalLayer { return [root] }
        return root.subviews.flatMap { visibleMetalViews(in: $0) }
    }

    private func hasActiveScroll(in root: UIView) -> Bool {
        if let scroll = root as? UIScrollView, scroll.isTracking || scroll.isDragging || scroll.isDecelerating {
            return true
        }
        return root.subviews.contains { hasActiveScroll(in: $0) }
    }

    private func publish(_ value: RetroVisualAvailability) {
        guard value != availability else { return }
        availability = value
        // Avoid publishing ObservableObject changes inside SwiftUI's representable update.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.availability == value else { return }
            self.onAvailability(value)
        }
    }
}

/// Observes touches without cancelling or delaying any recognizer of the actual player.
@MainActor
private final class RetroInteractionRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    private var activeTouches: Set<UITouch> = []
    private let changed: (Bool) -> Void

    init(changed: @escaping (Bool) -> Void) {
        self.changed = changed
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        delegate = self
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        let wasEmpty = activeTouches.isEmpty
        activeTouches.formUnion(touches)
        state = wasEmpty ? .began : .changed
        if wasEmpty { changed(true) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { state = .changed }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finish(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finish(touches) }

    override func reset() {
        super.reset()
        if !activeTouches.isEmpty {
            activeTouches.removeAll()
            changed(false)
        }
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }

    private func finish(_ touches: Set<UITouch>) {
        activeTouches.subtract(touches)
        if activeTouches.isEmpty {
            state = .ended
            changed(false)
        }
    }
}
#endif
