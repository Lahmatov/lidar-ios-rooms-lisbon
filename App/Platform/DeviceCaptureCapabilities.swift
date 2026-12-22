import Foundation
import ScanSpaceKit
#if canImport(RealityKit)
import RealityKit
// Needed for ObjectCaptureSession (RealityKit + SwiftUI cross-import overlay).
import SwiftUI
#endif
#if canImport(RoomPlan)
import RoomPlan
#endif

/// Real device capability check. In the Simulator both are always `false`
/// (and the framework symbols are not touched at all).
@MainActor
final class DeviceCaptureCapabilities: CaptureCapabilityProviding {
    var supportsObjectCapture: Bool {
        #if targetEnvironment(simulator)
        return false
        #elseif canImport(RealityKit)
        return ObjectCaptureSession.isSupported
        #else
        return false
        #endif
    }

    var supportsRoomCapture: Bool {
        #if targetEnvironment(simulator)
        return false
        #elseif canImport(RoomPlan)
        return RoomCaptureSession.isSupported
        #else
        return false
        #endif
    }
}
