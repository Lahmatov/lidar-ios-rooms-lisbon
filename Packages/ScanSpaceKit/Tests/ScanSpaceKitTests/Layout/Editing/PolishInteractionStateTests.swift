import Foundation
import Testing
@testable import ScanSpaceKit

/// Phase 7.1: `activePlacementID` changes only when a gesture starts or ends, so a view
/// that reads it is not re-evaluated on every drag tick.
@MainActor
@Suite("LayoutInteractionState activePlacementID")
struct PolishInteractionStateTests {
    let id = RoomTestIDs.id(7)

    func pose(x: Double, rotation: Double = 0, id: UUID? = nil) -> LivePlacementPose {
        LivePlacementPose(placementID: id ?? self.id, position: PlanPoint(x: x, z: 1), rotationDegrees: rotation)
    }

    @Test func isNilBeforeAnyGesture() {
        let state = LayoutInteractionState()

        #expect(state.activePlacementID == nil)
    }

    @Test func theFirstUpdateSetsIt() {
        let state = LayoutInteractionState()

        state.update(pose: pose(x: 1))

        #expect(state.activePlacementID == id)
        #expect(state.isActive)
    }

    @Test func laterTicksOfTheSameGestureDoNotChangeItOrFireObservation() {
        let state = LayoutInteractionState()
        state.update(pose: pose(x: 1))
        let probe = PerfVMObservationProbe()
        probe.track { _ = state.activePlacementID }

        state.update(pose: pose(x: 1.5))
        state.update(pose: pose(x: 2, rotation: 30))
        state.update(
            pose: pose(x: 2.5, rotation: 30),
            feedback: LayoutDragFeedback(collidingPlacementIDs: [RoomTestIDs.id(8)])
        )

        #expect(state.activePlacementID == id)
        #expect(!probe.didChange)
        #expect(state.livePose?.position == PlanPoint(x: 2.5, z: 1))
    }

    @Test func theLivePoseStillFiresOnEveryTick() {
        let state = LayoutInteractionState()
        state.update(pose: pose(x: 1))
        let probe = PerfVMObservationProbe()
        probe.track { _ = state.livePose }

        state.update(pose: pose(x: 1.5))

        #expect(probe.didChange)
    }

    @Test func startingTheGestureFiresObservation() {
        let state = LayoutInteractionState()
        let probe = PerfVMObservationProbe()
        probe.track { _ = state.activePlacementID }

        state.update(pose: pose(x: 1))

        #expect(probe.didChange)
    }

    @Test func clearingEndsItAndFiresObservation() {
        let state = LayoutInteractionState()
        state.update(pose: pose(x: 1))
        let probe = PerfVMObservationProbe()
        probe.track { _ = state.activePlacementID }

        state.clear()

        #expect(state.activePlacementID == nil)
        #expect(!state.isActive)
        #expect(probe.didChange)
    }

    @Test func clearingAnIdleStateFiresNothing() {
        let state = LayoutInteractionState()
        let probe = PerfVMObservationProbe()
        probe.track { _ = state.activePlacementID }

        state.clear()

        #expect(!probe.didChange)
    }

    @Test func aNewGestureOnAnotherPlacementChangesIt() {
        let state = LayoutInteractionState()
        state.update(pose: pose(x: 1))
        state.clear()
        let other = RoomTestIDs.id(9)

        state.update(pose: pose(x: 3, id: other))

        #expect(state.activePlacementID == other)
    }
}
