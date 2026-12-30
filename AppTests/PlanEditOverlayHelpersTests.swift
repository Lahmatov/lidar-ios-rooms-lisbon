import CoreGraphics
import Foundation
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// Where the Edit Plan layers draw: plan metres to view points, marks and labels.
@Suite("Edit Plan overlay geometry")
struct PlanEditOverlayGeometryTests {
    /// 100 points per metre; the plan's origin is at (10, 20).
    private let transform = PlanLayout.ViewTransform(scale: 100, offset: CGPoint(x: 10, y: 20))
    private let roomID = UUID()

    /// A 4 x 3 m room whose top wall runs left to right (or back when `isReversed`).
    private func planWithTopWall(isReversed: Bool = false, hasRoom: Bool = true) -> (FloorPlan, FloorPlan.Wall) {
        let left = PlanPoint(x: 0, z: 0)
        let right = PlanPoint(x: 4, z: 0)
        let wall = FloorPlan.Wall(
            id: UUID(), roomID: hasRoom ? roomID : nil, start: isReversed ? right : left,
            end: isReversed ? left : right, thickness: 0.1, height: 2.5
        )
        let room = FloorPlan.Room(
            id: roomID, name: "Studio", polygon: [left, right, PlanPoint(x: 4, z: 3), PlanPoint(x: 0, z: 3)]
        )
        return (FloorPlan(rooms: [room], walls: [wall]), wall)
    }

    private func isClose(_ first: CGPoint, _ x: Double, _ y: Double) -> Bool {
        abs(Double(first.x) - x) < 1e-6 && abs(Double(first.y) - y) < 1e-6
    }

    // MARK: Bands

