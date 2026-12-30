// World tracking needs a real camera, so the whole file only compiles for a device.
// `ARTryOnPlatform` hands out no session in the Simulator.
#if !targetEnvironment(simulator)
import ARKit
import Foundation
import RealityKit
import ScanSpaceKit
import UIKit

/// `ARTryOnSessionControlling` backed by one `ARView` and its `ARSession`
/// (docs/adr/0008). Split over four files: life cycle, floor hits and photo here; the
/// furniture and marks in `+Content`; touches in `+Gestures`; ARKit callbacks and heat in
/// `+Delegate`.
///
/// Owned by the try-on screen only. `stop()` is final: a second try-on needs a new object,
/// so two camera sessions never run together.
///
/// The members the other three files need are internal instead of private; nothing outside
/// this folder uses them except `arView` (`ARTryOnCameraView`).
@MainActor
final class LiveARTryOnSession: ARTryOnSessionControlling {
    enum RunState {
        case idle, running
        /// By `pause()`, or because ARKit ended the session with an error.
        case paused
        case stopped
    }

    static let photoQuality: CGFloat = 0.9
    /// Time for one drawn frame without the outline and the marks before a photo.
    // NOTE: Whether `snapshot` waits for the next frame is undocumented; check on a device
    // that neither the outline nor a mark is in the photo.
    static let photoSettleTime: Duration = .milliseconds(80)

    let support: ARTryOnSupport
    let catalogDirectory: URL?
    let performance: any PerformanceRecording

    // MARK: Session state

    private(set) var runState = RunState.idle
    private var options = ARTryOnSessionOptions.full
    private var existingView: ARView?
    private var continuation: AsyncStream<ARTryOnSessionEvent>.Continuation?
    private var startSpan: PerformanceSpanToken?
    private var lastTracking: ARTrackingQuality?
    private var hasReportedFloor = false
    var lastThermalLevel: ARThermalLevel?
    var thermalObserver: (any NSObjectProtocol)?

    private lazy var delegateProxy = ARTryOnSessionDelegateProxy { [weak self] event in
        self?.handle(event)
    }

    // MARK: Content state (`+Content`)

    /// The one world anchor; everything drawn hangs below it, in the AR world frame.
    lazy var root = AnchorEntity(world: SIMD3<Float>(0, 0, 0))
    lazy var markersRoot = Entity()
    lazy var modelLoader = ARTryOnModelLoader(performance: performance)
    var entries: [UUID: ItemEntry] = [:]
    var markers: [ARTryOnMarker] = []
    var selectedItemID: UUID?
    var outline: Entity?
    var outlinedSize: SIMD3<Double>?
    /// Built procedural models; the scene gets clones that share their mesh. The limit is
    /// far above the distinct items of a layout (an evicted model would be drawn as a box).
    var proceduralPrototypes = LRUCache<ParametricModelRequest, Entity>(countLimit: 256)
    var buildTasks: [UUID: Task<Void, Never>] = [:]

    // MARK: Gesture state (`+Gestures`)

    var interaction = ARTryOnInteraction.none
    var liveGesture: LiveGesture?
    var gestureRecognizers: [UIGestureRecognizer] = []
    lazy var gestureTarget = ARTryOnGestureTarget(
        onTap: { [weak self] recognizer in self?.handleTap(recognizer) },
        onPan: { [weak self] recognizer in self?.handlePan(recognizer) },
        onRotation: { [weak self] recognizer in self?.handleRotation(recognizer) }
    )

    init(support: ARTryOnSupport, catalogDirectory: URL?, performance: any PerformanceRecording) {
        self.support = support
        self.catalogDirectory = catalogDirectory
        self.performance = performance
    }

    /// The camera view, created on first use, so a session that SwiftUI makes and throws
    /// away never allocates one.
    var arView: ARView {
        if let existingView { return existingView }
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        // One element for VoiceOver, described by the screen (`ARTryOnCameraView`).
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        existingView = view
        guard runState != .stopped else { return view }
        // The delegate is weak; the lazy proxy is kept alive here.
        view.session.delegate = delegateProxy
        root.addChild(markersRoot)
        view.scene.addAnchor(root)
        installGestures(on: view)
        return view
    }

    /// The camera view while the camera runs.
    var runningView: ARView? {
        runState == .running ? existingView : nil
    }

    // MARK: Life cycle

    func events() -> AsyncStream<ARTryOnSessionEvent> {
        // A second call replaces the first consumer.
        self.continuation?.finish()
        let (stream, continuation) = AsyncStream.makeStream(of: ARTryOnSessionEvent.self)
        if runState == .stopped {
            continuation.finish()
        } else {
            self.continuation = continuation
        }
        return stream
    }

    func start(options: ARTryOnSessionOptions) throws {
        guard support.isSupported else { throw ARTryOnError.notSupported }
        switch runState {
        case .stopped:
            throw ARTryOnError.notRunning
        case .running, .paused:
            update(options: options)
            resume()
        case .idle:
            startSpan = performance.begin(.arSessionStart)
            self.options = options
            runState = .running
            runConfiguration()
            startObservingThermalState()
        }
    }

    func update(options: ARTryOnSessionOptions) {
        guard runState == .running || runState == .paused, options != self.options else { return }
        self.options = options
        // While paused nothing runs; `resume()` picks the new options up.
        if runState == .running { runConfiguration() }
    }

    func pause() {
        guard runState == .running else { return }
        runState = .paused
        existingView?.session.pause()
    }

