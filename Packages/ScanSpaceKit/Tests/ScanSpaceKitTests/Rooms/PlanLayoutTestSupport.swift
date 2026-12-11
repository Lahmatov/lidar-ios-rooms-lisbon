import Foundation
@testable import ScanSpaceKit

/// Tolerance checks and hand-made plans for `PlanLayoutTests` and `PlanLayoutLabelTests`.
///
/// Layout values are view points (Double / CGFloat), so they are compared with a
/// tolerance, never exactly. Expected positions are written in plan metres and mapped with
/// the layout's own `transform`, so the tests do not depend on the exact fit.
enum PlanLayoutTestSupport {
    /// A thousandth of a point: far below anything visible.
    static let tolerance = 1e-3
    /// Number formatting must not depend on the machine running the tests.
    static let locale = Locale(identifier: "en_US_POSIX")
    /// A phone-like canvas.
    static let phoneSize = CGSize(width: 390, height: 600)

    // MARK: Tolerance checks

    static func isClose(_ a: Double, _ b: Double, tolerance: Double = PlanLayoutTestSupport.tolerance) -> Bool {
        abs(a - b) <= tolerance
    }

    static func isClose(_ a: CGPoint, _ b: CGPoint, tolerance: Double = PlanLayoutTestSupport.tolerance) -> Bool {
        isClose(Double(a.x), Double(b.x), tolerance: tolerance) && isClose(Double(a.y), Double(b.y), tolerance: tolerance)
    }

    static func isClose(_ a: PlanPoint, _ b: PlanPoint, tolerance: Double = PlanLayoutTestSupport.tolerance) -> Bool {
        isClose(a.x, b.x, tolerance: tolerance) && isClose(a.z, b.z, tolerance: tolerance)
    }

    /// `corners` are exactly `expected` (plan metres mapped through `transform`), in any order.
    static func hasCorners(
        _ corners: [CGPoint],
        _ expected: [PlanPoint],
        transform: PlanLayout.ViewTransform
    ) -> Bool {
        let mapped = expected.map(transform.viewPoint)
        return corners.count == mapped.count
            && mapped.allSatisfy { corner in corners.contains { isClose($0, corner) } }
    }

    /// The point on the arc at `angle` (radians, y-down view space).
    static func point(onArc arc: PlanLayout.DoorArc, at angle: Double) -> CGPoint {
        CGPoint(
            x: Double(arc.center.x) + arc.radius * cos(angle),
            y: Double(arc.center.y) + arc.radius * sin(angle)
        )
    }

    /// The angle swept by `Path.addArc(…, clockwise:)` from start to end, always positive,
    /// and the angle halfway along it. `clockwise == false` runs towards increasing angles
    /// (CoreGraphics maths convention), whatever that looks like on a y-down screen.
    static func sweep(of arc: PlanLayout.DoorArc) -> (sweep: Double, midAngle: Double) {
        let fullTurn = 2 * Double.pi
        let raw = arc.clockwise ? arc.startAngle - arc.endAngle : arc.endAngle - arc.startAngle
        let sweep = (raw.truncatingRemainder(dividingBy: fullTurn) + fullTurn).truncatingRemainder(dividingBy: fullTurn)
        let midAngle = arc.clockwise ? arc.startAngle - sweep / 2 : arc.startAngle + sweep / 2
        return (sweep, midAngle)
    }

    // MARK: Plans

    static func wall(
        _ number: UInt8,
        from start: PlanPoint,
        to end: PlanPoint,
        thickness: Double = 0.1,
        roomID: UUID? = nil
    ) -> FloorPlan.Wall {
        FloorPlan.Wall(id: RoomTestIDs.id(number), roomID: roomID, start: start, end: end, thickness: thickness, height: 2.5)
    }

    /// A plan with only the given walls (no rooms).
    static func planWithWalls(_ walls: [FloorPlan.Wall]) -> FloorPlan {
        FloorPlan(walls: walls)
    }

    /// A 4 m wall along +x at z = 0 with one 1 m door from (0, 0) to (1, 0).
    static func planWithDoor(swing: DoorSwing?) -> FloorPlan {
        let hostWall = wall(50, from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0), thickness: 0.2)
        let door = FloorPlan.Door(
            id: RoomTestIDs.id(51),
            wallID: hostWall.id,
            start: PlanPoint(x: 0, z: 0),
            end: PlanPoint(x: 1, z: 0),
            height: 2,
            swing: swing
        )
        return FloorPlan(walls: [hostWall], doors: [door])
    }

    /// A concave room whose centroid (≈ 1.18, 1.18) lies outside it: two 0.5 m wide arms
    /// along the top and the left edge of a 4 × 4 m square.
    static let thinLPolygon = [
        PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 0.5),
        PlanPoint(x: 0.5, z: 0.5), PlanPoint(x: 0.5, z: 4), PlanPoint(x: 0, z: 4),
    ]

    static func planWithThinLRoom() -> FloorPlan {
        let roomID = RoomTestIDs.id(60)
        let corners = thinLPolygon
        let walls = corners.indices.map { index in
            wall(
                UInt8(61 + index),
                from: corners[index],
                to: corners[(index + 1) % corners.count],
                roomID: roomID
            )
        }
        return FloorPlan(rooms: [FloorPlan.Room(id: roomID, name: "Hall", polygon: corners)], walls: walls)
    }

    static func layout(
        _ plan: FloorPlan,
        size: CGSize = PlanLayoutTestSupport.phoneSize,
        unit: LengthUnit = .cm,
        showsObjects: Bool = true,
        minimumLabelLength: Double = PlanLayout.defaultMinimumLabelLength
    ) -> PlanLayout {
        PlanLayout.make(
            plan: plan,
            size: size,
            unit: unit,
            locale: locale,
            showsObjects: showsObjects,
            minimumLabelLength: minimumLabelLength
        )
    }
}
