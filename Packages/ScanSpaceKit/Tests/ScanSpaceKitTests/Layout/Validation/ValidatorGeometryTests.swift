import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("ValidatorGeometry")
struct ValidatorGeometryTests {
    typealias Support = ValidatorKernelSupport
    typealias Geometry = ValidatorGeometry

    /// Polygons no function may use: empty, one point, two points, collinear, NaN, infinite.
    static let degeneratePolygons: [[PlanPoint]] = [
        [],
        [PlanPoint(x: 1, z: 1)],
        [PlanPoint(x: 0, z: 0), PlanPoint(x: 1, z: 0)],
        [PlanPoint(x: 0, z: 0), PlanPoint(x: 1, z: 0), PlanPoint(x: 2, z: 0)],
        [PlanPoint(x: 0, z: 0), PlanPoint(x: .nan, z: 0), PlanPoint(x: 1, z: 1), PlanPoint(x: 0, z: 1)],
        [PlanPoint(x: 0, z: 0), PlanPoint(x: 1, z: 0), PlanPoint(x: .infinity, z: 1), PlanPoint(x: 0, z: 1)],
    ]

    static let unitBox: [PlanPoint] = ValidatorKernelSupport.box(minX: 0, minZ: 0, maxX: 1, maxZ: 1)

    // MARK: Basics

    @Test("isFinite rejects NaN and infinite coordinates")
    func finitePoints() {
        #expect(Geometry.isFinite(Support.point(1, -2)))
        #expect(!Geometry.isFinite(Support.point(.nan, 0)))
        #expect(!Geometry.isFinite(Support.point(0, .infinity)))
        #expect(!Geometry.isFinite(Support.point(-.infinity, 0)))
    }

    @Test("a real rectangle is usable in either winding")
    func usableRectangle() {
        let rectangle = Support.rectangle(centerX: 1, centerZ: 1, width: 2, depth: 1, rotationDegrees: 30)

        #expect(Geometry.isUsable(rectangle))
        #expect(Geometry.isUsable(Array(rectangle.reversed())))
    }

    @Test("a polygon with a tiny area is not usable")
    func tinyAreaUnusable() {
        let sliver = Support.box(minX: 0, minZ: 0, maxX: 1e-4, maxZ: 1e-4)

        #expect(!Geometry.isUsable(sliver))
    }

    @Test("cross product of the unit axes")
    func crossProduct() {
        #expect(Geometry.cross(Support.point(1, 0), Support.point(0, 1)) == 1)
        #expect(Geometry.cross(Support.point(0, 1), Support.point(1, 0)) == -1)
        #expect(Geometry.cross(Support.point(2, 2), Support.point(1, 1)) == 0)
    }

    @Test("bounds of points, nil when empty or non-finite")
    func boundsOfPoints() throws {
        let points = [Support.point(1, 2), Support.point(-1, 5), Support.point(3, 0)]

        let bounds = try #require(Geometry.bounds(of: points))

        #expect(bounds == PlanBounds(minX: -1, minZ: 0, maxX: 3, maxZ: 5))
        #expect(Geometry.bounds(of: []) == nil)
        #expect(Geometry.bounds(of: [Support.point(0, 0), Support.point(.nan, 1)]) == nil)
        #expect(Geometry.bounds(of: [Support.point(0, 0), Support.point(1, .infinity)]) == nil)
    }

    // MARK: Distances to segments and boundaries

    @Test("point to segment distance before the start, after the end and in the middle", arguments: [
        (-1.0, 0.0, 1.0), (3.0, 0.0, 1.0), (1.0, 2.0, 2.0), (2.0, -1.5, 1.5), (0.5, 0.0, 0.0),
    ])
    func pointToSegment(x: Double, z: Double, expected: Double) {
        let distance = Geometry.distance(
            from: Support.point(x, z), toSegmentFrom: Support.point(0, 0), to: Support.point(2, 0)
        )

        #expect(Support.isClose(distance, expected))
    }