    func resume() {
        guard runState == .paused else { return }
        runState = .running
        runConfiguration()
    }

    func stop() {
        guard runState != .stopped else { return }
        runState = .stopped
        startSpan = nil
        stopObservingThermalState()
        if let view = existingView {
            view.session.pause()
            view.session.delegate = nil
            removeGestures(from: view)
            view.scene.anchors.removeAll()
        }
        removeAllContent()
        continuation?.finish()
        continuation = nil
    }

    /// Runs (or runs again) with the current options. Never with reset options: the world
    /// origin, the detected planes and what was placed stay.
    private func runConfiguration() {
        let usesMesh = options.usesSceneReconstruction && support.supportsSceneReconstruction
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        configuration.planeDetection = [.horizontal]
        configuration.environmentTexturing = .automatic
        if usesMesh { configuration.sceneReconstruction = .mesh }
        let view = arView
        view.environment.sceneUnderstanding.options = usesMesh && options.usesOcclusion ? [.occlusion] : []
        view.session.run(configuration)
    }

    // MARK: Events

    func send(_ event: ARTryOnSessionEvent) {
        continuation?.yield(event)
    }

    /// An event from ARKit, already mapped and on the main actor.
    private func handle(_ event: ARTryOnSessionEvent) {
        guard runState != .stopped else { return }
        switch event {
        case .trackingChanged(let quality):
            guard quality != lastTracking else { return }
            lastTracking = quality
            if quality == .normal, let span = startSpan {
                performance.end(span)
                startSpan = nil
            }
        case .floorDetected:
            guard !hasReportedFloor else { return }
            hasReportedFloor = true
        case .failed:
            // ARKit stopped the session; `resume()` may run it again.
            runState = .paused
            startSpan = nil
        default:
            break
        }
        send(event)
    }

    // MARK: Camera and floor

    func cameraPose() -> ARCameraPose? {
        // Only values are copied; the frame is released at once (ARKit reuses a small pool).
        guard let camera = runningView?.session.currentFrame?.camera else { return nil }
        if case .notAvailable = camera.trackingState { return nil }
        let position = camera.transform.columns.3
        return ARCameraPose(
            position: SIMD3<Double>(Double(position.x), Double(position.y), Double(position.z)),
            yawRadians: Double(camera.eulerAngles.y)
        )
    }

    func floorHitAtScreenCenter() -> ARFloorHit? {
        guard let view = runningView else { return nil }
        return floorHit(at: CGPoint(x: view.bounds.midX, y: view.bounds.midY))
    }

    /// The floor under `point` (view coordinates): a detected plane first, then ARKit's
    /// estimate. Horizontal planes above the phone (a ceiling) are not a floor.
    func floorHit(at point: CGPoint) -> ARFloorHit? {
        guard let view = runningView, !view.bounds.isEmpty, let camera = cameraPose() else { return nil }
        let detected = view.raycast(from: point, allowing: .existingPlaneGeometry, alignment: .horizontal)
        if let position = Self.firstPosition(in: detected, below: camera.position.y) {
            return ARFloorHit(position: position, isOnDetectedPlane: true)
        }
        let estimated = view.raycast(from: point, allowing: .estimatedPlane, alignment: .horizontal)
        guard let position = Self.firstPosition(in: estimated, below: camera.position.y) else { return nil }
        return ARFloorHit(position: position, isOnDetectedPlane: false)
    }

    /// The nearest hit below `height` (ARKit sorts the results from near to far).
    private static func firstPosition(in results: [ARRaycastResult], below height: Double) -> SIMD3<Double>? {
        for result in results {
            let column = result.worldTransform.columns.3
            let position = SIMD3<Double>(Double(column.x), Double(column.y), Double(column.z))
            if position.y < height { return position }
        }
        return nil
    }

    // MARK: Photo

    func capturePhoto() async throws -> Data {
        guard runningView != nil else { throw ARTryOnError.notRunning }
        let span = performance.begin(.arPhoto)
        defer { performance.end(span) }
        // The outline and the marks are controls, not part of the picture.
        setHelpersVisible(false)
        defer { setHelpersVisible(true) }
        try await Task.sleep(for: Self.photoSettleTime)
        guard let view = runningView else { throw ARTryOnError.notRunning }
        guard let photo = await Self.snapshot(of: view) else { throw ARTryOnError.photoFailed }
        let quality = Self.photoQuality
        // Encoding a full-screen image takes tens of milliseconds, so not on the main actor.
        let data: Data? = try await BlockingWork.run { photo.image.jpegData(compressionQuality: quality) }
        guard let data else { throw ARTryOnError.photoFailed }
        return data
    }

    private static func snapshot(of view: ARView) async -> ARTryOnPhoto? {
        await withCheckedContinuation { (continuation: CheckedContinuation<ARTryOnPhoto?, Never>) in
            // `@Sendable`: RealityKit does not say on which thread it answers, and a closure
            // that inherits the main actor would trap on another one.
            view.snapshot(saveToHDR: false) { @Sendable image in
                continuation.resume(returning: image.map { ARTryOnPhoto(image: $0) })
            }
        }
    }
}

/// Carries a finished picture to the encoder.
///
/// NOTE: `@unchecked` in case the SDK does not mark `UIImage` `Sendable`. The image is
/// immutable, created once by the snapshot and only read afterwards.
private struct ARTryOnPhoto: @unchecked Sendable {
    let image: UIImage
}
#endif
