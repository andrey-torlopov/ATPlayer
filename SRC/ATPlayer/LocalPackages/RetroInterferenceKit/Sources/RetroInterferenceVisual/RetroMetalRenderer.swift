#if canImport(UIKit) && canImport(MetalKit)
import CoreGraphics
import MetalKit
import QuartzCore
import UIKit

public enum RetroFrameOrientation: Int, Sendable {
    case upright, clockwise90, upsideDown, clockwise270
}

public enum RetroFrameColorSpace: Sendable {
    /// Encoded sRGB values in a non-sRGB-unorm texture; HDR/YUV conversion belongs to the provider.
    case sRGB
}

/// SDR texture supplied by a snapshot or by an independent video adapter.
/// The provider must not mutate it until the renderer releases it (see canReplaceTexture).
public struct RetroVisualFrame {
    public let texture: any MTLTexture
    public let timestamp: TimeInterval
    public let generation: UInt64
    public let orientation: RetroFrameOrientation
    public let colorSpace: RetroFrameColorSpace

    public init(texture: any MTLTexture, timestamp: TimeInterval, generation: UInt64,
                orientation: RetroFrameOrientation = .upright, colorSpace: RetroFrameColorSpace = .sRGB) {
        self.texture = texture
        self.timestamp = timestamp
        self.generation = generation
        self.orientation = orientation
        self.colorSpace = colorSpace
    }
}

/// Owns only a visual surface: it never changes the host's transport or audio session.
@MainActor
public final class RetroMetalRenderer: NSObject, MTKViewDelegate {
    public let device: any MTLDevice
    public var onPresented: ((UInt64) -> Void)?
    public var onFailure: ((RetroVisualFailure) -> Void)?

    private struct Uniforms {
        var damage: SIMD4<Float>
        var dimensions: SIMD4<Float>
    }
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState
    private weak var view: MTKView?
    private var frame: RetroVisualFrame?
    private var minimumGeneration: UInt64 = 0
    private var lifecycleEpoch: UInt64 = 0
    private var parameters = RetroVisualParameters(intensity: 0.03, seed: 0)
    private var isActive = false
    private var hasFailed = false
    private var inFlight = 0
    private var busyTextures: [ObjectIdentifier: Int] = [:]
    private var lastDrawTimestamp: TimeInterval?
    private var elapsedTime: TimeInterval = 0
    private var rollPhase: Double = 0
    private var displayedIntensity: Double = 0.03

