#if !targetEnvironment(simulator)
import ARKit
import Foundation
import ScanSpaceKit

// MARK: - Heat

extension LiveARTryOnSession {
    /// Sends the thermal level now and whenever it changes. The view model decides what to
    /// switch off (`ARTryOnSessionOptions.effective`).
    func startObservingThermalState() {
        guard thermalObserver == nil else { return }
        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil
        ) { [weak self] _ in
            // A strong constant: a nested concurrent closure must not read the weak
            // capture, which is a variable (an error in the Swift 6 language mode).
            guard let self else { return }
            // Posted on a background queue.
            Task { @MainActor in self.sendThermalLevel() }
        }
        sendThermalLevel()
    }

    func stopObservingThermalState() {
        if let thermalObserver { NotificationCenter.default.removeObserver(thermalObserver) }
        thermalObserver = nil
    }

    private func sendThermalLevel() {
        let level = Self.level(of: ProcessInfo.processInfo.thermalState)
        guard runState != .stopped, level != lastThermalLevel else { return }
        lastThermalLevel = level
        send(.thermalChanged(level))
    }

    private static func level(of state: ProcessInfo.ThermalState) -> ARThermalLevel {
        switch state {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        // A new level can only be worth caution.
        @unknown default: .serious
        }
    }
}

// MARK: - ARKit callbacks

/// `ARSessionDelegate` for `LiveARTryOnSession`: maps ARKit's values to Sendable package
/// values and hops to the main actor (the pattern of `RoomCaptureSessionDelegateProxy`).
/// Stateless; the session drops repeated values.
///
/// It deliberately does not implement `session(_:didUpdate: ARFrame)`: ARKit reports
/// tracking changes through `cameraDidChangeTrackingState`, so nothing runs per frame and
/// no `ARFrame` can be retained here.
final class ARTryOnSessionDelegateProxy: NSObject, ARSessionDelegate {
    typealias EventHandler = @MainActor @Sendable (ARTryOnSessionEvent) -> Void

    private let onEvent: EventHandler

    init(onEvent: @escaping EventHandler) {
        self.onEvent = onEvent
        super.init()
    }

    nonisolated func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        report(.trackingChanged(Self.quality(of: camera.trackingState)))
    }

    /// Also called for every piece of the scene mesh, so only planes go further.
    nonisolated func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        let hasFloor = anchors.contains { ($0 as? ARPlaneAnchor)?.alignment == .horizontal }
        if hasFloor { report(.floorDetected) }
    }

    nonisolated func sessionWasInterrupted(_ session: ARSession) {
        report(.interrupted)
    }

    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        report(.interruptionEnded)
    }

    /// `true`: keep trying to find the room. Otherwise ARKit starts a new world frame
    /// after a few seconds, and an aligned layout would silently stand in the wrong place.
    nonisolated func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool {
        true
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: any Error) {
        report(.failed(Self.message(for: error)))
    }

    nonisolated private func report(_ event: ARTryOnSessionEvent) {
        let onEvent = self.onEvent
        Task { @MainActor in onEvent(event) }
    }

    nonisolated private static func quality(of state: ARCamera.TrackingState) -> ARTrackingQuality {
        switch state {
        case .normal: .normal
        case .notAvailable: .notAvailable
        case .limited(let reason): .limited(limitation(for: reason))
        }
    }

    nonisolated private static func limitation(for reason: ARCamera.TrackingState.Reason) -> ARTrackingLimitation {
        switch reason {
        case .initializing: .initializing
        case .excessiveMotion: .excessiveMotion
        case .insufficientFeatures: .insufficientFeatures
        case .relocalizing: .relocalizing
        @unknown default: .initializing
        }
    }

    /// Plain sentences: ARKit's own descriptions are written for developers.
    nonisolated private static func message(for error: any Error) -> String {
        switch (error as? ARError)?.code {
        case .cameraUnauthorized:
            "ScanSpace can't use the camera. Open Settings and turn on Camera for ScanSpace, then try again."
        case .sensorUnavailable, .sensorFailed:
            "The camera or a motion sensor isn't available right now. Close other camera apps and try again."
        case .worldTrackingFailed:
            "The phone lost track of the room. Close this screen and start again."
        default:
            "The camera view stopped because of a problem. Close this screen and start again."
        }
    }
}
#endif
