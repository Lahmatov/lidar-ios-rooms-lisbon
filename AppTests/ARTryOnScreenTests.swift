import CoreGraphics
import Foundation
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// The AR try-on in the Simulator: no session, no camera question, a clear state; and the
/// geometry of the small plan.
@MainActor
@Suite("ARTryOnScreen")
struct ARTryOnScreenTests {
    private final class CountingAuthorizer: CameraAuthorizing {
        private(set) var requestCount = 0
        let access: CameraAccess = .undetermined

        func requestAccess() async -> Bool {
            requestCount += 1
            return true
        }
    }

    private static let roomID = UUID()

    /// 4 m x 2 m, so the plan is scaled by its width.
    private static func plan() -> FloorPlan {
        FloorPlan(rooms: [
            FloorPlan.Room(id: roomID, name: "Living room", polygon: [
                PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 2), PlanPoint(x: 0, z: 2),
            ]),
        ])
    }

    private static func corners() -> [PlanAlignmentCorner] {
        makeModel(authorizer: CountingAuthorizer(), session: nil).corners
    }

    /// - Parameter session: `nil` for a model that never touches the camera, also on a device.
    private static func makeModel(
        authorizer: CountingAuthorizer, session: (any ARTryOnSessionControlling)?
    ) -> ARTryOnViewModel {
        ARTryOnViewModel(
            session: session,
            cameraAuthorizer: authorizer,
            plan: plan(),
            solids: [],
            placementNames: [:],
            lockedPlacementIDs: []
        )
    }

    // MARK: Simulator

    // On a device the platform makes a live session; "the Simulator has no AR session"
    // itself is in ARTryOnPlatformTests.
    #if targetEnvironment(simulator)
    @Test("without a session the screen is unsupported and never asks for the camera")
    func unsupportedWithoutAsking() async {
        let authorizer = CountingAuthorizer()
        let session = ARTryOnPlatform.makeSession(catalogDirectory: nil, performance: PerformanceMonitor.shared)
        let model = Self.makeModel(authorizer: authorizer, session: session)

        await model.start()

        #expect(model.phase == .unsupported)
        #expect(authorizer.requestCount == 0)
        #expect(!model.keepsScreenAwake)
        model.close()
    }
    #endif

    @Test("the room screen's entry has the agreed wording")
    func entryRowWording() {
        #expect(ARTryOnTexts.entryTitle == "Try in AR…")
        #expect(ARTryOnTexts.entryHint == "See this layout in the real room")
    }

    // MARK: Small plan

    @Test("every corner lands inside the small plan, undistorted")
    func cornersInsideSize() {
        let size = CGSize(width: 300, height: 150)
        let corners = Self.corners()
        let points = ARTryOnMiniPlanLayout.points(for: corners, in: size)

        #expect(points.count == 4)
        let bounds = CGRect(origin: .zero, size: size)
        for point in points.values {
            #expect(point.x.isFinite && point.y.isFinite)
            #expect(bounds.contains(point))
        }
        // 24 pt of padding leave 102 pt for 2 m and 252 pt for 4 m: 51 pt per metre.
        let first = points[PlanAlignmentCorner.ID(roomID: Self.roomID, index: 0)]
        let third = points[PlanAlignmentCorner.ID(roomID: Self.roomID, index: 2)]
        #expect(abs((first?.x ?? 0) - 48) < 0.001)
        #expect(abs((first?.y ?? 0) - 24) < 0.001)
        #expect(abs((third?.x ?? 0) - 252) < 0.001)
        #expect(abs((third?.y ?? 0) - 126) < 0.001)
    }

    @Test("no corners or no room to draw give no points")
    func nothingToDraw() {
        let size = CGSize(width: 300, height: 150)
        #expect(ARTryOnMiniPlanLayout.points(for: [], in: size).isEmpty)
        #expect(ARTryOnMiniPlanLayout.points(for: Self.corners(), in: .zero).isEmpty)
        let broken = CGSize(width: CGFloat.nan, height: 150)
        #expect(ARTryOnMiniPlanLayout.points(for: Self.corners(), in: broken).isEmpty)
    }

    @Test("a tap picks the nearest corner within reach")
    func tapPicksNearestCorner() {
        let size = CGSize(width: 300, height: 150)
        let corners = Self.corners()
        let near = ARTryOnMiniPlanLayout.corner(
            at: CGPoint(x: 240, y: 110), among: corners, in: size, reach: RetroMetrics.minimumHitTarget
        )
        let middle = ARTryOnMiniPlanLayout.corner(
            at: CGPoint(x: 150, y: 75), among: corners, in: size, reach: RetroMetrics.minimumHitTarget
        )
        #expect(near == PlanAlignmentCorner.ID(roomID: Self.roomID, index: 2))
        #expect(middle == nil)
    }

    @Test("the item choice lists each catalog item once, in layout order")
    func itemChoicesAreUnique() {
        let sofa = FurnitureItem(
            name: "Sofa", category: .sofa, widthCm: 200, depthCm: 90, heightCm: 80, source: .generic
        )
        let table = FurnitureItem(
            name: "Table", category: .table, widthCm: 120, depthCm: 80, heightCm: 75, source: .generic
        )
        let placements = [sofa, table, sofa].map { item -> ResolvedPlacement in
            let placement = FurniturePlacement(
                id: UUID(), itemID: item.id, position: .zero, rotationDegrees: 0, roomID: nil, isLocked: false
            )
            return ResolvedPlacement(placement: placement, item: item)
        }
        #expect(ARTryOnItemChoices.items(in: placements).map(\.id) == [sofa.id, table.id])
        #expect(ARTryOnItemChoices.items(in: []).isEmpty)
    }
}
