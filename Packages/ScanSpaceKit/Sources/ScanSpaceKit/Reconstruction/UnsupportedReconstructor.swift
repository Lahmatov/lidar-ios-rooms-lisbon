import Foundation

/// `PhotogrammetryReconstructing` for the Simulator, SwiftUI previews and devices
/// without on-device photogrammetry: never supported, and every stream ends right
/// away with `ReconstructionError.notSupported`.
public struct UnsupportedReconstructor: PhotogrammetryReconstructing {
    public init() {}

    public var isSupported: Bool { false }

    public func reconstruct(_ request: ReconstructionRequest) -> AsyncThrowingStream<ReconstructionEvent, any Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: ReconstructionError.notSupported)
        }
    }
}
