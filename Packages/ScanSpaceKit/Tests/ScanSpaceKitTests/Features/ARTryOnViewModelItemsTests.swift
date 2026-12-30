import Foundation
import Testing
import simd
@testable import ScanSpaceKit

/// Placing one item, and selecting, moving and handing back items of the layout.
@MainActor
@Suite("AR try-on items")
struct ARTryOnViewModelItemsTests {
    private typealias Support = ARTryOnTestSupport

    private func readyModel(
        session: FakeARTryOnSession,
        solids: [PlacedFurnitureSolid] = ARTryOnTestSupport.solids(),
        locked: Set<UUID> = []
    ) async -> ARTryOnViewModel {
        let model = Support.makeModel(session: session, solids: solids, locked: locked)
        let isReady = await Support.becomeReady(model, session)
        #expect(isReady)
        return model
    }

    // MARK: Place an item

    @Test("an empty layout starts with placing an item")
    func defaultMode() {
        let empty = Support.makeModel(session: FakeARTryOnSession(), solids: [])
        let filled = Support.makeModel(session: FakeARTryOnSession())
        #expect(empty.mode == .placeItem)
        #expect(filled.mode == .wholeLayout)
    }

    @Test("a tap puts the chosen item down and selects it, the button replaces it")
    func placingAndReplacing() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session, solids: [])
        #expect(session.interaction == .none)

        let sofa = FurnitureTestSupport.item(name: "Red sofa")
        model.choose(item: sofa)
        #expect(session.interaction == .markFloor)
        session.send(.floorTapped(Support.hit(SIMD3<Double>(1, -1.2, 2))))
        let isPlaced = await PerfVMSupport.waitUntil { !session.items.isEmpty }
        #expect(isPlaced)
        let first = session.items.first
        #expect(session.items.count == 1)
        #expect(first?.itemID == sofa.id)
        #expect(first?.size == SIMD3<Double>(2, 0.8, 0.9))
        #expect(first?.pose.position == SIMD3<Double>(1, -1.2, 2))
        #expect(session.selectedItemID == first?.id)
        #expect(session.interaction == .moveItems)

        let table = FurnitureTestSupport.item(name: "Table", category: .table)
        model.choose(item: table)
        #expect(session.items.count == 1)
        session.centerHit = Support.hit(SIMD3<Double>(0, -1.2, -1))
        model.placeAtScreenCenter()

        #expect(session.items.map(\.itemID) == [table.id])
        #expect(session.selectedItemID == session.items.first?.id)
        #expect(model.items == session.items)
    }

    @Test("an item is put down with its front towards the user", arguments: FurnitureFront.allCases)
    func frontFacesTheUser(front: FurnitureFront) async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session, solids: [])
        let cameraYaw = 0.7
        session.currentCameraPose = ARCameraPose(position: .zero, yawRadians: cameraYaw)
        session.centerHit = Support.hit(.zero)

        model.choose(item: FurnitureTestSupport.item(front: front))
        model.placeAtScreenCenter()

        // The front's direction in the room must be opposite to where the camera looks.
        let yaw = session.items.first?.pose.yawRadians ?? 0
        let frontDirection = PlanAlignment.turned(SIMD2<Double>(front.localX, front.localZ), byRadians: yaw)
        let lookDirection = PlanAlignment.turned(SIMD2<Double>(0, -1), byRadians: cameraYaw)
        #expect(abs(simd_dot(frontDirection, lookDirection) + 1) < Support.tolerance)
    }

    @Test("the button places again after the item was put down")
    func placingAgain() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session, solids: [])
        model.choose(item: FurnitureTestSupport.item())
        session.centerHit = Support.hit(.zero)
        model.placeAtScreenCenter()
        #expect(!model.isPlacing)

        // Not placing: the button does nothing until the user asks for it again.
        session.centerHit = Support.hit(SIMD3<Double>(3, 0, 0))
        model.placeAtScreenCenter()
        #expect(session.items.first?.pose.position == SIMD3<Double>.zero)

        model.placeAgain()
        #expect(session.interaction == .markFloor)
        model.placeAtScreenCenter()
        #expect(session.items.count == 1)
        #expect(session.items.first?.pose.position == SIMD3<Double>(3, 0, 0))
    }

    @Test("without floor under the reticle nothing is placed")
    func noFloor() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session, solids: [])
        model.choose(item: FurnitureTestSupport.item())

        model.placeAtScreenCenter()

        #expect(session.items.isEmpty)
        #expect(model.isPlacing)
        #expect(model.notice?.text == ARTryOnTexts.noFloorAtCenter)
    }

    @Test("an item without a usable size is refused")
    func unusableSize() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session, solids: [])
        model.choose(item: FurnitureTestSupport.item(widthCm: 0))
        session.centerHit = Support.hit(.zero)

        model.placeAtScreenCenter()

        #expect(session.items.isEmpty)
        #expect(model.notice?.text == ARTryOnTexts.itemNotPlaceable)
    }

    @Test("each mode shows only its own items and keeps them")
    func switchingModes() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        Support.align(model, session)
        #expect(session.items.count == 2)

        model.setMode(.placeItem)
        #expect(session.items.isEmpty)
        #expect(session.markers.isEmpty)
        #expect(session.interaction == .none)
        model.choose(item: FurnitureTestSupport.item())
        session.centerHit = Support.hit(.zero)
        model.placeAtScreenCenter()
        let placedID = session.items.first?.id

        model.setMode(.wholeLayout)
        #expect(session.items.map(\.id) == [Support.sofaID, Support.tableID])
        #expect(session.selectedItemID == nil)
        #expect(session.interaction == .moveItems)

        model.setMode(.placeItem)
        #expect(session.items.map(\.id) == [placedID].compactMap { $0 })
        #expect(session.selectedItemID == placedID)
        #expect(!model.hasMovedItems)
    }

    // MARK: Selecting

    @Test("a tap selects an item, a tap on the floor clears the selection")
    func selecting() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        Support.align(model, session)

        session.send(.itemTapped(Support.tableID))
        let isSelected = await PerfVMSupport.waitUntil { model.selectedItemID == Support.tableID }
        #expect(isSelected)
        #expect(session.selectedItemID == Support.tableID)
        #expect(model.selectedItem?.name == "Table")

        model.select(itemID: UUID())
        #expect(model.selectedItemID == Support.tableID)

        session.send(.floorTapped(Support.hit(.zero)))
        let isCleared = await PerfVMSupport.waitUntil { model.selectedItemID == nil }
        #expect(isCleared)
        #expect(session.selectedItemID == nil)
    }

    // MARK: Moving

    @Test("a drag in the room comes back as the plan pose worked out by hand")
    func movedItem() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        Support.align(model, session)
        #expect(!model.canApplyToLayout)

        let pose = FurniturePose3D(position: SIMD3<Double>(1, 0, 0.5), yawRadians: .pi)
        session.send(.itemMoved(id: Support.sofaID, pose: pose))
        let isMoved = await PerfVMSupport.waitUntil { model.hasMovedItems }
        #expect(isMoved)

        // Minus the shift (1, 1): (0, -0.5). Turned back by pi / 2: (0.5, 0). Yaw pi - pi / 2.
        let moved = model.movedPlacementPoses()
        #expect(moved.count == 1)
        #expect(moved.first?.placementID == Support.sofaID)
        #expect(abs((moved.first?.position.x ?? 9) - 0.5) < Support.tolerance)
        #expect(abs((moved.first?.position.z ?? 9) - 0) < Support.tolerance)
        #expect(abs((moved.first?.rotationDegrees ?? 0) - 90) < 1e-6)
        #expect(model.movedItemCount == 1)
        #expect(model.canApplyToLayout)
        #expect(model.items.first { $0.id == Support.sofaID }?.pose == pose)
    }

    @Test("a locked item is shown but never moves and is never handed back")
    func lockedItem() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session, locked: [Support.sofaID])
        Support.align(model, session)
        let before = session.item(Support.sofaID)?.pose

        model.handle(.itemMoved(
            id: Support.sofaID, pose: FurniturePose3D(position: SIMD3<Double>(5, 0, 5), yawRadians: 1)
        ))
        model.select(itemID: Support.sofaID)
        model.nudgeSelected(right: 1, forward: 0)
        model.turnSelected(byDegrees: 45)

        #expect(!model.canMoveSelected)
        #expect(session.item(Support.sofaID)?.pose == before)
        #expect(model.movedPlacementPoses().isEmpty)
        #expect(!model.hasMovedItems)
    }

    @Test("unknown ids and broken poses are ignored")
    func brokenMoves() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        Support.align(model, session)

        model.handle(.itemMoved(id: UUID(), pose: FurniturePose3D(position: .zero, yawRadians: 0)))
        model.handle(.itemMoved(
            id: Support.sofaID,
            pose: FurniturePose3D(position: SIMD3<Double>(Double.nan, 0, 0), yawRadians: 0)
        ))

        #expect(!model.hasMovedItems)
    }

    @Test("the buttons move and turn the selected item as seen from the phone")
    func buttons() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        Support.align(model, session)

        // Nothing selected: nothing happens.
        model.nudgeSelected(right: 1, forward: 0)
        #expect(!model.hasMovedItems)

        model.select(itemID: Support.sofaID)
        // Looking along world -Z: forward is -Z.
        session.currentCameraPose = ARCameraPose(position: SIMD3<Double>(0, 1.5, 3), yawRadians: 0)
        model.nudgeSelected(right: 0, forward: ARTryOnViewModel.itemNudgeStepMeters)
        #expect(Support.isClose(session.item(Support.sofaID)?.pose, x: 1.5, y: 0, z: -0.05, yaw: .pi / 2))
        #expect(session.calls.last == .setPose(Support.sofaID))

        model.turnSelected(byDegrees: ARTryOnViewModel.itemTurnStepDegrees)
        let yaw = Double.pi / 2 + 5 * Double.pi / 180
        #expect(Support.isClose(session.item(Support.sofaID)?.pose, x: 1.5, y: 0, z: -0.05, yaw: yaw))
        #expect(model.movedItemCount == 1)
    }

    @Test("after applying nothing counts as moved and the items stay where they are")
    func applied() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        Support.align(model, session)
        model.select(itemID: Support.sofaID)
        model.nudgeSelected(right: 0.05, forward: 0)

        model.didApplyToLayout()

        #expect(!model.hasMovedItems)
        #expect(model.movedPlacementPoses().isEmpty)
        // A later adjustment starts from the applied position, not from the old one.
        model.nudgeAlignment(right: 0.02, forward: 0)
        #expect(Support.isClose(session.item(Support.sofaID)?.pose, x: 1.57, y: 0, z: 0, yaw: .pi / 2))
    }

    @Test("marking again keeps the moved items' places in the plan")
    func markingAgainKeepsMoves() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        Support.align(model, session)
        model.select(itemID: Support.sofaID)
        model.nudgeSelected(right: 0.05, forward: 0)
        let before = model.movedPlacementPoses()

        model.markAgain()
        #expect(session.items.isEmpty)
        #expect(!model.canApplyToLayout)
        Support.align(model, session)

        #expect(model.movedPlacementPoses() == before)
        #expect(Support.isClose(session.item(Support.sofaID)?.pose, x: 1.55, y: 0, z: 0, yaw: .pi / 2))
    }

    @Test("VoiceOver hears the selection and how many items moved")
    func cameraValue() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        Support.align(model, session)
        #expect(model.cameraAccessibilityValue == "Nothing selected, 0 of 2 items moved")

        model.select(itemID: Support.sofaID)
        model.nudgeSelected(right: 0.05, forward: 0)

        #expect(model.cameraAccessibilityValue == "Sofa selected, 1 of 2 items moved")
    }
}
