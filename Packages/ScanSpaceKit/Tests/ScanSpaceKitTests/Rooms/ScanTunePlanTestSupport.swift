import Foundation
@testable import ScanSpaceKit

// Fixtures for the floor plan clean-up tests (`ScanTunePlan*Tests`). Plans are built in
// metres with exact `Double` values, so results are compared with tight tolerances.

/// The room every fixture wall belongs to unless a test says otherwise.
let scanTunePlanRoomID = RoomTestIDs.id(1)

/// Rounding noise allowed when comparing geometry produced by the clean-up.
let scanTunePlanTolerance = 1e-9

func scanTunePlanWall(
    _ number: UInt8,
    _ start: PlanPoint,
    _ end: PlanPoint,
    roomID: UUID? = scanTunePlanRoomID,
    thickness: Double = 0.1,
    height: Double = 2.5
) -> FloorPlan.Wall {
    FloorPlan.Wall(id: RoomTestIDs.id(number), roomID: roomID, start: start, end: end, thickness: thickness, height: height)
}

/// `point` turned by `degrees` about `center` (maths convention in the x/z plane).
func scanTunePlanRotated(_ point: PlanPoint, about center: PlanPoint, degrees: Double) -> PlanPoint {
    let radians: Double = degrees * .pi / 180
    let offset = point - center
    let x: Double = offset.x * cos(radians) - offset.z * sin(radians)
    let z: Double = offset.x * sin(radians) + offset.z * cos(radians)
    return PlanPoint(x: center.x + x, z: center.z + z)
}

/// A wall from `start` to `end`, then turned by `degrees` about its midpoint (how
/// RoomPlan's slightly skewed walls look).
func scanTunePlanRotatedWall(
    _ number: UInt8,
    _ start: PlanPoint,
    _ end: PlanPoint,
    degrees: Double,
    roomID: UUID? = scanTunePlanRoomID
) -> FloorPlan.Wall {
    let midpoint = (start + end) * 0.5
    return scanTunePlanWall(
        number,
        scanTunePlanRotated(start, about: midpoint, degrees: degrees),
        scanTunePlanRotated(end, about: midpoint, degrees: degrees),
        roomID: roomID
    )
}

/// (0, 0), (width, 0), (width, depth), (0, depth).
func scanTunePlanRectangleCorners(width: Double, depth: Double) -> [PlanPoint] {
    [PlanPoint(x: 0, z: 0), PlanPoint(x: width, z: 0), PlanPoint(x: width, z: depth), PlanPoint(x: 0, z: depth)]
}

/// One wall per polygon edge (corner i to corner i + 1), numbered from `firstNumber`,
/// each turned about its midpoint by the matching entry of `degrees` (0 when missing).
func scanTunePlanPolygonWalls(
    corners: [PlanPoint],
    degrees: [Double] = [],
    firstNumber: UInt8 = 10
) -> [FloorPlan.Wall] {
    corners.indices.map { index in
        let next = corners[(index + 1) % corners.count]
        let turn = index < degrees.count ? degrees[index] : 0
        return scanTunePlanRotatedWall(firstNumber + UInt8(index), corners[index], next, degrees: turn)
    }
}

func scanTunePlanIsClose(_ a: PlanPoint, _ b: PlanPoint, tolerance: Double = scanTunePlanTolerance) -> Bool {
    PlanGeometry.distance(a, b) <= tolerance
}

/// Unit direction of the wall, `.zero` for a degenerate one.
func scanTunePlanDirection(_ wall: FloorPlan.Wall) -> PlanPoint {
    PlanGeometry.direction(from: wall.start, to: wall.end) ?? .zero
}

func scanTunePlanCross(_ a: PlanPoint, _ b: PlanPoint) -> Double {
    a.x * b.z - a.z * b.x
}

/// Every pair of walls is exactly parallel or perpendicular (up to rounding).
func scanTunePlanAreRightAngled(_ walls: [FloorPlan.Wall], tolerance: Double = scanTunePlanTolerance) -> Bool {
    let directions = walls.map(scanTunePlanDirection)
    return directions.allSatisfy { first in
        directions.allSatisfy { second in
            abs(scanTunePlanCross(first, second)) <= tolerance || abs(PlanGeometry.dot(first, second)) <= tolerance
        }
    }
}

/// Each wall ends where the next one (cyclically) starts.
func scanTunePlanIsClosedLoop(_ walls: [FloorPlan.Wall], tolerance: Double = scanTunePlanTolerance) -> Bool {
    walls.indices.allSatisfy { index in
        scanTunePlanIsClose(walls[index].end, walls[(index + 1) % walls.count].start, tolerance: tolerance)
    }
}

