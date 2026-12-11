import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Layout editing foundation")
struct LayoutEditingFoundationTests {
    private func snapFoundationPlacement(isLocked: Bool = false) -> FurniturePlacement {
        FurniturePlacement(
            id: RoomTestIDs.id(1),
            itemID: RoomTestIDs.id(2),
            position: PlanPoint(x: 1, z: 2),
            rotationDegrees: 90,
            roomID: nil,
            isLocked: isLocked
        )
    }

    @Test("a placement written before Phase 6 decodes as unlocked")
    func decodesWithoutLock() throws {
        let id = RoomTestIDs.id(1).uuidString
        let itemID = RoomTestIDs.id(2).uuidString
        let json = #"{"id":"\#(id)","itemID":"\#(itemID)","position":{"x":1,"z":2},"rotationDegrees":90}"#
        let placement = try JSONDecoder().decode(FurniturePlacement.self, from: Data(json.utf8))
        #expect(placement == snapFoundationPlacement())
        #expect(!placement.isLocked)
    }

    @Test("isLocked is stored only when true and survives a round trip")
    func encodesLock() throws {
        let unlocked = try JSONEncoder().encode(snapFoundationPlacement())
        let locked = try JSONEncoder().encode(snapFoundationPlacement(isLocked: true))
        #expect(String(decoding: unlocked, as: UTF8.self).contains("isLocked") == false)
        #expect(try JSONDecoder().decode(FurniturePlacement.self, from: locked).isLocked)
        #expect(try JSONDecoder().decode(FurniturePlacement.self, from: unlocked) == snapFoundationPlacement())
    }

    @Test("a live pose moves only its own placement")
    func livePose() {
        let pose = LivePlacementPose(placementID: RoomTestIDs.id(1), position: PlanPoint(x: 5, z: 6), rotationDegrees: 15)
        let moved = pose.applied(to: snapFoundationPlacement())
        #expect(moved.position == PlanPoint(x: 5, z: 6))
        #expect(moved.rotationDegrees == 15)
        let other = FurniturePlacement(id: RoomTestIDs.id(3), itemID: RoomTestIDs.id(2), position: .zero)
        #expect(pose.applied(to: other) == other)
    }

    @Test("snap settings clamp the threshold")
    func snapSettings() {
        #expect(LayoutSnapSettings.default.isSnappingEnabled)
        #expect(!LayoutSnapSettings.off.isSnappingEnabled)
        #expect(LayoutSnapSettings(thresholdMeters: 9).normalized().thresholdMeters == 0.5)
        #expect(LayoutSnapSettings(thresholdMeters: .nan).normalized().thresholdMeters == 0.1)
    }

    @MainActor
    @Test("the interaction state holds the live pose until it is cleared")
    func interactionState() {
        let state = LayoutInteractionState()
        #expect(!state.isActive)
        let pose = LivePlacementPose(placementID: RoomTestIDs.id(1), position: .zero, rotationDegrees: 0)
        let guide = SnapGuide(kind: .wall, start: .zero, end: PlanPoint(x: 1, z: 0))
        state.update(pose: pose, feedback: LayoutDragFeedback(guides: [guide]))
        #expect(state.isActive)
        #expect(state.livePose == pose)
        #expect(state.feedback.guides == [guide])
        state.clear()
        #expect(state.livePose == nil)
        #expect(state.feedback == LayoutDragFeedback.empty)
    }

    @Test("clean-up settings clamp their numbers and the skeleton keeps the plan")
    func cleanupSettings() {
        let wild = FloorPlanCleanupSettings(angleToleranceDegrees: 90, cornerGapMeters: -1, maximumShiftMeters: .nan)
        let normalized = wild.normalized()
        #expect(normalized.angleToleranceDegrees == 10)
        #expect(normalized.cornerGapMeters == 0)
        #expect(normalized.maximumShiftMeters == FloorPlanCleanupSettings.default.maximumShiftMeters)
        #expect(!FloorPlanCleanupReport.unchanged.changedAnything)
        #expect(FloorPlanPostProcessor(settings: .disabled).process(.empty).plan == .empty)
    }
}
