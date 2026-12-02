import Foundation
import simd
import Testing
@testable import ScanSpaceKit

@Suite("PolygonTriangulator")
struct PolygonTriangulatorTests {
    private struct UndirectedEdge: Hashable {
        var a: Int
        var b: Int
        init(_ first: Int, _ second: Int) {
            a = min(first, second)
            b = max(first, second)
        }
    }

    private static func polygonArea(_ ring: [SIMD2<Float>]) -> Double {
        var sum = 0.0
        for index in ring.indices {
            let p = ring[index]
            let q = ring[(index + 1) % ring.count]
            sum += Double(p.x) * Double(q.y) - Double(q.x) * Double(p.y)
        }
        return abs(sum) / 2
    }

    /// Triangulates and checks the invariants every result must satisfy: valid
    /// indices, CCW triangles, area equal to outer minus holes, and every ring edge
    /// used by exactly one triangle (what keeps the flat-base cap watertight).
    @discardableResult
    private func expectValidTriangulation(
        outer: [SIMD2<Float>],
        holes: [[SIMD2<Float>]] = []
    ) throws -> [Int] {
        let triangles = try #require(PolygonTriangulator.triangulate(outer: outer, holes: holes))
        let points = outer + holes.flatMap { $0 }
        #expect(triangles.count % 3 == 0)
        #expect(triangles.allSatisfy { $0 >= 0 && $0 < points.count })

        var base = 0
        while base + 2 < triangles.count {
            let area = MeshTestSupport.signedTriangleArea(points[triangles[base]], points[triangles[base + 1]], points[triangles[base + 2]])
            #expect(area >= 0, "triangle \(base / 3) is clockwise")
            base += 3
        }

        let expectedArea = Self.polygonArea(outer) - holes.reduce(0.0) { $0 + Self.polygonArea($1) }
        let area = MeshTestSupport.triangulatedArea(triangles, points: points)
        #expect(abs(area - expectedArea) <= max(expectedArea, 1) * 1e-5)

        var edgeUse: [UndirectedEdge: Int] = [:]
        base = 0
        while base + 2 < triangles.count {
            for k in 0..<3 {
                edgeUse[UndirectedEdge(triangles[base + k], triangles[base + (k + 1) % 3]), default: 0] += 1
            }
            base += 3
        }
        var ringOffset = 0
        for ring in [outer] + holes {
            for index in ring.indices {
                let edge = UndirectedEdge(ringOffset + index, ringOffset + (index + 1) % ring.count)
                #expect(edgeUse[edge] == 1, "ring edge \(edge.a)-\(edge.b) used \(edgeUse[edge] ?? 0) times")
            }
            ringOffset += ring.count
        }
        return triangles
    }

    // MARK: Simple polygons

    @Test func squareGivesTwoTriangles() throws {
        let triangles = try expectValidTriangulation(outer: [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])
        #expect(triangles.count == 6)
    }

