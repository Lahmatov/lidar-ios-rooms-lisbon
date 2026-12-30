import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Layout history")
struct LayoutHistoryTests {
    private func undoLayout(_ x: Double) -> FurnitureLayout {
        FurnitureLayout(name: "A", placements: [
            FurniturePlacement(id: RoomTestIDs.id(1), itemID: RoomTestIDs.id(2), position: PlanPoint(x: x, z: 0)),
        ])
    }

    @Test("undo and redo walk back and forth through the recorded states")
    func undoRedoRoundTrip() {
        var history = LayoutHistory<Int>(limit: 10)
        #expect(!history.canUndo && !history.canRedo)
        history.record(1)
        history.record(2)
        #expect(history.undo(current: 3) == 2)
        #expect(history.undo(current: 2) == 1)
        #expect(history.undo(current: 1) == nil, "Nothing left to undo")
        #expect(history.canRedo)
        #expect(history.redo(current: 1) == 2)
        #expect(history.redo(current: 2) == 3)
        #expect(history.redo(current: 3) == nil)
        #expect(history.undoStack == [1, 2])
    }

    @Test("the oldest steps are dropped beyond the limit")
    func limit() {
        var history = LayoutHistory<Int>(limit: 3)
        for value in 1...5 { history.record(value) }
        #expect(history.undoStack == [3, 4, 5])
        var restored: [Int] = []
        var current = 6
        while let previous = history.undo(current: current) {
            restored.append(previous)
            current = previous
        }
        #expect(restored == [5, 4, 3])
        #expect(LayoutHistory<Int>(limit: -2).limit == 0)
    }

    @Test("a zero limit keeps nothing")
    func zeroLimit() {
        var history = LayoutHistory<Int>(limit: 0)
        history.record(1)
        #expect(!history.canUndo)
    }

    @Test("a new edit clears redo")
    func newEditClearsRedo() {
        var history = LayoutHistory<Int>(limit: 10)
        history.record(1)
        _ = history.undo(current: 2)
        #expect(history.canRedo)
        history.record(1)
        #expect(!history.canRedo)
        #expect(history.redoStack.isEmpty)
    }

    @Test("redo respects the limit too")
    func redoRespectsTheLimit() {
        var history = LayoutHistory<Int>(limit: 2)
        history.record(1)
        history.record(2)
        _ = history.undo(current: 3)
        history.record(9)
        _ = history.undo(current: 10)
        _ = history.redo(current: 9)
        #expect(history.undoStack.count <= 2)
    }

    @Test("clear forgets everything")
    func clear() {
        var history = LayoutHistory<Int>(limit: 10)
        history.record(1)
        _ = history.undo(current: 2)
        history.record(3)
        history.clear()
        #expect(history == LayoutHistory<Int>(limit: 10))
    }

    @Test("snapshots are immutable values")
    func snapshotsAreImmutable() {
        var history = LayoutHistory<FurnitureLayout>(limit: 5)
        var layout = undoLayout(1)
        history.record(layout)
        layout.placements[0].position = PlanPoint(x: 9, z: 9)
        layout.name = "Changed"
        let restored = history.undo(current: layout)
        #expect(restored == undoLayout(1))
        #expect(history.redoStack.last?.name == "Changed")
    }
}