/// The furthest any endpoint of a wall that still exists moved, matched by id.
func scanTunePlanLargestWallShift(from original: FloorPlan, to cleaned: FloorPlan) -> Double {
    var largest = 0.0
    for wall in cleaned.walls {
        guard let before = original.wall(id: wall.id) else { continue }
        largest = Swift.max(largest, PlanGeometry.distance(before.start, wall.start))
        largest = Swift.max(largest, PlanGeometry.distance(before.end, wall.end))
    }
    return largest
}

/// Relative change of the area, `|after − before| / before`.
func scanTunePlanRelativeAreaChange(_ before: [PlanPoint], _ after: [PlanPoint]) -> Double {
    let original = PlanGeometry.area(of: before)
    guard original > 0 else { return .infinity }
    return abs(PlanGeometry.area(of: after) - original) / original
}

/// `true` when both ends of the span lie on `wall` (line and extent).
func scanTunePlanLiesOnWall(_ span: some PlanSpan, _ wall: FloorPlan.Wall, tolerance: Double = scanTunePlanTolerance) -> Bool {
    [span.start, span.end].allSatisfy { point in
        PlanGeometry.closestPoint(to: point, onSegmentFrom: wall.start, to: wall.end).distance <= tolerance
    }
}

func scanTunePlanProcess(
    _ plan: FloorPlan,
    settings: FloorPlanCleanupSettings = .default
) -> FloorPlanCleanupResult {
    FloorPlanPostProcessor(settings: settings).process(plan)
}

// MARK: - Seeded jitter

/// A tiny deterministic generator (64-bit LCG, Knuth's constants) so property tests give
/// the same plans on every run and machine.
struct ScanTunePlanLCG {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    /// Uniform in `0..<1`.
    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let mantissa = Double(state >> 11)
        let scale: Double = 9_007_199_254_740_992
        return mantissa / scale
    }

    mutating func uniform(_ range: ClosedRange<Double>) -> Double {
        let span: Double = range.upperBound - range.lowerBound
        return range.lowerBound + span * next()
    }
}

/// Limits of the random jitter applied to a rectangle, inside the clean-up's defaults.
struct ScanTunePlanJitter {
    var degrees: Double = 0.5
    var alongMeters: Double = 0.015
    var lateralMeters: Double = 0.005
}

/// A rectangular room of random size (2.5–4 m sides) turned by a random angle as a whole,
/// whose walls are each turned, shifted and lengthened or shortened at both ends by
/// random amounts within `jitter`; with a door in wall 10 and the room outline on the
/// exact corners.
func scanTunePlanJitteredRectangle(seed: UInt64, jitter: ScanTunePlanJitter = ScanTunePlanJitter()) -> FloorPlan {
    var random = ScanTunePlanLCG(seed: seed)
    let baseRadians: Double = random.uniform(-40...40) * .pi / 180
    let width = random.uniform(2.5...4)
    let depth = random.uniform(2.5...4)
    let axis = PlanPoint(x: cos(baseRadians), z: sin(baseRadians))
    let across = PlanPoint(x: -axis.z, z: axis.x)
    let corners = scanTunePlanRectangleCorners(width: width, depth: depth).map { axis * $0.x + across * $0.z }
    var walls: [FloorPlan.Wall] = []
    for index in corners.indices {
        let start = corners[index]
        let end = corners[(index + 1) % corners.count]
        let turn = random.uniform(-jitter.degrees...jitter.degrees)
        let startExtension = random.uniform(-jitter.alongMeters...jitter.alongMeters)
        let endExtension = random.uniform(-jitter.alongMeters...jitter.alongMeters)
        let lateral = random.uniform(-jitter.lateralMeters...jitter.lateralMeters)
        let direction = scanTunePlanRotated(scanTunePlanDirection(scanTunePlanWall(0, start, end)), about: .zero, degrees: turn)
        let normal = PlanPoint(x: -direction.z, z: direction.x)
        let midpoint = (start + end) * 0.5
        let halfLength: Double = PlanGeometry.distance(start, end) / 2
        let shiftedStart = midpoint - direction * (halfLength + startExtension) + normal * lateral
        let shiftedEnd = midpoint + direction * (halfLength + endExtension) + normal * lateral
        walls.append(scanTunePlanWall(10 + UInt8(index), shiftedStart, shiftedEnd))
    }
    let doorWall = walls[0]
    let door = FloorPlan.Door(
        id: RoomTestIDs.id(100),
        wallID: doorWall.id,
        start: PlanGeometry.point(atFraction: 0.3, from: doorWall.start, to: doorWall.end),
        end: PlanGeometry.point(atFraction: 0.55, from: doorWall.start, to: doorWall.end),
        height: 2.0
    )
    return FloorPlan(
        rooms: [FloorPlan.Room(id: scanTunePlanRoomID, name: "Jittered", polygon: corners)],
        walls: walls,
        doors: [door]
    )
}