    @Test("point to a zero-length segment is the distance to its point")
    func pointToDegenerateSegment() {
        let distance = Geometry.distance(
            from: Support.point(1, 3), toSegmentFrom: Support.point(1, 1), to: Support.point(1, 1)
        )

        #expect(Support.isClose(distance, 2))
    }

    @Test("point to segment with non-finite input is infinite")
    func pointToSegmentNonFinite() {
        let origin = Support.point(0, 0)
        let end = Support.point(1, 0)

        #expect(Geometry.distance(from: Support.point(.nan, 0), toSegmentFrom: origin, to: end) == .infinity)
        #expect(Geometry.distance(from: origin, toSegmentFrom: Support.point(.infinity, 0), to: end) == .infinity)
    }

    @Test("distance to a polygon boundary from inside and outside")
    func distanceToBoundary() {
        let square = Support.box(minX: 0, minZ: 0, maxX: 2, maxZ: 2)

        #expect(Support.isClose(Geometry.distance(from: Support.point(1, 0.5), toBoundaryOf: square), 0.5))
        #expect(Support.isClose(Geometry.distance(from: Support.point(3, 1), toBoundaryOf: square), 1))
        #expect(Support.isClose(Geometry.distance(from: Support.point(2, 2), toBoundaryOf: square), 0))
    }

    @Test("distance to a boundary of fewer than two points is infinite")
    func distanceToTinyBoundary() {
        let point = Support.point(1, 1)
        let twoPoints = [Support.point(0, 0), Support.point(2, 0)]

        #expect(Geometry.distance(from: point, toBoundaryOf: []) == .infinity)
        #expect(Geometry.distance(from: point, toBoundaryOf: [Support.point(0, 0)]) == .infinity)
        #expect(Support.isClose(Geometry.distance(from: point, toBoundaryOf: twoPoints), 1))
        #expect(Geometry.distance(from: Support.point(.nan, 1), toBoundaryOf: Self.unitBox) == .infinity)
    }

    // MARK: Segment crossing

    @Test("an X of two segments crosses properly")
    func properCrossing() {
        let crosses = Geometry.segmentsCross(
            Support.point(0, 0), Support.point(2, 2), Support.point(0, 2), Support.point(2, 0)
        )

        #expect(crosses)
    }

    @Test("touching, shared endpoints, collinear and disjoint segments do not cross", arguments: [
        // T junction: the second segment starts on the first.
        [PlanPoint(x: 0, z: 0), PlanPoint(x: 2, z: 0), PlanPoint(x: 1, z: 0), PlanPoint(x: 1, z: 1)],
        // Shared endpoint.
        [PlanPoint(x: 0, z: 0), PlanPoint(x: 1, z: 1), PlanPoint(x: 1, z: 1), PlanPoint(x: 2, z: 0)],
        // Collinear and overlapping.
        [PlanPoint(x: 0, z: 0), PlanPoint(x: 2, z: 0), PlanPoint(x: 1, z: 0), PlanPoint(x: 3, z: 0)],
        // Parallel.
        [PlanPoint(x: 0, z: 0), PlanPoint(x: 2, z: 0), PlanPoint(x: 0, z: 1), PlanPoint(x: 2, z: 1)],
        // Disjoint.
        [PlanPoint(x: 0, z: 0), PlanPoint(x: 1, z: 1), PlanPoint(x: 3, z: 0), PlanPoint(x: 4, z: 1)],
        // Non-finite.
        [PlanPoint(x: 0, z: 0), PlanPoint(x: .nan, z: 2), PlanPoint(x: 0, z: 2), PlanPoint(x: 2, z: 0)],
    ])
    func noProperCrossing(points: [PlanPoint]) {
        let crosses = Geometry.segmentsCross(points[0], points[1], points[2], points[3])

        #expect(!crosses)
    }

    // MARK: Containment

