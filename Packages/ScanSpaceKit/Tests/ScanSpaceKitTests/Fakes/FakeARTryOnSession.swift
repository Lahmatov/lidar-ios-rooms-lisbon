import Foundation
import simd
@testable import ScanSpaceKit

/// Records every call in order and lets tests push session events through the stream.
///
/// `capturePhoto` can be held open with `holdPhoto()` / `releasePhoto()`, so a test can
/// close the screen while a photo is being taken. The gate is an `AsyncStream`: a held
/// photo suspends instead of blocking a thread.
@MainActor
final class FakeARTryOnSession: ARTryOnSessionControlling {
    enum Call: Equatable {
        case events
        case start(ARTryOnSessionOptions)
        case update(ARTryOnSessionOptions)
        case pause
        case resume
        case stop
        case setItems([UUID])
        case setPose(UUID)
        case setSelectedItem(UUID?)
        case setMarkers([Int])
        case setInteraction(ARTryOnInteraction)
        case capturePhoto
    }

    let support: ARTryOnSupport
    private(set) var calls: [Call] = []

    // What the session shows now, as the live one would.
    private(set) var items: [ARTryOnItem] = []
    private(set) var markers: [ARTryOnMarker] = []
    private(set) var selectedItemID: UUID?
    private(set) var interaction: ARTryOnInteraction = .none

    var startError: ARTryOnError?
    var currentCameraPose: ARCameraPose?
    var centerHit: ARFloorHit?
    var photoResult: Result<Data, ARTryOnError> = .success(Data([0xFF, 0xD8]))

    private var continuation: AsyncStream<ARTryOnSessionEvent>.Continuation?
    private var photoGate: (stream: AsyncStream<Void>, continuation: AsyncStream<Void>.Continuation)?

    init(support: ARTryOnSupport = ARTryOnSupport(isSupported: true, supportsSceneReconstruction: true)) {
        self.support = support
    }

    var stopCount: Int { calls.filter { $0 == .stop }.count }
    var pauseCount: Int { calls.filter { $0 == .pause }.count }
    var resumeCount: Int { calls.filter { $0 == .resume }.count }

    var startedOptions: [ARTryOnSessionOptions] {
        calls.compactMap { call -> ARTryOnSessionOptions? in
            guard case .start(let options) = call else { return nil }
            return options
        }
    }

    var updatedOptions: [ARTryOnSessionOptions] {
        calls.compactMap { call -> ARTryOnSessionOptions? in
            guard case .update(let options) = call else { return nil }
            return options
        }
    }

    func item(_ id: UUID) -> ARTryOnItem? { items.first { $0.id == id } }

    // MARK: ARTryOnSessionControlling

    func events() -> AsyncStream<ARTryOnSessionEvent> {
        calls.append(.events)
        let (stream, continuation) = AsyncStream.makeStream(of: ARTryOnSessionEvent.self)
        self.continuation = continuation
        return stream
    }

    func start(options: ARTryOnSessionOptions) throws {
        calls.append(.start(options))
        if let startError { throw startError }
    }

    func update(options: ARTryOnSessionOptions) { calls.append(.update(options)) }
    func pause() { calls.append(.pause) }
    func resume() { calls.append(.resume) }

    func stop() {
        calls.append(.stop)
        continuation?.finish()
    }

    func setItems(_ items: [ARTryOnItem]) {
        calls.append(.setItems(items.map(\.id)))
        self.items = items
    }

    func setPose(_ pose: FurniturePose3D, forItemID id: UUID) {
        calls.append(.setPose(id))
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].pose = pose
    }

    func setSelectedItem(_ id: UUID?) {
        calls.append(.setSelectedItem(id))
        selectedItemID = id
    }

    func setMarkers(_ markers: [ARTryOnMarker]) {
        calls.append(.setMarkers(markers.map(\.id)))
        self.markers = markers
    }

    func setInteraction(_ interaction: ARTryOnInteraction) {
        calls.append(.setInteraction(interaction))
        self.interaction = interaction
    }

    func cameraPose() -> ARCameraPose? { currentCameraPose }
    func floorHitAtScreenCenter() -> ARFloorHit? { centerHit }

    func capturePhoto() async throws -> Data {
        calls.append(.capturePhoto)
        if let gate = photoGate {
            // Ends when `releasePhoto()` finishes the gate.
            for await _ in gate.stream {}
        }
        return try photoResult.get()
    }

    // MARK: Test helpers

    func send(_ event: ARTryOnSessionEvent) { continuation?.yield(event) }

    /// The next `capturePhoto` calls suspend until `releasePhoto()`.
    func holdPhoto() { photoGate = AsyncStream.makeStream(of: Void.self) }

    func releasePhoto() {
        photoGate?.continuation.finish()
        photoGate = nil
    }
}

