import Foundation
import Observation

public enum CameraAccess: Equatable, Sendable {
    case granted
    /// The user has not been asked yet.
    case undetermined
    /// Denied by the user, or restricted on this device.
    case denied
}

/// Camera permission. The app implements it with `AVCaptureDevice`.
@MainActor
public protocol CameraAuthorizing: AnyObject {
    var access: CameraAccess { get }

    /// Shows the system prompt when the user has not been asked yet.
    /// - Returns: `true` if the camera may be used.
    func requestAccess() async -> Bool
}

/// Checks the camera permission before a capture starts. Without it the capture sessions
/// only show a black view or a tracking error, which does not tell the user what to do.
@MainActor
@Observable
public final class CameraAccessViewModel {
    public enum State: Equatable, Sendable {
        case checking
        case granted
        case denied
    }

    public private(set) var state: State = .checking

    @ObservationIgnored private let authorizer: any CameraAuthorizing

    public init(authorizer: any CameraAuthorizing) {
        self.authorizer = authorizer
    }

    /// Asks the user if necessary. Once granted, further calls do nothing.
    public func check() async {
        guard state != .granted else { return }
        switch authorizer.access {
        case .granted:
            state = .granted
        case .denied:
            state = .denied
        case .undetermined:
            state = await authorizer.requestAccess() ? .granted : .denied
        }
    }

    public static let deniedTitle = "Camera access is off"

    public static let deniedMessage =
        "Scanning needs the camera and the LiDAR scanner. Open Settings and turn on Camera for ScanSpace, then start the scan again."
}