    @Test("point in a convex polygon, boundary counts as inside, either winding")
    func pointInConvex() {
        let rotated = Support.rectangle(centerX: 0, centerZ: 0, width: 2, depth: 1, rotationDegrees: 30)

        for polygon in [Self.unitBox, Array(Self.unitBox.reversed())] {
            #expect(Geometry.contains(Support.point(0.5, 0.5), inConvex: polygon))
            #expect(Geometry.contains(Support.point(1, 0.5), inConvex: polygon))
            #expect(Geometry.contains(Support.point(0, 0), inConvex: polygon))
            #expect(!Geometry.contains(Support.point(1.5, 0.5), inConvex: polygon))
        }
        #expect(Geometry.contains(Support.point(0, 0), inConvex: rotated))
        #expect(!Geometry.contains(Support.point(0, 0.9), inConvex: rotated))
        #expect(!Geometry.contains(Support.point(.nan, 0.5), inConvex: Self.unitBox))
    }

    @Test("rectangle inside a rectangular outline")
    func rectangleInRectangle() {
        let room = Support.box(minX: 0, minZ: 0, maxX: 4, maxZ: 4)

        #expect(Geometry.contains(Support.box(minX: 1, minZ: 1, maxX: 2, maxZ: 2), in: room))
        #expect(!Geometry.contains(Support.box(minX: 3, minZ: 1, maxX: 5, maxZ: 2), in: room))
    }

    @Test("rectangle inside one arm of an L-shaped outline")
    func rectangleInLArm() {
        let inArm = Support.box(minX: 0.5, minZ: 0.5, maxX: 3.5, maxZ: 1.5)

        #expect(Geometry.contains(inArm, in: Support.lShape))
    }

    @Test("rectangle straddling the inner corner of an L is not contained")
    func rectangleStraddlingCorner() {
        let straddling = Support.box(minX: 1, minZ: 1, maxX: 3, maxZ: 3)

        #expect(!Geometry.contains(straddling, in: Support.lShape))
    }

    @Test("a strip with every corner inside an L but cutting across the inner corner is not contained")
    func stripAcrossInnerCorner() {
        let strip = Geometry.band(from: Support.point(3.5, 1), to: Support.point(1, 3.5), halfThickness: 0.1)

        #expect(strip.count == 4)
        #expect(strip.allSatisfy { PlanGeometry.contains($0, in: Support.lShape) })
        #expect(!Geometry.contains(strip, in: Support.lShape))
    }

    @Test("an item flush against a wall is contained after insetting by the tolerance")
    func flushAgainstWall() {
        let flush = Support.box(minX: 0, minZ: 0.5, maxX: 1, maxZ: 1.5)

        let inset = Geometry.insetRectangle(flush, by: 0.01)

        #expect(Geometry.contains(inset, in: Support.lShape))
    }

    // MARK: Overlap depth

    @Test("axis-aligned rectangles overlapping by half a metre")
    func overlapAxisAligned() {
        let a = Support.box(minX: 0, minZ: 0, maxX: 2, maxZ: 1)
        let b = Support.box(minX: 1.5, minZ: 0, maxX: 3, maxZ: 1)

        #expect(Support.isClose(Geometry.overlapDepth(a, b), 0.5))
        #expect(Support.isClose(Geometry.overlapDepth(b, a), 0.5))
        #expect(Support.isClose(Geometry.overlapDepth(a, Array(b.reversed())), 0.5))
    }

    @Test("axis-aligned rectangles touching exactly or apart have no overlap")
    func noOverlapAxisAligned() {
        let touching = Support.box(minX: 1, minZ: 0, maxX: 2, maxZ: 1)
        let apart = Support.box(minX: 1.5, minZ: 0, maxX: 2.5, maxZ: 1)

        #expect(Geometry.overlapDepth(Self.unitBox, touching) == 0)
        #expect(Geometry.overlapDepth(Self.unitBox, apart) == 0)
    }

    @Test("a 45° square penetrating a box has the known overlap depth")
    func overlapRotated() {
        let diamond = Support.rectangle(centerX: 0, centerZ: 0, width: 2, depth: 2, rotationDegrees: 45)
        let box = Support.box(minX: 1.2, minZ: -0.5, maxX: 2.2, maxZ: 0.5)
        let expected: Double = 2.0.squareRoot() - 1.2

        let depth = Geometry.overlapDepth(diamond, box)

        #expect(Support.isClose(depth, expected))
    }

