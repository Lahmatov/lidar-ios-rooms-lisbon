import CoreGraphics
import Foundation
import ScanSpaceKit

/// A straight line on screen, in view points.
struct PlanEditLine: Equatable, Sendable {
    var start: CGPoint
    var end: CGPoint
}

/// Where a label of the plan editor goes: its middle, its angle and the length of the
/// element it belongs to, in view points and radians.
struct PlanEditLabelPlacement: Equatable, Sendable {
    var anchor: CGPoint
    var angle: Double
    var elementLength: Double
}

/// The geometry the plan editor's layers draw: plan metres in, view points out. Pure, so
/// it is tested without a view.
enum PlanEditShapes {
    /// Walls narrower than this on screen are drawn this wide while they are marked, so
    /// the marks stay visible on a small plan.
    static let minimumMarkWidth: Double = 8

    // MARK: Bands

    /// The four corners of a wall or a door gap on screen, `thickness` metres wide and at
    /// least `minimumWidth` points; both ends are pushed outwards by half the width when
    /// `extendsEnds`. Empty for a line without a length or numbers that are not finite.
    static func band(
        from start: PlanPoint,
        to end: PlanPoint,
        thickness: Double,
        minimumWidth: Double = 0,
        extendsEnds: Bool = false,
        transform: PlanLayout.ViewTransform
    ) -> [CGPoint] {
        guard isFinite(start), isFinite(end),
              let direction = PlanGeometry.direction(from: start, to: end)
        else { return [] }
        let metres = thickness.isFinite ? Swift.max(thickness, 0) : 0
        let halfWidth = Swift.max(transform.length(metres), minimumWidth) / 2
        let normal = PlanGeometry.normal(of: direction, side: .left)
        let reach = extendsEnds ? halfWidth : 0
        let first = transform.viewPoint(start)
        let last = transform.viewPoint(end)
        func point(_ origin: CGPoint, along: Double, across: Double) -> CGPoint {
            CGPoint(
                x: Double(origin.x) + direction.x * along + normal.x * across,
                y: Double(origin.y) + direction.z * along + normal.z * across
            )
        }
        return [
            point(first, along: -reach, across: halfWidth),
            point(last, along: reach, across: halfWidth),
            point(last, along: reach, across: -halfWidth),
            point(first, along: -reach, across: -halfWidth),
        ]
    }

    /// Slanted lines across a band (`band(from:to:…)`), one every `spacing` points: the
    /// hatching of new walls.
    static func hatch(across band: [CGPoint], spacing: Double) -> [PlanEditLine] {
        guard band.count == 4, spacing > 0 else { return [] }
        let length = distance(band[0], band[1])
        let width = distance(band[0], band[3])
        guard length > 0, width > 0 else { return [] }
        let ux = Double(band[1].x - band[0].x) / length
        let uy = Double(band[1].y - band[0].y) / length
        let vx = Double(band[3].x - band[0].x) / width
        let vy = Double(band[3].y - band[0].y) / width
        // Every line runs at 45 degrees from one long side to the other.
        return stride(from: spacing / 2, to: length, by: spacing).map { offset in
            let far = Swift.min(offset + width, length)
            let depth = far - offset
            return PlanEditLine(
                start: CGPoint(x: Double(band[0].x) + ux * offset, y: Double(band[0].y) + uy * offset),
                end: CGPoint(
                    x: Double(band[0].x) + ux * far + vx * depth,
                    y: Double(band[0].y) + uy * far + vy * depth
                )
            )
        }
    }

    /// The two strokes of an upright cross mark centred on the element: demolished walls.
    static func cross(at center: CGPoint, side: Double) -> [PlanEditLine] {
        let half = side / 2
        let x = Double(center.x)
        let y = Double(center.y)
        return [
            PlanEditLine(start: CGPoint(x: x - half, y: y - half), end: CGPoint(x: x + half, y: y + half)),
            PlanEditLine(start: CGPoint(x: x - half, y: y + half), end: CGPoint(x: x + half, y: y - half)),
        ]
    }

    // MARK: Points

    /// A square of `side` points around a plan point: the corner handles.
    static func handle(at point: PlanPoint, side: Double, transform: PlanLayout.ViewTransform) -> CGRect {
        let center = transform.viewPoint(point)
        return CGRect(x: Double(center.x) - side / 2, y: Double(center.y) - side / 2, width: side, height: side)
    }

    /// A finger's reach of `points` on screen, in plan metres.
    static func tolerance(points: Double, transform: PlanLayout.ViewTransform) -> Double {
        guard transform.scale.isFinite, transform.scale > 0 else { return 0 }
        return points / transform.scale
    }

    /// The box around a line on screen, at least `minimumSide` points wide and high: the
    /// VoiceOver element of a wall or a door.
    static func accessibilityFrame(
        from start: PlanPoint, to end: PlanPoint, minimumSide: Double, transform: PlanLayout.ViewTransform
    ) -> CGRect {
        let first = transform.viewPoint(start)
        let last = transform.viewPoint(end)
        let width = Swift.max(abs(Double(last.x - first.x)), minimumSide)
        let height = Swift.max(abs(Double(last.y - first.y)), minimumSide)
        let centerX = Double(first.x + last.x) / 2
        let centerY = Double(first.y + last.y) / 2
        return CGRect(x: centerX - width / 2, y: centerY - height / 2, width: width, height: height)
    }