    public init(device: any MTLDevice) throws {
        guard let queue = device.makeCommandQueue() else { throw InitializationError.metalUnavailable }
        let library: any MTLLibrary
        do { library = try device.makeDefaultLibrary(bundle: .module) }
        catch { throw InitializationError.shaderUnavailable }
        guard let vertex = library.makeFunction(name: "retro_interference_vertex"),
              let fragment = library.makeFunction(name: "retro_interference_fragment") else {
            throw InitializationError.shaderUnavailable
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "Retro interference"
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        do { pipeline = try device.makeRenderPipelineState(descriptor: descriptor) }
        catch { throw InitializationError.shaderUnavailable }
        self.device = device
        self.queue = queue
        super.init()
    }

    public enum InitializationError: Error {
        case metalUnavailable, shaderUnavailable
    }

    public func attach(to view: MTKView) {
        if let previous = self.view, previous !== view {
            lifecycleEpoch &+= 1
            previous.isPaused = true
            previous.enableSetNeedsDisplay = false
            previous.delegate = nil
        }
        self.view = view
        view.device = device
        view.colorPixelFormat = .bgra8Unorm
        (view.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.depthStencilPixelFormat = .invalid
        view.sampleCount = 1
        view.framebufferOnly = true
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        view.delegate = self
        refreshDrawingPolicy()
    }

    public func configure(parameters: RetroVisualParameters, isActive: Bool, preferredFPS: Int = 30) {
        let resetSession = self.parameters.seed != parameters.seed
        let staticChanged = self.parameters.usesStaticPicture != parameters.usesStaticPicture
        self.parameters = parameters
        if resetSession {
            rollPhase = 0
            elapsedTime = 0
            displayedIntensity = parameters.effectiveIntensity
        }
        if staticChanged || parameters.usesStaticPicture {
            displayedIntensity = parameters.effectiveIntensity
            rollPhase = 0
        }
        if self.isActive != isActive { lastDrawTimestamp = nil }
        self.isActive = isActive
        view?.preferredFramesPerSecond = min(30, max(1, preferredFPS))
        refreshDrawingPolicy()
        if let view, view.isPaused, isActive, frame != nil { view.draw() }
    }

    @discardableResult
    public func setFrame(_ frame: RetroVisualFrame) -> Bool {
        guard !hasFailed, frame.timestamp.isFinite, frame.timestamp >= 0,
              frame.generation >= minimumGeneration,
              frame.texture.device.registryID == device.registryID,
              frame.texture.width > 0, frame.texture.height > 0,
              frame.texture.textureType == .type2D, frame.texture.sampleCount == 1,
              [.bgra8Unorm, .rgba8Unorm].contains(frame.texture.pixelFormat)
        else { return false }
        if let previous = self.frame {
            guard frame.generation >= previous.generation,
                  frame.generation != previous.generation || frame.timestamp >= previous.timestamp else { return false }
        }
        self.frame = frame
        refreshDrawingPolicy()
        if let view, view.isPaused, isActive { view.draw() }
        return true
    }

    public func invalidateFrames(before generation: UInt64) {
        minimumGeneration = generation
        if let frame, frame.generation < generation { self.frame = nil }
        refreshDrawingPolicy()
    }

    /// Includes both the displayed frame and commands still executing on the GPU.
    public func canReplaceTexture(_ texture: any MTLTexture) -> Bool {
        let identity = ObjectIdentifier(texture)
        return (frame.map { ObjectIdentifier($0.texture) != identity } ?? true)
            && (busyTextures[identity] ?? 0) == 0
    }

    public func stop() {
        lifecycleEpoch &+= 1
        isActive = false
        lastDrawTimestamp = nil
        frame = nil
        view?.isPaused = true
        view?.enableSetNeedsDisplay = false
        view?.delegate = nil
        view?.releaseDrawables()
        view = nil
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        if view.isPaused, isActive, frame != nil { view.setNeedsDisplay() }
    }

    public func draw(in view: MTKView) {
        guard !hasFailed, isActive, inFlight < 2, view.window != nil,
              let frame, frame.generation >= minimumGeneration,
              view.drawableSize.width > 0, view.drawableSize.height > 0,
              let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable else { return }
        guard let command = queue.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
            fail(.gpuFailure)
            return
        }
        let now = CACurrentMediaTime()
        let delta = min(0.1, max(0, now - (lastDrawTimestamp ?? now)))
        lastDrawTimestamp = now
        let desired = parameters.effectiveIntensity
        if parameters.usesStaticPicture {
            displayedIntensity = 0.03
            rollPhase = 0
        } else {
            let alpha = 1 - exp(-delta / 0.15)
            displayedIntensity += alpha * (desired - displayedIntensity)
            if abs(displayedIntensity - desired) < 0.0001 { displayedIntensity = desired }
            let strength = max(0, min(1, (displayedIntensity - 0.03) / 0.97))
            let direction: Double = parameters.seed & 1 == 0 ? 1 : -1
            let animationDelta = parameters.animationDelta(for: delta)
            rollPhase = (rollPhase + direction * 1.5 * strength * animationDelta).truncatingRemainder(dividingBy: 1)
            elapsedTime += animationDelta
            if strength == 0 { rollPhase = 0 }
        }
        var uniforms = Uniforms(
            damage: SIMD4(Float(displayedIntensity), Float(rollPhase),
                          parameters.usesStaticPicture ? 0 : Float(elapsedTime),
                          Float(parameters.seed % 65_521) / 65_521),
            dimensions: SIMD4(Float(view.drawableSize.width), Float(view.drawableSize.height),
                              Float(frame.orientation.rawValue), parameters.usesStaticPicture ? 1 : 0))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(frame.texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        command.present(drawable)
        let identity = ObjectIdentifier(frame.texture)
        busyTextures[identity, default: 0] += 1
        inFlight += 1
        let epoch = lifecycleEpoch
        command.addCompletedHandler { [weak self, frame] completed in
            let succeeded = completed.status == .completed
            // Explicitly retain the supplied resource through completion, including after stop.
            withExtendedLifetime(frame) {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.inFlight = max(0, self.inFlight - 1)
                    let remaining = (self.busyTextures[identity] ?? 1) - 1
                    if remaining <= 0 { self.busyTextures.removeValue(forKey: identity) }
                    else { self.busyTextures[identity] = remaining }
                    guard self.lifecycleEpoch == epoch else { return }
                    if !succeeded { self.fail(.gpuFailure) }
                    else if !self.hasFailed, self.isActive, frame.generation >= self.minimumGeneration {
                        self.onPresented?(frame.generation)
                    }
                }
            }
        }
        command.commit()
    }

    private func refreshDrawingPolicy() {
        guard let view else { return }
        let canDraw = isActive && !hasFailed && frame != nil
        let animate = canDraw && !parameters.usesStaticPicture
        view.isPaused = !animate
        view.enableSetNeedsDisplay = canDraw && !animate
    }

    private func fail(_ reason: RetroVisualFailure) {
        guard !hasFailed else { return }
        hasFailed = true
        isActive = false
        frame = nil
        view?.isPaused = true
        view?.enableSetNeedsDisplay = false
        onFailure?(reason)
    }
}

/// Bounded CPU-upload resources. The renderer prevents reuse of an in-flight texture.
@MainActor
final class RetroSnapshotTexturePool {
    private let device: any MTLDevice
    private var textures: [any MTLTexture] = []

    init(device: any MTLDevice) { self.device = device }

    func upload(_ image: CGImage, renderer: RetroMetalRenderer) -> (any MTLTexture)? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, width <= 4_096, height <= 4_096 else { return nil }
        // A resize retires the pool; the renderer/command buffers retain any old resources.
        if textures.first.map({ $0.width != width || $0.height != height }) == true {
            textures.removeAll()
        }
        var texture = textures.first(where: { renderer.canReplaceTexture($0) })
        if texture == nil, textures.count < 3 {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                                                                      width: width, height: height,
                                                                      mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = .shaderRead
            guard let created = device.makeTexture(descriptor: descriptor) else { return nil }
            textures.append(created)
            texture = created
        }
        guard let texture,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: colorSpace,
                                      bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue |
                                        CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        // Preserve CGImage scanline order. Metal UV (0, 0) addresses the first, top-left pixel.
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        guard let bytes = context.data else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                        withBytes: bytes, bytesPerRow: width * 4)
        return texture
    }

    func removeAll() { textures.removeAll() }
}
#endif