    @Test("rotated shapes touching or apart have no overlap")
    func noOverlapRotated() {
        let diamond = Support.rectangle(centerX: 0, centerZ: 0, width: 2, depth: 2, rotationDegrees: 45)
        let vertexX: Double = 2.0.squareRoot()
        let touchingBox = Support.box(minX: vertexX, minZ: -0.5, maxX: vertexX + 1, maxZ: 0.5)
        let apartBox = Support.box(minX: 1.5, minZ: -0.5, maxX: 2.5, maxZ: 0.5)
        let first = Support.rectangle(centerX: 0, centerZ: 0, width: 1, depth: 1, rotationDegrees: 45)
        let axis = PlanGeometry.widthAxis(rotationRadians: Double.pi / 4)
        let second = Support.rectangle(centerX: axis.x, centerZ: axis.z, width: 1, depth: 1, rotationDegrees: 45)

        #expect(Geometry.overlapDepth(diamond, touchingBox) == 0)
        #expect(Geometry.overlapDepth(diamond, apartBox) == 0)
        #expect(Geometry.overlapDepth(first, second) == 0)
    }

    @Test("a shape nested inside another overlaps by the smallest projected overlap")
    func overlapContained() {
        let outer = Support.box(minX: 0, minZ: 0, maxX: 4, maxZ: 4)
        let inner = Support.box(minX: 1, minZ: 1, maxX: 2, maxZ: 2)

        #expect(Support.isClose(Geometry.overlapDepth(outer, inner), 1))
    }

    // MARK: Distance between polygons

    @Test("distance between parallel rectangles")
    func distanceParallel() {
        let other = Support.box(minX: 3, minZ: 0, maxX: 4, maxZ: 1)

        #expect(Support.isClose(Geometry.distance(between: Self.unitBox, and: other), 2))
    }

    @Test("distance between diagonal neighbours is corner to corner")
    func distanceDiagonal() {
        let other = Support.box(minX: 2, minZ: 2, maxX: 3, maxZ: 3)
        let expected: Double = 2.0.squareRoot()

        #expect(Support.isClose(Geometry.distance(between: Self.unitBox, and: other), expected))
    }

    @Test("distance from a box to a rotated square is vertex to edge")
    func distanceRotated() {
        let diamond = Support.rectangle(centerX: 3, centerZ: 0.5, width: 1, depth: 1, rotationDegrees: 45)
        let expected: Double = 2 - 0.5.squareRoot()

        #expect(Support.isClose(Geometry.distance(between: Self.unitBox, and: diamond), expected))
        #expect(Support.isClose(Geometry.distance(between: diamond, and: Self.unitBox), expected))
    }

    @Test("distance is zero when touching, overlapping or nested")
    func distanceZero() {
        let touching = Support.box(minX: 1, minZ: 0, maxX: 2, maxZ: 1)
        let overlapping = Support.box(minX: 0.5, minZ: 0.5, maxX: 2, maxZ: 2)
        let outer = Support.box(minX: -1, minZ: -1, maxX: 3, maxZ: 3)

        #expect(Support.isClose(Geometry.distance(between: Self.unitBox, and: touching), 0))
        #expect(Geometry.distance(between: Self.unitBox, and: overlapping) == 0)
        #expect(Geometry.distance(between: Self.unitBox, and: outer) == 0)
        #expect(Geometry.distance(between: outer, and: Self.unitBox) == 0)
    }

    // MARK: Builders

    @Test("rectangle along a segment towards a normal")
    func rectangleBuilder() {
        let corners = Geometry.rectangle(
            from: Support.point(0, 0), to: Support.point(2, 0), toward: Support.point(0, 1), depth: 0.5
        )

        let expected = [Support.point(0, 0), Support.point(2, 0), Support.point(2, 0.5), Support.point(0, 0.5)]
        #expect(Support.isClose(corners, expected))
    }

