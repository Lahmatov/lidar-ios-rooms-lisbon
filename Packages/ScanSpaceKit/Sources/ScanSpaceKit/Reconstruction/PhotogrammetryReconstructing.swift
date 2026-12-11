import Foundation

/// Mirror of `PhotogrammetrySession.Request.Detail` levels.
///
/// On iPhone the iOS SDK only offers `.reduced` (higher levels are macOS-only), so the
/// app's UI offers only `.reduced` and the live reconstructor maps everything to it.
/// `.medium` stays for a future Mac rebuild path; see `docs/scanning-limits.md`.
public enum ReconstructionDetail: String, CaseIterable, Identifiable, Codable, Sendable {
    case reduced
    case medium

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .reduced: "Reduced"
        case .medium: "Medium"
        }
    }

    public var summary: String {
        switch self {
        case .reduced: "Faster, smaller file. Good for most prints."
        case .medium: "More detail, takes longer and uses more memory."
        }
    }
}

/// Input for one on-device reconstruction.
public struct ReconstructionRequest: Equatable, Sendable {
    /// Folder with the captured images (`<scan>/Images/`).
    public var imagesDirectory: URL
    /// Checkpoint folder shared with the capture session (`<scan>/Checkpoint/`), if any.
    public var checkpointDirectory: URL?
    /// Destination of the USDZ (`<scan>/model.usdz`). An existing model is replaced only once the new one is complete.
    public var outputModelURL: URL
    public var detail: ReconstructionDetail
    /// The object has little surface pattern (plain, smooth, one colour). The live
    /// implementation then uses `PhotogrammetrySession.Configuration.featureSensitivity = .high`
    /// (slower, finds more matching points); otherwise `.normal`.
    public var isLowTextureObject: Bool

    public init(
        imagesDirectory: URL,
        checkpointDirectory: URL?,
        outputModelURL: URL,
        detail: ReconstructionDetail,
        isLowTextureObject: Bool = false
    ) {
        self.imagesDirectory = imagesDirectory
        self.checkpointDirectory = checkpointDirectory
        self.outputModelURL = outputModelURL
        self.detail = detail
        self.isLowTextureObject = isLowTextureObject
    }
}

/// Platform-neutral mirror of `PhotogrammetrySession.Output.ProcessingStage` (iOS 17+).
public enum ReconstructionStage: String, CaseIterable, Sendable {
    case preProcessing
    case imageAlignment
    case pointCloudGeneration
    case meshGeneration
    case textureMapping
    case optimization

    /// Short text for the progress screen.
    public var title: String {
        switch self {
        case .preProcessing: "Preparing photos"
        case .imageAlignment: "Aligning photos"
        case .pointCloudGeneration: "Building point cloud"
        case .meshGeneration: "Building mesh"
        case .textureMapping: "Texturing"
        case .optimization: "Optimising model"
        }
    }

    /// Maps the SDK stage as printed by `String(describing:)` (e.g. `"meshGeneration"`, or
    /// a qualified `"ProcessingStage.meshGeneration"`) to a stage; `nil` for anything
    /// unknown. Reading the name keeps the live code compiling whatever cases a newer
    /// SDK adds.
    public init?(sdkName: String) {
        let lastComponent = sdkName.split(separator: ".").last.map(String.init) ?? sdkName
        let caseName = lastComponent.split(separator: "(").first.map(String.init) ?? lastComponent
        self.init(rawValue: caseName.trimmingCharacters(in: .whitespaces))
    }
}

/// Events of a running reconstruction.
public enum ReconstructionEvent: Equatable, Sendable {
    /// `fraction` in `0...1`; `estimatedRemaining` in seconds when the session provides it.
    case progress(fraction: Double, estimatedRemaining: TimeInterval?)
    /// The session moved on to another processing stage.
    case stage(ReconstructionStage)
    /// Total number of photos the session could not use so far (invalid or skipped
    /// samples). Only ever grows during a run.
    case unusablePhotos(count: Int)
    /// The model file was written to this URL. Always the last element before the stream finishes.
    case completed(URL)
}

public enum ReconstructionError: Error, Equatable, Sendable, LocalizedError {
    case notSupported
    case noImages
    /// The session finished without writing the model file.
    case outputMissing
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notSupported:
            "On-device reconstruction isn't available on this device. It needs an iPhone or iPad with a LiDAR scanner and never works in the Simulator."
        case .noImages:
            "This scan has no captured images to reconstruct from."
        case .outputMissing:
            "Reconstruction finished but no model file was written."
        case .failed(let message):
            "Reconstruction failed: \(message)"
        }
    }
}

/// Abstraction over RealityKit's `PhotogrammetrySession`. The live implementation
/// lives in `App/Platform`.
///
/// Cancellation contract:
/// - Cancelling the task that iterates the stream (or dropping the iterator) terminates
///   the stream with `.cancelled`. A termination with `.cancelled` must cancel the
///   `PhotogrammetrySession` (e.g. from the stream's `onTermination` handler). A normal
///   finish must not cancel a session that just completed.
/// - When the implementation ends the stream early itself (for example on a request
///   error), it must cancel the session too, because finishing the stream does not
///   report `.cancelled`.
/// - After cancellation the iterator returns `nil`; it does not throw. Elements that were
///   already buffered may still be delivered first, so consumers must ignore events
///   that arrive after they cancelled.
///
/// Failures are thrown from the stream as `ReconstructionError`. The model is written
/// to `ModelInstaller.partialURL(for:)` and moved into place only once complete.
public protocol PhotogrammetryReconstructing: Sendable {
    /// `PhotogrammetrySession.isSupported` (always `false` in the Simulator).
    var isSupported: Bool { get }

    func reconstruct(_ request: ReconstructionRequest) -> AsyncThrowingStream<ReconstructionEvent, any Error>
}

/// Creates the scan-list thumbnail. The live implementation (ImageIO) lives in
/// `App/Platform` because ScanSpaceKit must not depend on image frameworks.
public protocol ThumbnailGenerating: Sendable {
    /// Writes a JPEG of the first image (sorted by file name) in `imagesDirectory`,
    /// downscaled so its longest edge is at most `maxPixelSize`, to `outputURL`.
    func makeThumbnail(fromImagesIn imagesDirectory: URL, to outputURL: URL, maxPixelSize: Int) throws
}
