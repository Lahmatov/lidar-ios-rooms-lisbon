import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("PlanGeometry")
struct PlanGeometryTests {
    private let accuracy = 1e-9

    private let rectangle = [
        PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 3), PlanPoint(x: 0, z: 3),
    ]
    private let lShape = [
        PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 2),
        PlanPoint(x: 2, z: 2), PlanPoint(x: 2, z: 4), PlanPoint(x: 0, z: 4),
    ]

    private func planIsClose(_ a: PlanPoint, _ b: PlanPoint) -> Bool {
        abs(a.x - b.x) < accuracy && abs(a.z - b.z) < accuracy
    }

    // MARK: Area

    @Test("area and signed area of a rectangle")
    func rectangleArea() {
        #expect(abs(PlanGeometry.signedArea(of: rectangle) - 12) < accuracy)
        #expect(abs(PlanGeometry.area(of: rectangle) - 12) < accuracy)
    }

    @Test("reversing the winding flips the sign but not the area")
    func windingFlipsSign() {
        let reversed = Array(rectangle.reversed())

        #expect(abs(PlanGeometry.signedArea(of: reversed) + 12) < accuracy)
        #expect(abs(PlanGeometry.area(of: reversed) - 12) < accuracy)
    }

    @Test("area of an L-shape")
    func lShapeArea() {
        #expect(abs(PlanGeometry.area(of: lShape) - 12) < accuracy)
    }

    @Test("degenerate outlines have no area")
    func degenerateArea() {
        let line = [PlanPoint(x: 0, z: 0), PlanPoint(x: 2, z: 0), PlanPoint(x: 4, z: 0)]

        #expect(PlanGeometry.area(of: []) == 0)
        #expect(PlanGeometry.area(of: [PlanPoint(x: 1, z: 1)]) == 0)
        #expect(PlanGeometry.area(of: Array(rectangle.prefix(2))) == 0)
        #expect(abs(PlanGeometry.area(of: line)) < accuracy)
    }

    // MARK: Centroid

    @Test("centroid of a rectangle")
    func rectangleCentroid() throws {
        let centroid = try #require(PlanGeometry.centroid(of: rectangle))

        #expect(planIsClose(centroid, PlanPoint(x: 2, z: 1.5)))
    }

    @Test("centroid of an L-shape")
    func lShapeCentroid() throws {
        let centroid = try #require(PlanGeometry.centroid(of: lShape))

        #expect(planIsClose(centroid, PlanPoint(x: 20.0 / 12, z: 20.0 / 12)))
    }

    @Test("centroid falls back to the average for zero area")
    func centroidFallback() throws {
        let line = [PlanPoint(x: 0, z: 0), PlanPoint(x: 2, z: 0), PlanPoint(x: 4, z: 0)]

        let centroid = try #require(PlanGeometry.centroid(of: line))

        #expect(planIsClose(centroid, PlanPoint(x: 2, z: 0)))
    }

    @Test("centroid of an empty outline is nil")
    func centroidOfEmpty() {
        #expect(PlanGeometry.centroid(of: []) == nil)
    }

    // MARK: Contains

    @Test("contains finds points inside and outside a rectangle")
    func containsRectangle() {
        #expect(PlanGeometry.contains(PlanPoint(x: 2, z: 1.5), in: rectangle))
        #expect(!PlanGeometry.contains(PlanPoint(x: 5, z: 1), in: rectangle))
        #expect(!PlanGeometry.contains(PlanPoint(x: 2, z: -0.5), in: rectangle))
    }

    @Test("contains respects the notch of a concave outline")
    func containsConcave() {
        #expect(!PlanGeometry.contains(PlanPoint(x: 3, z: 3), in: lShape))
        #expect(PlanGeometry.contains(PlanPoint(x: 1, z: 3), in: lShape))
        #expect(PlanGeometry.contains(PlanPoint(x: 3, z: 1), in: lShape))
    }

    @Test("contains is false for fewer than three corners")
    func containsTooFewCorners() {
        let segment = [PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0)]

        #expect(!PlanGeometry.contains(PlanPoint(x: 2, z: 0), in: segment))
        #expect(!PlanGeometry.contains(PlanPoint(x: 2, z: 0), in: []))
    }

    // MARK: Directions

    @Test("direction is a unit vector")
    func directionIsUnit() throws {
        let direction = try #require(PlanGeometry.direction(from: .zero, to: PlanPoint(x: 3, z: 4)))

        #expect(planIsClose(direction, PlanPoint(x: 0.6, z: 0.8)))
    }

    @Test("direction of coincident points is nil")
    func directionOfCoincidentPoints() {
        let point = PlanPoint(x: 1, z: 1)

        #expect(PlanGeometry.direction(from: point, to: point) == nil)
    }

    @Test("normal follows the left/right convention")
    func normalConvention() {
        let east = PlanPoint(x: 1, z: 0)
        let south = PlanPoint(x: 0, z: 1)

        #expect(PlanGeometry.normal(of: east, side: .left) == PlanPoint(x: 0, z: -1))
        #expect(PlanGeometry.normal(of: east, side: .right) == PlanPoint(x: 0, z: 1))
        #expect(PlanGeometry.normal(of: south, side: .left) == PlanPoint(x: 1, z: 0))
        #expect(PlanGeometry.normal(of: south, side: .right) == PlanPoint(x: -1, z: 0))
    }

    // MARK: Rotation axes

    @Test("width and depth axes at 0 and 90 degrees")
    func axes() {
        let quarter = Double.pi / 2

        #expect(planIsClose(PlanGeometry.widthAxis(rotationRadians: 0), PlanPoint(x: 1, z: 0)))
        #expect(planIsClose(PlanGeometry.depthAxis(rotationRadians: 0), PlanPoint(x: 0, z: 1)))
        #expect(planIsClose(PlanGeometry.widthAxis(rotationRadians: quarter), PlanPoint(x: 0, z: -1)))
        #expect(planIsClose(PlanGeometry.depthAxis(rotationRadians: quarter), PlanPoint(x: 1, z: 0)))
    }

    @Test("rotationRadians(forWidthAxis:) inverts widthAxis", arguments: [0.0, 0.5, Double.pi / 2, -1.0, 3.0])
    func rotationInverse(angle: Double) {
        let axis = PlanGeometry.widthAxis(rotationRadians: angle)

        #expect(abs(PlanGeometry.rotationRadians(forWidthAxis: axis) - angle) < 1e-9)
    }

    @Test("rotationRadians(forWidthAxis:) is 0 for a zero vector")
    func rotationOfZeroVector() {
        #expect(PlanGeometry.rotationRadians(forWidthAxis: .zero) == 0)
    }

    // MARK: Segments

    @Test("closest point inside the segment")
    func closestInside() {
        let result = PlanGeometry.closestPoint(
            to: PlanPoint(x: 1, z: 2), onSegmentFrom: .zero, to: PlanPoint(x: 4, z: 0)
        )

        #expect(abs(result.fraction - 0.25) < accuracy)
        #expect(abs(result.distance - 2) < accuracy)
    }

    @Test("closest point is clamped at both ends")
    func closestClamped() {
        let end = PlanPoint(x: 4, z: 0)

        let before = PlanGeometry.closestPoint(to: PlanPoint(x: -3, z: 4), onSegmentFrom: .zero, to: end)
        let after = PlanGeometry.closestPoint(to: PlanPoint(x: 7, z: 4), onSegmentFrom: .zero, to: end)

        #expect(before.fraction == 0)
        #expect(abs(before.distance - 5) < accuracy)
        #expect(after.fraction == 1)
        #expect(abs(after.distance - 5) < accuracy)
    }

    @Test("closest point on a zero-length segment")
    func closestOnZeroLengthSegment() {
        let point = PlanPoint(x: 1, z: 1)

        let result = PlanGeometry.closestPoint(to: PlanPoint(x: 4, z: 5), onSegmentFrom: point, to: point)

        #expect(result.fraction == 0)
        #expect(abs(result.distance - 5) < accuracy)
    }

    @Test("point(atFraction:) interpolates and extrapolates")
    func pointAtFraction() {
        let end = PlanPoint(x: 4, z: 2)

        #expect(PlanGeometry.point(atFraction: 0, from: .zero, to: end) == .zero)
        #expect(PlanGeometry.point(atFraction: 1, from: .zero, to: end) == end)
        #expect(planIsClose(PlanGeometry.point(atFraction: 0.25, from: .zero, to: end), PlanPoint(x: 1, z: 0.5)))
        #expect(planIsClose(PlanGeometry.point(atFraction: 1.5, from: .zero, to: end), PlanPoint(x: 6, z: 3)))
    }

    // MARK: Bounds and formatting

    @Test("PlanBounds around points")
    func boundsAroundPoints() throws {
        let bounds = try #require(PlanBounds(points: lShape))

        #expect(bounds == PlanBounds(minX: 0, minZ: 0, maxX: 4, maxZ: 4))
        #expect(bounds.width == 4)
        #expect(bounds.depth == 4)
        #expect(bounds.center == PlanPoint(x: 2, z: 2))
    }

    @Test("PlanBounds of no points is nil")
    func boundsOfNothing() {
        #expect(PlanBounds(points: []) == nil)
    }

    @Test("area format uses one decimal and m²")
    func areaFormat() {
        let posix = Locale(identifier: "en_US_POSIX")

        #expect(PlanAreaFormat.string(squareMeters: 20.04, locale: posix) == "20.0 m²")
        #expect(PlanAreaFormat.string(squareMeters: 11.2, locale: posix) == "11.2 m²")
        #expect(PlanAreaFormat.string(squareMeters: 0, locale: posix) == "0.0 m²")
        #expect(PlanAreaFormat.string(squareMeters: 1234.5, locale: posix) == "1234.5 m²")
    }

    @Test("area format follows the locale's decimal separator")
    func areaFormatLocale() {
        let german = Locale(identifier: "de_DE")

        #expect(PlanAreaFormat.string(squareMeters: 20.04, locale: german) == "20,0 m²")
    }
}