    @Test("a wall's band is as wide as the wall on screen")
    func band() throws {
        let band = PlanEditShapes.band(
            from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0), thickness: 0.1, transform: transform
        )
        try #require(band.count == 4)
        #expect(isClose(band[0], 10, 15))
        #expect(isClose(band[1], 410, 15))
        #expect(isClose(band[2], 410, 25))
        #expect(isClose(band[3], 10, 25))
    }

    @Test("a thin wall is marked at the minimum width, with extended ends when asked")
    func minimumBand() throws {
        let band = PlanEditShapes.band(
            from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0), thickness: 0.01, minimumWidth: 8,
            extendsEnds: true, transform: transform
        )
        try #require(band.count == 4)
        #expect(isClose(band[0], 6, 16))
        #expect(isClose(band[2], 414, 24))
    }

    @Test("a line without a length and numbers that are not finite give no band")
    func unusableBand() {
        let point = PlanPoint(x: 1, z: 1)
        let broken = PlanPoint(x: Double.nan, z: 0)
        let empty = PlanEditShapes.band(from: point, to: point, thickness: 0.1, transform: transform)
        let invalid = PlanEditShapes.band(from: broken, to: point, thickness: 0.1, transform: transform)
        #expect(empty.isEmpty)
        #expect(invalid.isEmpty)
    }

    @Test("new walls are hatched with slanted lines that stay inside the band")
    func hatch() throws {
        let band = [CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 0), CGPoint(x: 20, y: 10), CGPoint(x: 0, y: 10)]
        let lines = PlanEditShapes.hatch(across: band, spacing: 10)
        try #require(lines.count == 2)
        #expect(isClose(lines[0].start, 5, 0))
        #expect(isClose(lines[0].end, 15, 10))
        #expect(isClose(lines[1].start, 15, 0))
        #expect(isClose(lines[1].end, 20, 5))
        let withoutBand = PlanEditShapes.hatch(across: [], spacing: 10)
        let withoutSpacing = PlanEditShapes.hatch(across: band, spacing: 0)
        #expect(withoutBand.isEmpty)
        #expect(withoutSpacing.isEmpty)
    }

    @Test("a demolished wall's cross has two strokes around its middle")
    func cross() throws {
        let lines = PlanEditShapes.cross(at: CGPoint(x: 10, y: 10), side: 4)
        try #require(lines.count == 2)
        #expect(isClose(lines[0].start, 8, 8))
        #expect(isClose(lines[0].end, 12, 12))
        #expect(isClose(lines[1].start, 8, 12))
        #expect(isClose(lines[1].end, 12, 8))
    }

    // MARK: Points

    @Test("a corner handle is centred on its corner")
    func handle() {
        let handle = PlanEditShapes.handle(at: PlanPoint(x: 1, z: 1), side: 14, transform: transform)
        #expect(isClose(handle.origin, 103, 113))
        #expect(handle.width == 14)
        #expect(handle.height == 14)
    }

    @Test("a finger's reach shrinks in metres as the plan gets larger on screen")
    func tolerance() {
        let reach = PlanEditShapes.tolerance(points: 22, transform: transform)
        let broken = PlanEditShapes.tolerance(points: 22, transform: PlanLayout.ViewTransform(scale: 0, offset: .zero))
        #expect(abs(reach - 0.22) < 1e-9)
        #expect(broken == 0.0)
    }

    @Test("the VoiceOver frame of a thin wall is at least the minimum high")
    func accessibilityFrame() {
        let frame = PlanEditShapes.accessibilityFrame(
            from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0), minimumSide: 24, transform: transform
        )
        #expect(isClose(frame.origin, 10, 8))
        #expect(abs(Double(frame.width) - 400) < 1e-6)
        #expect(abs(Double(frame.height) - 24) < 1e-6)
    }

    // MARK: Labels

    @Test("a wall's length stands outside its room, whichever way the wall runs", arguments: [false, true])
    func labelOutside(isReversed: Bool) throws {
        let (plan, wall) = planWithTopWall(isReversed: isReversed)
        let placement = try #require(PlanEditShapes.labelPlacement(
            from: wall.start, to: wall.end, wall: wall, in: plan, gap: 12, transform: transform
        ))
        // The middle (210, 20), up by half the thickness (5) and the gap (12).
        #expect(isClose(placement.anchor, 210, 3))
        #expect(abs(placement.angle) < 1e-9)
        #expect(abs(placement.elementLength - 400) < 1e-6)
    }

    @Test("the before/after word stands on the other side of the wall")
    func labelInside() throws {
        let (plan, wall) = planWithTopWall()
        let placement = try #require(PlanEditShapes.labelPlacement(
            from: wall.start, to: wall.end, wall: wall, in: plan, gap: 12, isInside: true, transform: transform
        ))
        #expect(isClose(placement.anchor, 210, 37))
    }

    @Test("a wall without a room and a free distance use the left side")
    func labelWithoutRoom() throws {
        let (plan, wall) = planWithTopWall(hasRoom: false)
        let free = try #require(PlanEditShapes.labelPlacement(
            from: wall.start, to: wall.end, wall: wall, in: plan, gap: 12, transform: transform
        ))
        let distance = try #require(PlanEditShapes.labelPlacement(
            from: wall.start, to: wall.end, wall: nil, in: plan, gap: 12, transform: transform
        ))
        #expect(isClose(free.anchor, 210, 3))
        #expect(isClose(distance.anchor, 210, 8))
    }

    @Test("labels never stand on their head")
    func uprightAngle() {
        let quarter = Double.pi / 2
        #expect(abs(PlanEditShapes.uprightAngle(Double.pi)) < 1e-9)
        #expect(abs(PlanEditShapes.uprightAngle(quarter) + quarter) < 1e-9)
        #expect(abs(PlanEditShapes.uprightAngle(-quarter) + quarter) < 1e-9)
        #expect(abs(PlanEditShapes.uprightAngle(0.3) - 0.3) < 1e-9)
        #expect(abs(PlanEditShapes.uprightAngle(3) - (3 - Double.pi)) < 1e-9)
    }

    @Test("a length that does not fit is left out unless its wall is selected or locked")
    func labelFit() {
        #expect(PlanEditShapes.showsLabel(textWidth: 40, elementLength: 40, isImportant: false))
        #expect(!PlanEditShapes.showsLabel(textWidth: 41, elementLength: 40, isImportant: false))
        #expect(PlanEditShapes.showsLabel(textWidth: 41, elementLength: 40, isImportant: true))
    }

    @Test("a length finds its wall by both ends")
    func wallLookup() {
        let (plan, wall) = planWithTopWall()
        let lookup = PlanEditWallLookup(plan: plan)
        #expect(lookup.wall(from: wall.start, to: wall.end)?.id == wall.id)
        #expect(lookup.wall(from: wall.end, to: wall.start) == nil)
        #expect(PlanEditWallLookup(plan: FloorPlan()).wall(from: wall.start, to: wall.end) == nil)
    }

    @Test("a selected corner also marks its wall's length")
    func selectedWall() {
        let (_, wall) = planWithTopWall()
        #expect(PlanEditStaticLayer.isSelected(wall, by: .wall(wall.id)))
        #expect(PlanEditStaticLayer.isSelected(wall, by: .corner(wallID: wall.id, end: .end)))
        #expect(!PlanEditStaticLayer.isSelected(wall, by: .wall(UUID())))
        #expect(!PlanEditStaticLayer.isSelected(wall, by: nil))
        #expect(!PlanEditStaticLayer.isSelected(nil, by: .wall(wall.id)))
    }
}

