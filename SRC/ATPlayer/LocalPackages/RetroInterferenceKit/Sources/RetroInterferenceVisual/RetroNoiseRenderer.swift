#if canImport(UIKit) && canImport(MetalKit)
import MetalKit
import QuartzCore
import UIKit

/// Renders only transparent grain. No input texture, screenshot, readback or audio dependency.
@MainActor
final class RetroNoiseRenderer: NSObject, MTKViewDelegate {
    enum SetupError: Error { case deviceUnavailable, shaderUnavailable }
    var onPresented: (() -> Void)?
    var onFailure: (() -> Void)?
    var onHostHidden: (() -> Void)?
    var hostIsVisible: (() -> Bool)?

    private struct Uniforms {
        var grain: SIMD4<Float>
        var dimensions: SIMD4<Float>
    }
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState
    private weak var view: MTKView?
    private var policy = RetroNoisePolicy(intensity: 0, isActive: false)
    private var inFlight = 0
    private var lifecycleEpoch: UInt64 = 0
    private var elapsedTime: TimeInterval = 0
    private var lastTimestamp: TimeInterval?
    private var needsStaticDraw = false
    private var staticDrawScheduled = false
    private var hasFailed = false

    init(device: any MTLDevice) throws {
        guard let queue = device.makeCommandQueue() else { throw SetupError.deviceUnavailable }
        let library: any MTLLibrary
        do { library = try device.makeDefaultLibrary(bundle: .module) }
        catch { throw SetupError.shaderUnavailable }
        guard let vertex = library.makeFunction(name: "retro_interference_vertex"),
              let fragment = library.makeFunction(name: "retro_noise_overlay_fragment") else {
            throw SetupError.shaderUnavailable
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "Retro audio noise overlay"
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        do { pipeline = try device.makeRenderPipelineState(descriptor: descriptor) }
        catch { throw SetupError.shaderUnavailable }
        self.queue = queue
        super.init()
    }

    func attach(to view: MTKView) {
        self.view = view
        view.device = queue.device
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .invalid
        view.sampleCount = 1
        view.framebufferOnly = true
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.isOpaque = false
        view.layer.isOpaque = false
        (view.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.backgroundColor = .clear
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        view.delegate = self
    }

    func configure(_ policy: RetroNoisePolicy) {
        guard !hasFailed else { return }
        let previous = self.policy
        self.policy = policy
        if previous.seed != policy.seed || previous.usesStaticNoise != policy.usesStaticNoise {
            elapsedTime = 0
            lastTimestamp = nil
        }
        guard let view else { return }
        view.preferredFramesPerSecond = policy.boundedFPS
        view.isPaused = !policy.shouldAnimate
        // Static accessibility pictures are drawn explicitly, only when content/size changes.
        view.enableSetNeedsDisplay = false
        if !policy.shouldRender {
            lastTimestamp = nil
            needsStaticDraw = false
            return
        }
        if policy.usesStaticNoise {
            if !previous.shouldRender || !previous.hasSamePicture(as: policy) { needsStaticDraw = true }
            if needsStaticDraw { scheduleStaticDraw() }
        } else if !previous.shouldRender {
            view.draw()
        }
    }

    func stop() {
        lifecycleEpoch &+= 1
        lastTimestamp = nil
        needsStaticDraw = false
        staticDrawScheduled = false
        policy = RetroNoisePolicy(intensity: 0, isActive: false)
        view?.isPaused = true
        view?.enableSetNeedsDisplay = false
        view?.delegate = nil
        view?.releaseDrawables()
        view = nil
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        guard policy.shouldRender, policy.usesStaticNoise else { return }
        needsStaticDraw = true
        scheduleStaticDraw()
    }

    func draw(in view: MTKView) {
        guard !hasFailed, policy.shouldRender else { return }
        guard view.window != nil, hostIsVisible?() ?? true else {
            onHostHidden?()
            return
        }
        guard inFlight < 2, view.drawableSize.width > 0, view.drawableSize.height > 0,
              let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable else { return }
        guard let command = queue.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            fail()
            return
        }
        let now = CACurrentMediaTime()
        if !policy.usesStaticNoise {
            elapsedTime += min(0.1, max(0, now - (lastTimestamp ?? now)))
        }
        lastTimestamp = now
        var uniforms = Uniforms(
            grain: SIMD4(Float(policy.renderIntensity), policy.usesStaticNoise ? 0 : Float(elapsedTime),
                         Float(policy.seed % 65_521) / 65_521, policy.usesStaticNoise ? 1 : 0),
            dimensions: SIMD4(Float(view.drawableSize.width), Float(view.drawableSize.height), 0, 0))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        command.present(drawable)
        needsStaticDraw = false
        inFlight += 1
        let epoch = lifecycleEpoch
        command.addCompletedHandler { [weak self] command in
            let succeeded = command.status == .completed
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.inFlight = max(0, self.inFlight - 1)
                guard self.lifecycleEpoch == epoch, self.policy.shouldRender, !self.hasFailed else { return }
                if !succeeded {
                    self.fail()
                    return
                }
                self.onPresented?()
                if self.needsStaticDraw { self.scheduleStaticDraw() }
            }
        }
        command.commit()
    }

    private func scheduleStaticDraw() {
        guard !staticDrawScheduled, policy.shouldRender, policy.usesStaticNoise else { return }
        staticDrawScheduled = true
        let epoch = lifecycleEpoch
        // Coalesce updates and allow UIView layout to finish before obtaining the first drawable.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.staticDrawScheduled = false
            guard self.lifecycleEpoch == epoch, self.needsStaticDraw,
                  self.policy.shouldRender, self.policy.usesStaticNoise, !self.hasFailed else { return }
            self.view?.draw()
        }
    }

    private func fail() {
        guard !hasFailed else { return }
        hasFailed = true
        view?.isPaused = true
        view?.enableSetNeedsDisplay = false
        onFailure?()
    }
}
#endif