    @Test func clockwiseInputIsAccepted() throws {
        try expectValidTriangulation(outer: [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)])
    }

    @Test func concaveLShape() throws {
        let triangles = try expectValidTriangulation(outer: [
            SIMD2(0, 0), SIMD2(2, 0), SIMD2(2, 1), SIMD2(1, 1), SIMD2(1, 2), SIMD2(0, 2),
        ])
        #expect(triangles.count == 4 * 3)
    }

    @Test func collinearPointsAreKept() throws {
        // A square with the midpoint of every side, like the cut outline of a cube.
        let triangles = try expectValidTriangulation(outer: [
            SIMD2(-1, -1), SIMD2(0, -1), SIMD2(1, -1), SIMD2(1, 0),
            SIMD2(1, 1), SIMD2(0, 1), SIMD2(-1, 1), SIMD2(-1, 0),
        ])
        #expect(triangles.count == 6 * 3)
        #expect(Set(triangles) == Set(0..<8))
    }

    @Test func concaveStar() throws {
        let outer: [SIMD2<Float>] = (0..<10).map { index in
            let angle = Float(index) * .pi / 5
            let radius: Float = index.isMultiple(of: 2) ? 2 : 1
            return SIMD2(radius * cos(angle), radius * sin(angle))
        }
        let triangles = try expectValidTriangulation(outer: outer)
        #expect(triangles.count == 8 * 3)
    }

    @Test func repeatedClosingPointIsTolerated() throws {
        let triangles = try #require(PolygonTriangulator.triangulate(outer: [
            SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1), SIMD2(0, 0),
        ]))
        #expect(triangles.count == 6)
        #expect(!triangles.contains(4))
    }

    // MARK: Holes

    @Test(arguments: [false, true])
    func squareWithSquareHole(holeClockwise: Bool) throws {
        let outer: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(4, 0), SIMD2(4, 4), SIMD2(0, 4)]
        var hole: [SIMD2<Float>] = [SIMD2(1, 1), SIMD2(3, 1), SIMD2(3, 3), SIMD2(1, 3)]
        if holeClockwise { hole.reverse() }
        let triangles = try expectValidTriangulation(outer: outer, holes: [hole])
        // n + 2h - 2 triangles for n vertices and h holes.
        #expect(triangles.count == 8 * 3)
    }

    @Test func twoHoles() throws {
        try expectValidTriangulation(
            outer: [SIMD2(0, 0), SIMD2(6, 0), SIMD2(6, 3), SIMD2(0, 3)],
            holes: [
                [SIMD2(1, 1), SIMD2(2, 1), SIMD2(2, 2), SIMD2(1, 2)],
                [SIMD2(4, 1), SIMD2(5, 1), SIMD2(5, 2), SIMD2(4, 2)],
            ]
        )
    }

    @Test func bridgeRayHittingAnOuterVertex() throws {
        // The ray from the hole's rightmost point (3, 2) hits the outer vertex (4, 2).
        try expectValidTriangulation(
            outer: [SIMD2(0, 0), SIMD2(4, 0), SIMD2(4, 2), SIMD2(4, 4), SIMD2(0, 4)],
            holes: [[SIMD2(1, 1), SIMD2(3, 2), SIMD2(1, 3)]]
        )
    }

    @Test func bridgeAvoidsReflexVertexBlockingTheHitEdge() throws {
        // The reflex spike (9, 3) hides the hit edge's endpoint (10, 0) from the hole;
        // the bridge has to go to the spike instead.
        try expectValidTriangulation(
            outer: [SIMD2(0, 0), SIMD2(6, 0), SIMD2(9, 3), SIMD2(10, 0), SIMD2(10, 10), SIMD2(0, 10)],
            holes: [[SIMD2(2, 4), SIMD2(4, 5), SIMD2(2, 6)]]
        )
    }

    @Test func zeroAreaHoleIsIgnored() throws {
        let triangles = try #require(PolygonTriangulator.triangulate(
            outer: [SIMD2(0, 0), SIMD2(4, 0), SIMD2(4, 4), SIMD2(0, 4)],
            holes: [[SIMD2(1, 1), SIMD2(2, 2), SIMD2(3, 3)]]
        ))
        #expect(triangles.count == 6)
    }

    // MARK: Refusals

    @Test func refusesDegenerateInput() {
        #expect(PolygonTriangulator.triangulate(outer: []) == nil)
        #expect(PolygonTriangulator.triangulate(outer: [SIMD2(0, 0), SIMD2(1, 0)]) == nil)
        #expect(PolygonTriangulator.triangulate(outer: [SIMD2(0, 0), SIMD2(1, 0), SIMD2(2, 0)]) == nil)
        #expect(PolygonTriangulator.triangulate(outer: [SIMD2(0, 0), SIMD2(0, 0), SIMD2(0, 0)]) == nil)
        #expect(PolygonTriangulator.triangulate(outer: [SIMD2(0, 0), SIMD2(.nan, 0), SIMD2(0, 1)]) == nil)
    }

    @Test func refusesHoleWithTooFewPointsOrOutsideTheOuterRing() {
        let square: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)]
        #expect(PolygonTriangulator.triangulate(outer: square, holes: [[SIMD2(0.5, 0.5), SIMD2(0.6, 0.5)]]) == nil)
        #expect(PolygonTriangulator.triangulate(outer: square, holes: [[SIMD2(5, 5), SIMD2(6, 5), SIMD2(6, 6)]]) == nil)
    }

    @Test func refusesTooManyVertices() {
        let count = PolygonTriangulator.maximumVertexCount + 1
        let circle: [SIMD2<Float>] = (0..<count).map { index in
            let angle = Float(index) / Float(count) * 2 * .pi
            return SIMD2(cos(angle), sin(angle))
        }
        #expect(PolygonTriangulator.triangulate(outer: circle) == nil)
    }

    @Test func earClippingGivesUpWhenTheStepBudgetRunsOut() throws {
        #expect(PolygonTriangulator.earClipIterationsPerVertex == 64)
        let square: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)]
        // No budget at all: refused instead of looping.
        #expect(PolygonTriangulator.triangulate(outer: square, holes: [], iterationsPerVertex: 0) == nil)
        // A square needs a single clipping step, well within one step per vertex.
        let triangles = try #require(PolygonTriangulator.triangulate(outer: square, holes: [], iterationsPerVertex: 1))
        #expect(triangles.count == 6)
        // Negative budgets are treated as zero rather than trapping.
        #expect(PolygonTriangulator.triangulate(outer: square, holes: [], iterationsPerVertex: -5) == nil)
    }

    @Test func defaultStepBudgetHandlesANoisyConcaveOutline() throws {
        // 400-point outline with alternating radii (very many reflex vertices), like a
        // noisy scan outline; must still triangulate under the default budget.
        let count = 400
        let outer: [SIMD2<Float>] = (0..<count).map { index in
            let angle = Float(index) / Float(count) * 2 * .pi
            let radius: Float = index.isMultiple(of: 2) ? 1 : 0.9
            return SIMD2(radius * cos(angle), radius * sin(angle))
        }
        let triangles = try expectValidTriangulation(outer: outer)
        #expect(triangles.count == (count - 2) * 3)
    }

    // MARK: contains

    @Test(arguments: [
        (SIMD2<Float>(0.5, 0.5), true),
        (SIMD2<Float>(1.5, 0.5), true),
        (SIMD2<Float>(1.5, 1.5), false), // in the L's notch
        (SIMD2<Float>(-1, 0.5), false),
        (SIMD2<Float>(3, 3), false),
    ])
    func containsUsesEvenOddRule(point: SIMD2<Float>, expected: Bool) {
        let lShape: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(2, 0), SIMD2(2, 1), SIMD2(1, 1), SIMD2(1, 2), SIMD2(0, 2)]
        #expect(PolygonTriangulator.contains(point, in: lShape) == expected)
    }

    @Test func containsIsFalseForDegeneratePolygons() {
        #expect(!PolygonTriangulator.contains(SIMD2(0, 0), in: [SIMD2(-1, -1), SIMD2(1, 1)]))
    }
}
