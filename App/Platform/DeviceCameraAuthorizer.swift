import AVFoundation
import ScanSpaceKit

/// `CameraAuthorizing` backed by `AVCaptureDevice`. RoomPlan and Object Capture use the
/// same camera permission.
@MainActor
final class DeviceCameraAuthorizer: CameraAuthorizing {
    var access: CameraAccess {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .granted
        case .notDetermined: .undetermined
        case .denied, .restricted: .denied
        @unknown default: .denied
        }
    }

    func requestAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }
}
