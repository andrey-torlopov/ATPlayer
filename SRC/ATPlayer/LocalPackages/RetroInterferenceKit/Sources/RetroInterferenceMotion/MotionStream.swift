import Foundation
import RetroInterferenceCore
#if os(iOS) && canImport(CoreMotion)
import CoreMotion
#endif

/// Motion samples for tap detection use monotonic system uptime.
@MainActor
public final class MotionStream {
    public private(set) var isRunning = false
    private var generation: UInt64 = 0
    private let updateInterval: TimeInterval
    #if os(iOS) && canImport(CoreMotion)
    private let motionOwner = MotionManagerOwner()
    private var manager: CMMotionManager { motionOwner.manager }
    #endif

    public init(updateInterval: TimeInterval = 0.01) {
        self.updateInterval = updateInterval.isFinite ? min(1, max(0.005, updateInterval)) : 0.01
    }

    public var isAvailable: Bool {
        #if os(iOS) && canImport(CoreMotion)
        manager.isDeviceMotionAvailable
        #else
        false
        #endif
    }

    /// Returns false and calls onUnavailable if hardware does not provide device motion.
    @discardableResult
    public func start(onSample: @escaping @MainActor (MotionSample) -> Void,
                      onUnavailable: @escaping @MainActor () -> Void) -> Bool {
        stop()
        guard isAvailable else { onUnavailable(); return false }
        #if os(iOS) && canImport(CoreMotion)
        generation &+= 1
        let currentGeneration = generation
        manager.deviceMotionUpdateInterval = updateInterval
        isRunning = true
        // Core Motion dispatches this handler on the explicitly supplied main queue.
        // No per-sample unstructured tasks or unbounded AsyncStream buffers are created.
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, error in
            MainActor.assumeIsolated {
                guard let self, self.isRunning, self.generation == currentGeneration else { return }
                guard error == nil, let motion else {
                    self.stop()
                    onUnavailable()
                    return
                }
                let sample = MotionSample(
                    timestamp: motion.timestamp,
                    gravity: MotionVector(x: motion.gravity.x, y: motion.gravity.y, z: motion.gravity.z),
                    userAcceleration: MotionVector(x: motion.userAcceleration.x,
                                                   y: motion.userAcceleration.y,
                                                   z: motion.userAcceleration.z))
                if sample.isValid { onSample(sample) }
            }
        }
        return true
        #else
        return false
        #endif
    }

    public func stop() {
        generation &+= 1
        isRunning = false
        #if os(iOS) && canImport(CoreMotion)
        manager.stopDeviceMotionUpdates()
        #endif
    }
}

#if os(iOS) && canImport(CoreMotion)
/// Resource cleanup is safe even if a host forgets its explicit stop during teardown.
private final class MotionManagerOwner {
    let manager = CMMotionManager()
    deinit { manager.stopDeviceMotionUpdates() }
}
#endif