    // MARK: Labels

    /// Where the length of `start`–`end` is written: beside the middle, `gap` points from
    /// the wall's face, upright. The rule is the one `PlanLayout` places its own dimension
    /// labels with (outside the wall's room, on the left without a room), so the editor's
    /// label with the lock mark covers the plan's label of the same wall.
    /// - Parameters:
    ///   - wall: the wall the length belongs to; `nil` for any other distance.
    ///   - isInside: puts the label on the other side of the wall.
    static func labelPlacement(
        from start: PlanPoint,
        to end: PlanPoint,
        wall: FloorPlan.Wall?,
        in plan: FloorPlan,
        gap: Double,
        isInside: Bool = false,
        transform: PlanLayout.ViewTransform
    ) -> PlanEditLabelPlacement? {
        guard isFinite(start), isFinite(end), transform.scale > 0,
              let direction = PlanGeometry.direction(from: start, to: end)
        else { return nil }
        let left = PlanGeometry.normal(of: direction, side: .left)
        let outward = wall.map { outwardNormal(of: $0, left: left, in: plan) } ?? left
        let side = isInside ? outward * -1 : outward
        let thickness = wall?.thickness ?? 0
        let halfThickness = thickness.isFinite ? Swift.max(thickness, 0) / 2 : 0
        let middle = PlanPoint(x: (start.x + end.x) / 2, z: (start.z + end.z) / 2)
        return PlanEditLabelPlacement(
            anchor: transform.viewPoint(middle + side * (halfThickness + gap / transform.scale)),
            angle: uprightAngle(atan2(direction.z, direction.x)),
            elementLength: transform.length(PlanGeometry.distance(start, end))
        )
    }

    /// Whether a length is written. A text longer than its element would run into the
    /// neighbours', so it is left out, except for the selected wall and for locked walls,
    /// whose mark must never be missing.
    static func showsLabel(textWidth: Double, elementLength: Double, isImportant: Bool) -> Bool {
        isImportant || textWidth <= elementLength
    }

    /// How far (metres) beside a wall `outwardNormal` looks for the room.
    private static let sideProbeMeters: Double = 0.05

    private static func outwardNormal(of wall: FloorPlan.Wall, left: PlanPoint, in plan: FloorPlan) -> PlanPoint {
        guard let roomID = wall.roomID, let polygon = plan.room(id: roomID)?.polygon, polygon.count >= 3 else {
            return left
        }
        let probe = left * sideProbeMeters
        let leftInside = PlanGeometry.contains(wall.midpoint + probe, in: polygon)
        let rightInside = PlanGeometry.contains(wall.midpoint - probe, in: polygon)
        if leftInside != rightInside { return leftInside ? left * -1 : left }
        guard let centroid = PlanGeometry.centroid(of: polygon) else { return left }
        return PlanGeometry.dot(centroid - wall.midpoint, left) > 0 ? left * -1 : left
    }

    /// Turned by half a turn when the text would stand on its head; straight up or down
    /// reads from bottom to top.
    static func uprightAngle(_ radians: Double) -> Double {
        let quarterTurn = Double.pi / 2
        let tiny = 1e-9
        var angle = radians.remainder(dividingBy: 2 * Double.pi)
        if angle >= quarterTurn - tiny {
            angle -= Double.pi
        } else if angle < -quarterTurn - tiny {
            angle += Double.pi
        }
        return Swift.min(Swift.max(angle, -quarterTurn), quarterTurn)
    }

    // MARK: Helpers

    private static func isFinite(_ point: PlanPoint) -> Bool {
        point.x.isFinite && point.z.isFinite
    }

    private static func distance(_ first: CGPoint, _ second: CGPoint) -> Double {
        let dx = Double(second.x - first.x)
        let dy = Double(second.y - first.y)
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// Finds the wall a dimension belongs to: `PlanEditDimension` carries only its ends.
struct PlanEditWallLookup {
    private struct Key: Hashable {
        let start: PlanPoint
        let end: PlanPoint
    }

    private let walls: [Key: FloorPlan.Wall]

    init(plan: FloorPlan) {
        walls = Dictionary(
            plan.walls.map { (Key(start: $0.start, end: $0.end), $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    func wall(from start: PlanPoint, to end: PlanPoint) -> FloorPlan.Wall? {
        walls[Key(start: start, end: end)]
    }
}

/// Which haptic-worthy things a drag shows. Compared instead of whole previews.
struct PlanEditDragFeedback: Equatable, Sendable {
    var hasGuides = false
    var isRefused = false

    /// A tick when snapping starts and when the move starts to be refused, never per step
    /// of the finger (the rule of `PlanFeedbackHaptics`).
    static func shouldTick(from old: PlanEditDragFeedback, to new: PlanEditDragFeedback) -> Bool {
        (!old.hasGuides && new.hasGuides) || (!old.isRefused && new.isRefused)
    }
}