    @Test("rectangle with non-finite input is empty")
    func rectangleNonFinite() {
        let corners = Geometry.rectangle(
            from: Support.point(0, 0), to: Support.point(2, 0), toward: Support.point(0, 1), depth: .nan
        )

        #expect(corners.isEmpty)
    }

    @Test("band is centred on its segment")
    func bandCorners() {
        let corners = Geometry.band(from: Support.point(0, 0), to: Support.point(2, 0), halfThickness: 0.5)

        let expected = [Support.point(0, -0.5), Support.point(2, -0.5), Support.point(2, 0.5), Support.point(0, 0.5)]
        #expect(Support.isClose(corners, expected))
        #expect(Support.isClose(PlanGeometry.area(of: corners), 2))
    }

    @Test("band of a degenerate segment or bad thickness is empty")
    func bandDegenerate() {
        let point = Support.point(1, 1)

        #expect(Geometry.band(from: point, to: point, halfThickness: 0.5).isEmpty)
        #expect(Geometry.band(from: point, to: Support.point(.nan, 0), halfThickness: 0.5).isEmpty)
        #expect(Geometry.band(from: point, to: Support.point(2, 1), halfThickness: .infinity).isEmpty)
        #expect(Geometry.band(from: point, to: Support.point(2, 1), halfThickness: -1).isEmpty)
    }

    @Test("insetRectangle of a rotated rectangle shrinks both sides")
    func insetRotated() {
        let rectangle = Support.rectangle(centerX: 1, centerZ: -2, width: 2, depth: 1, rotationDegrees: 30)
        let expected = Support.rectangle(centerX: 1, centerZ: -2, width: 1.8, depth: 0.8, rotationDegrees: 30)

        let inset = Geometry.insetRectangle(rectangle, by: 0.1)

        #expect(Support.isClose(inset, expected))
    }

    @Test("insetRectangle of a too thin rectangle collapses to a sliver without inverting")
    func insetTooSmall() throws {
        let thin = Support.box(minX: -1, minZ: -0.05, maxX: 1, maxZ: 0.05)
        let sliver = Geometry.insetSliverWidth

        let inset = Geometry.insetRectangle(thin, by: 0.1)

        try #require(inset.count == 4)
        let expected = Support.box(minX: -0.9, minZ: -sliver / 2, maxX: 0.9, maxZ: sliver / 2)
        #expect(Support.isClose(inset, expected))
        let before = PlanGeometry.signedArea(of: thin)
        let after = PlanGeometry.signedArea(of: inset)
        #expect(before.sign == after.sign)
        #expect(Geometry.isUsable(inset))
    }

    @Test("insetRectangle by zero keeps the corners, bad input gives an empty result")
    func insetEdgeCases() {
        #expect(Support.isClose(Geometry.insetRectangle(Self.unitBox, by: 0), Self.unitBox))
        #expect(Geometry.insetRectangle(Self.unitBox, by: .nan).isEmpty)
        #expect(Geometry.insetRectangle(Array(Self.unitBox.prefix(3)), by: 0.1).isEmpty)
    }

    @Test("quarter-circle sector towards +z")
    func sectorPositive() throws {
        let center = Support.point(0, 0)

        let sector = Geometry.sector(center: center, from: Support.point(1, 0), to: Support.point(0, 1))

        try #require(sector.count == 10)
        #expect(sector[0] == center)
        #expect(Support.isClose(sector[1], Support.point(1, 0)))
        #expect(Support.isClose(sector[9], Support.point(0, 1)))
        let half: Double = 0.5.squareRoot()
        #expect(Support.isClose(sector[5], Support.point(half, half)))
        #expect(sector.dropFirst().allSatisfy { Support.isClose($0.magnitude, 1) })
    }