/// The texts and small rules of the Edit Plan screens.
@Suite("Edit Plan texts and rules")
struct PlanEditScreenRulesTests {
    @Test("the legend has one line per kind of wall works, with the number of walls")
    func legend() {
        let none = PlanChangeLegend.rows(demolishedCount: 0, newCount: 0)
        let both = PlanChangeLegend.rows(demolishedCount: 1, newCount: 2)
        #expect(none.isEmpty)
        #expect(both.map { $0.text } == [
            "Demolished: 1 wall, marked on the scanned plan",
            "New: 2 walls, marked on the edited plan",
        ])
        #expect(both.map { $0.mark } == [.demolished, .new])
        #expect(both.map { $0.id } == ["Demolished", "New"])
    }

    @Test("a tick when snapping starts and when the move starts to be refused, not per step")
    func haptics() {
        let still = PlanEditDragFeedback()
        let snapped = PlanEditDragFeedback(hasGuides: true, isRefused: false)
        let refused = PlanEditDragFeedback(hasGuides: true, isRefused: true)
        #expect(PlanEditDragFeedback.shouldTick(from: still, to: snapped))
        #expect(PlanEditDragFeedback.shouldTick(from: snapped, to: refused))
        #expect(!PlanEditDragFeedback.shouldTick(from: snapped, to: snapped))
        #expect(!PlanEditDragFeedback.shouldTick(from: refused, to: still))
    }

    @Test("each nudge moves one step along one screen axis")
    func nudges() {
        let steps = Dictionary(uniqueKeysWithValues: PlanEditNudge.allCases.map { ($0, [$0.dx, $0.dz]) })
        #expect(steps == [.left: [-1, 0], .up: [0, -1], .down: [0, 1], .right: [1, 0]])
    }

    @Test("VoiceOver names the actions by what they will do")
    func accessibilityTexts() {
        #expect(PlanEditAccessibility.lockAction(isLocked: false) == "Lock length")
        #expect(PlanEditAccessibility.lockAction(isLocked: true) == "Unlock length")
        #expect(PlanEditAccessibility.cornerAction(.start) == "Select start corner")
        #expect(PlanEditAccessibility.cornerAction(.end) == "Select end corner")
        #expect(PlanEditAccessibility.hint(isSelected: false).hasPrefix("Double-tap to select."))
        #expect(!PlanEditAccessibility.hint(isSelected: true).contains("Double-tap"))
    }

    @Test("the drawing's label says which plan is shown and whether it is edited")
    func planLabel() {
        let plain = PlanEditScreenText.planLabel(scanName: "Studio", isEditing: false, showsScan: false)
        let editing = PlanEditScreenText.planLabel(scanName: "Studio", isEditing: true, showsScan: false)
        let scan = PlanEditScreenText.planLabel(scanName: "Studio", isEditing: true, showsScan: true)
        #expect(plain == "2D plan of Studio")
        #expect(editing == "2D plan of Studio, editing")
        #expect(scan == "Scanned 2D plan of Studio")
        #expect(PlanEditScreenText.hint(toolHint: "Tap a wall.", showsScan: false) == "Tap a wall.")
        #expect(PlanEditScreenText.hint(toolHint: "Tap a wall.", showsScan: true) == PlanEditScreenText.comparingHint)
    }

    @Test("the plan gives up height for the tools, and more for the keyboard")
    func viewerHeight() {
        let normal = RoomViewerHeight.share(isEditing: false, isTyping: false, isAccessibilitySize: false)
        let large = RoomViewerHeight.share(isEditing: false, isTyping: false, isAccessibilitySize: true)
        let editing = RoomViewerHeight.share(isEditing: true, isTyping: false, isAccessibilitySize: false)
        let typing = RoomViewerHeight.share(isEditing: true, isTyping: true, isAccessibilitySize: false)
        #expect(normal == 0.5)
        #expect(large == 0.35)
        #expect(editing < normal)
        #expect(typing < editing)
    }
}