/// A camera permission with a fixed state and answer.
@MainActor
final class FakeARTryOnCameraAuthorizer: CameraAuthorizing {
    let access: CameraAccess
    let answer: Bool
    private(set) var requestCount = 0
    /// Runs while the permission question is open.
    var onRequest: (() -> Void)?

    init(access: CameraAccess = .granted, answer: Bool = false) {
        self.access = access
        self.answer = answer
    }

    func requestAccess() async -> Bool {
        requestCount += 1
        onRequest?()
        return answer
    }
}

/// Fixtures of the AR try-on view model tests.
///
/// The room is 2 m x 1 m with its first corner in the plan's origin, so the suggested
/// pair is plan (0, 0) and (2, 0). Marked at world (1, 0, 1) and (1, 0, -1) that gives the
/// worked example of the tests: a turn of pi / 2 and a shift of (1, 1).
@MainActor
enum ARTryOnTestSupport {
    static let roomID = UUID()
    static let sofaID = UUID()
    static let tableID = UUID()
    static let tolerance = 1e-9

    static let firstWorldMark = SIMD3<Double>(1, 0, 1)
    static let secondWorldMark = SIMD3<Double>(1, 0, -1)

    static func plan() -> FloorPlan {
        FloorPlan(rooms: [
            FloorPlan.Room(id: roomID, name: "Living room", polygon: [
                PlanPoint(x: 0, z: 0), PlanPoint(x: 2, z: 0), PlanPoint(x: 2, z: 1), PlanPoint(x: 0, z: 1),
            ]),
        ])
    }

    static func solid(id: UUID, x: Double, z: Double) -> PlacedFurnitureSolid {
        PlacedFurnitureSolid(
            id: id,
            itemID: UUID(),
            center: SIMD3<Double>(x, 0.4, z),
            size: SIMD3<Double>(1, 0.8, 0.5),
            rotationRadians: 0,
            color: .neutral,
            modelPath: nil
        )
    }

    /// A sofa at plan (1, 0.5) and a table at plan (0.5, 0.5), both unturned.
    static func solids() -> [PlacedFurnitureSolid] {
        [solid(id: sofaID, x: 1, z: 0.5), solid(id: tableID, x: 0.5, z: 0.5)]
    }

    static func makeModel(
        session: FakeARTryOnSession?,
        authorizer: FakeARTryOnCameraAuthorizer = FakeARTryOnCameraAuthorizer(),
        plan: FloorPlan = ARTryOnTestSupport.plan(),
        solids: [PlacedFurnitureSolid] = ARTryOnTestSupport.solids(),
        locked: Set<UUID> = [],
        performance: any PerformanceRecording = NoopPerformanceRecorder(),
        now: @escaping () -> Date = { Date() }
    ) -> ARTryOnViewModel {
        ARTryOnViewModel(
            session: session,
            cameraAuthorizer: authorizer,
            plan: plan,
            solids: solids,
            placementNames: [sofaID: "Sofa", tableID: "Table"],
            lockedPlacementIDs: locked,
            performance: performance,
            now: now
        )
    }

    /// Starts `model` and waits until the floor is found.
    static func becomeReady(_ model: ARTryOnViewModel, _ session: FakeARTryOnSession) async -> Bool {
        await model.start()
        session.send(.trackingChanged(.normal))
        session.send(.floorDetected)
        return await PerfVMSupport.waitUntil { model.phase == .ready }
    }

    static func hit(_ position: SIMD3<Double>) -> ARFloorHit {
        ARFloorHit(position: position, isOnDetectedPlane: true)
    }

    /// Marks both corners of the worked example with the button.
    static func align(
        _ model: ARTryOnViewModel,
        _ session: FakeARTryOnSession,
        first: SIMD3<Double> = ARTryOnTestSupport.firstWorldMark,
        second: SIMD3<Double> = ARTryOnTestSupport.secondWorldMark
    ) {
        model.beginAlignment()
        session.centerHit = hit(first)
        model.markAtScreenCenter()
        session.centerHit = hit(second)
        model.markAtScreenCenter()
    }

    static func isClose(_ pose: FurniturePose3D?, x: Double, y: Double, z: Double, yaw: Double) -> Bool {
        guard let pose else { return false }
        let distance = simd_distance(pose.position, SIMD3<Double>(x, y, z))
        let turn = abs(PlanAlignment.wrappedRadians(pose.yawRadians - yaw))
        return distance < tolerance && turn < tolerance
    }
}