    @Test("quarter-circle sector towards −z sweeps the other way")
    func sectorNegative() throws {
        let center = Support.point(0, 0)

        let sector = Geometry.sector(center: center, from: Support.point(1, 0), to: Support.point(0, -1))

        try #require(sector.count == 10)
        let half: Double = 0.5.squareRoot()
        #expect(Support.isClose(sector[5], Support.point(half, -half)))
        #expect(Support.isClose(sector[9], Support.point(0, -1)))
        #expect(sector.dropFirst().allSatisfy { $0.z <= 1e-12 })
    }

    @Test("sector sweeps the shorter way across ±180°")
    func sectorAcrossPi() throws {
        let center = Support.point(0, 0)

        let sector = Geometry.sector(center: center, from: Support.point(-1, 0.1), to: Support.point(-1, -0.1))

        try #require(sector.count == 10)
        #expect(sector[5].x < -1)
        #expect(abs(sector[5].z) < 1e-9)
    }

    @Test("sector radius comes from the start point and segments are clamped")
    func sectorRadiusAndClamp() throws {
        let center = Support.point(1, 1)
        let from = Support.point(2, 1)
        let to = Support.point(1, 4)

        let sector = Geometry.sector(center: center, from: from, to: to)
        let single = Geometry.sector(center: center, from: from, to: to, segments: 0)
        let many = Geometry.sector(center: center, from: from, to: to, segments: 1_000)

        let last = try #require(sector.last)
        #expect(Support.isClose(last, Support.point(1, 2)))
        #expect(single.count == 3)
        #expect(many.count == 66)
    }

    @Test("sector of a zero radius or non-finite input is empty")
    func sectorDegenerate() {
        let center = Support.point(0, 0)

        #expect(Geometry.sector(center: center, from: center, to: Support.point(1, 0)).isEmpty)
        #expect(Geometry.sector(center: center, from: Support.point(1, 0), to: center).isEmpty)
        #expect(Geometry.sector(center: center, from: Support.point(.nan, 0), to: Support.point(0, 1)).isEmpty)
    }

    @Test("inward normal points to the interior side")
    func inwardNormal() throws {
        let start = Support.point(0, 0)
        let end = Support.point(2, 0)

        let below = try #require(Geometry.inwardNormal(ofSegmentFrom: start, to: end, toward: Support.point(1, 1)))
        let above = try #require(Geometry.inwardNormal(ofSegmentFrom: start, to: end, toward: Support.point(1, -1)))

        #expect(Support.isClose(below, Support.point(0, 1)))
        #expect(Support.isClose(above, Support.point(0, -1)))
    }

    @Test("inward normal is nil for a degenerate segment, an interior on the line or non-finite input")
    func inwardNormalDegenerate() {
        let start = Support.point(0, 0)

        #expect(Geometry.inwardNormal(ofSegmentFrom: start, to: start, toward: Support.point(1, 1)) == nil)
        #expect(Geometry.inwardNormal(ofSegmentFrom: start, to: Support.point(2, 0), toward: Support.point(5, 0)) == nil)
        #expect(Geometry.inwardNormal(ofSegmentFrom: start, to: Support.point(2, 0), toward: Support.point(1, .nan)) == nil)
    }

    // MARK: Neutral results for degenerate polygons

    @Test("degenerate polygons give the neutral result everywhere", arguments: ValidatorGeometryTests.degeneratePolygons)
    func degeneratePolygon(polygon: [PlanPoint]) {
        let box = Self.unitBox

        #expect(!Geometry.isUsable(polygon))
        #expect(Geometry.overlapDepth(polygon, box) == 0)
        #expect(Geometry.overlapDepth(box, polygon) == 0)
        #expect(Geometry.distance(between: polygon, and: box) == .infinity)
        #expect(Geometry.distance(between: box, and: polygon) == .infinity)
        #expect(!Geometry.contains(polygon, in: box))
        #expect(!Geometry.contains(box, in: polygon))
        #expect(!Geometry.contains(Support.point(0.5, 0.5), inConvex: polygon))
        #expect(Geometry.insetRectangle(polygon, by: 0.1).isEmpty)
    }
}
