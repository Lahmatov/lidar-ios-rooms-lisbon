import Foundation

/// Which capture features the current device supports. The app target implements
/// this with `ObjectCaptureSession.isSupported` / `RoomCaptureSession.isSupported`;
/// tests and previews use `StaticCaptureCapabilities`.
@MainActor
public protocol CaptureCapabilityProviding: AnyObject {
    var supportsObjectCapture: Bool { get }
    var supportsRoomCapture: Bool { get }
}

extension CaptureCapabilityProviding {
    public func isSupported(_ kind: ScanKind) -> Bool {
        switch kind {
        case .object: supportsObjectCapture
        case .room: supportsRoomCapture
        }
    }
}

@MainActor
public final class StaticCaptureCapabilities: CaptureCapabilityProviding {
    public let supportsObjectCapture: Bool
    public let supportsRoomCapture: Bool

    public init(supportsObjectCapture: Bool, supportsRoomCapture: Bool) {
        self.supportsObjectCapture = supportsObjectCapture
        self.supportsRoomCapture = supportsRoomCapture
    }

    public static let unsupported = StaticCaptureCapabilities(supportsObjectCapture: false, supportsRoomCapture: false)
    public static let allSupported = StaticCaptureCapabilities(supportsObjectCapture: true, supportsRoomCapture: true)
}

/// User-facing explanation shown when a capture feature isn't available.
public enum UnsupportedCaptureMessage {
    public static func title(for kind: ScanKind) -> String {
        switch kind {
        case .object: "Object Capture isn't available"
        case .room: "Room scanning isn't available"
        }
    }

    public static func body(for kind: ScanKind) -> String {
        let requirement = switch kind {
        case .object:
            "Object Capture needs an iPhone or iPad Pro with a LiDAR scanner."
        case .room:
            "Room scanning (RoomPlan) needs an iPhone or iPad Pro with a LiDAR scanner."
        }
        return requirement + " It never works in the Simulator. You can still browse, rename and delete saved scans."
    }
}
