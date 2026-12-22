import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("FurnitureLayout")
struct FurnitureLayoutTests {
    typealias Support = LayoutUITestSupport

    private func layout() -> FurnitureLayout {
        let sofa = Support.sofa()
        return FurnitureLayout(name: "A", placements: [
            Support.placement(1, item: sofa, at: .zero),
            Support.placement(2, item: sofa, at: PlanPoint(x: 1, z: 1)),
        ])
    }

    @Test("a new layout is empty with the current schema version")
    func newLayout() {
        let empty = FurnitureLayout(name: "Empty")
        #expect(empty.isEmpty)
        #expect(empty.schemaVersion == FurnitureLayout.currentSchemaVersion)
        #expect(!layout().isEmpty)
    }

    @Test("placement(id:) finds a placement")
    func lookup() {
        #expect(layout().placement(id: RoomTestIDs.id(2))?.position == PlanPoint(x: 1, z: 1))
        #expect(layout().placement(id: UUID()) == nil)
    }

    @Test("replacing swaps the placement of the same id and keeps the order")
    func replacing() {
        var moved = Support.placement(1, item: Support.sofa(), at: PlanPoint(x: 3, z: 3), rotation: 45)
        moved.roomID = RoomTestIDs.room
        let result = layout().replacing(moved)
        #expect(result.placements.map(\.id) == [RoomTestIDs.id(1), RoomTestIDs.id(2)])
        #expect(result.placements[0] == moved)
        let unknown = Support.placement(9, item: Support.sofa(), at: .zero)
        #expect(layout().replacing(unknown) == layout())
    }

    @Test("adding puts the placement on top, removing drops it, the original is unchanged")
    func addingAndRemoving() {
        let original = layout()
        let extra = Support.placement(3, item: Support.table(), at: .zero)
        let added = original.adding(extra)
        #expect(added.placements.last == extra)
        #expect(original.placements.count == 2)
        #expect(added.removing(id: RoomTestIDs.id(1)).placements.map(\.id) == [RoomTestIDs.id(2), RoomTestIDs.id(3)])
        #expect(original.removing(id: UUID()) == original)
    }

    @Test("rotation in radians")
    func radians() {
        let placement = Support.placement(1, item: Support.sofa(), at: .zero, rotation: 180)
        #expect(Support.isClose(placement.rotationRadians, Double.pi))
    }

    @Test("a layout round-trips through JSON")
    func codable() throws {
        var original = layout()
        original.placements[0].roomID = RoomTestIDs.room
        let data = try JSONEncoder().encode(original)
        #expect(try JSONDecoder().decode(FurnitureLayout.self, from: data) == original)
    }
}
