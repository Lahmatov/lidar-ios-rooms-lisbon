import Foundation
import ScanSpaceKit
#if !targetEnvironment(simulator)
import ARKit
#endif

/// What the AR try-on can do on this device, and its live session. The only door from the
/// screens to `LiveARTryOnSession`; in the Simulator no ARKit symbol is touched.
@MainActor
enum ARTryOnPlatform {
    static var support: ARTryOnSupport {
        #if targetEnvironment(simulator)
        return .unsupported
        #else
        guard ARWorldTrackingConfiguration.isSupported else { return .unsupported }
        return ARTryOnSupport(
            isSupported: true,
            supportsSceneReconstruction: ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
        )
        #endif
    }

    /// A new session, not started yet; `nil` in the Simulator and on devices without
    /// world tracking. Cheap: the camera view is created when it is first shown or started.
    /// - Parameter catalogDirectory: where `ARTryOnItem.modelPath` is resolved; `nil`
    ///   draws every item procedurally.
    static func makeSession(
        catalogDirectory: URL?, performance: any PerformanceRecording
    ) -> (any ARTryOnSessionControlling)? {
        #if targetEnvironment(simulator)
        return nil
        #else
        let support = Self.support
        guard support.isSupported else { return nil }
        return LiveARTryOnSession(support: support, catalogDirectory: catalogDirectory, performance: performance)
        #endif
    }
}
