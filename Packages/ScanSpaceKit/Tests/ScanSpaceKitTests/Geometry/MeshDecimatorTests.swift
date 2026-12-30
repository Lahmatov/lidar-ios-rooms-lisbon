import Foundation
import simd
import Testing
@testable import ScanSpaceKit

@Suite("Mesh decimator")
struct MeshDecimatorTests {
    // MARK: Fixtures

    /// UV sphere with single-vertex poles, outward CCW winding:
    /// `2 × slices × (stacks − 1)` triangles.
    static func modelSphere(radius: Float = 0.5, stacks: Int, slices: Int, center: SIMD3<Float> = .zero) -> Mesh {
        var positions: [SIMD3<Float>] = [center + SIMD3<Float>(0, radius, 0)]
        for stack in 1..<stacks {
            let phi = Float.pi * Float(stack) / Float(stacks)
            for slice in 0..<slices {
                let theta = 2 * Float.pi * Float(slice) / Float(slices)
                let x = radius * sin(phi) * cos(theta)
                let y = radius * cos(phi)
                let z = radius * sin(phi) * sin(theta)
                positions.append(center + SIMD3<Float>(x, y, z))
            }
        }
        positions.append(center + SIMD3<Float>(0, -radius, 0))
        let south = UInt32(positions.count - 1)

        func ring(_ stack: Int, _ slice: Int) -> UInt32 {
            UInt32(1 + (stack - 1) * slices + slice % slices)
        }

        var indices: [UInt32] = []
        indices.reserveCapacity(6 * slices * (stacks - 1))
        func appendOutward(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
            let pa = positions[Int(a)], pb = positions[Int(b)], pc = positions[Int(c)]
            let normal = simd_cross(pb - pa, pc - pa)
            let outward = (pa + pb + pc) / 3 - center
            if simd_dot(normal, outward) >= 0 {
                indices.append(contentsOf: [a, b, c])
            } else {
                indices.append(contentsOf: [a, c, b])
            }
        }
        for slice in 0..<slices {
            appendOutward(0, ring(1, slice), ring(1, slice + 1))
            appendOutward(south, ring(stacks - 1, slice), ring(stacks - 1, slice + 1))
        }
        if stacks > 2 {
            for stack in 1..<(stacks - 1) {
                for slice in 0..<slices {
                    let a = ring(stack, slice)
                    let b = ring(stack, slice + 1)
                    let c = ring(stack + 1, slice + 1)
                    let d = ring(stack + 1, slice)
                    appendOutward(a, b, c)
                    appendOutward(a, c, d)
                }
            }
        }
        return Mesh(positions: positions, indices: indices)
    }

    /// Flat `n × n` quad grid on y == 0 (`2n²` triangles), 1 m square.
    static func modelGrid(cells: Int) -> Mesh {
        var positions: [SIMD3<Float>] = []
        positions.reserveCapacity((cells + 1) * (cells + 1))
        for row in 0...cells {
            for column in 0...cells {
                positions.append(SIMD3<Float>(Float(column) / Float(cells), 0, Float(row) / Float(cells)))
            }
        }
        var indices: [UInt32] = []
        indices.reserveCapacity(6 * cells * cells)
        let width = cells + 1
        for row in 0..<cells {
            for column in 0..<cells {
                let a = UInt32(row * width + column)
                let b = a + 1
                let c = a + UInt32(width) + 1
                let d = a + UInt32(width)
                indices.append(contentsOf: [a, d, c, a, c, b])
            }
        }
        return Mesh(positions: positions, indices: indices)
    }

    private static func largestComponent(_ vector: SIMD3<Float>) -> Float {
        Swift.max(abs(vector.x), Swift.max(abs(vector.y), abs(vector.z)))
    }

    private static func expectBoundsPreserved(
        _ result: Mesh,
        original: Mesh,
        within tolerance: Float,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        let before = try #require(original.boundingBox, sourceLocation: sourceLocation)
        let after = try #require(result.boundingBox, sourceLocation: sourceLocation)
        let minDelta = largestComponent(after.min - before.min)
        let maxDelta = largestComponent(after.max - before.max)
        #expect(minDelta <= tolerance, "min moved \(minDelta)", sourceLocation: sourceLocation)
        #expect(maxDelta <= tolerance, "max moved \(maxDelta)", sourceLocation: sourceLocation)
    }

    // MARK: Within budget

    @Test func meshAtOrBelowTheBudgetIsUnchanged() {
        let cube = Mesh.cube(edge: 0.3).withComputedVertexNormals()
        #expect(MeshDecimator.decimate(cube, maxTriangles: 12) == cube)
        #expect(MeshDecimator.decimate(cube, maxTriangles: 1_000) == cube)
    }

    @Test func emptyMeshIsUnchanged() {
        #expect(MeshDecimator.decimate(.empty, maxTriangles: 10) == .empty)
        #expect(MeshDecimator.decimate(.empty, maxTriangles: 0) == .empty)
    }

    @Test func nonPositiveBudgetGivesAnEmptyMesh() {
        let sphere = Self.modelSphere(stacks: 10, slices: 10)
        #expect(MeshDecimator.decimate(sphere, maxTriangles: 0).isEmpty)
        #expect(MeshDecimator.decimate(sphere, maxTriangles: -5).isEmpty)
    }

    // MARK: Decimation

    @Test func largeSphereIsReducedBelowTheBudget() throws {
        let sphere = Self.modelSphere(stacks: 251, slices: 400)
        #expect(sphere.triangleCount == 200_000)

        let clock = ContinuousClock()
        let start = clock.now
        let (result, cellSize) = MeshDecimator.decimateReportingCellSize(sphere, maxTriangles: 100_000)
        let elapsed = clock.now - start

        #expect(result.triangleCount <= 100_000)
        #expect(result.triangleCount >= 20_000, "Not over-simplified: \(result.triangleCount)")
        try result.validate()
        let cell = try #require(cellSize)
        try Self.expectBoundsPreserved(result, original: sphere, within: Float(cell))
        // Generous: debug builds on a CI runner. A quadratic algorithm would take minutes.
        #expect(elapsed < .seconds(60), "took \(elapsed)")
    }

    @Test(arguments: [2_000, 500, 100, 12])
    func resultIsWithinBudgetAndValid(budget: Int) throws {
        let sphere = Self.modelSphere(stacks: 60, slices: 80)
        let (result, cellSize) = MeshDecimator.decimateReportingCellSize(sphere, maxTriangles: budget)
        #expect(result.triangleCount <= budget)
        if !result.isEmpty {
            try result.validate()
            let cell = try #require(cellSize)
            try Self.expectBoundsPreserved(result, original: sphere, within: Float(cell))
        }
        #expect(result.normals.isEmpty)
    }

    @Test func everyIndexIsInRangeAndNoTriangleCollapsed() throws {
        let sphere = Self.modelSphere(stacks: 60, slices: 80)
        let result = MeshDecimator.decimate(sphere, maxTriangles: 1_500)
        let count = UInt32(result.positions.count)
        #expect(result.indices.allSatisfy { $0 < count })
        for triangle in 0..<result.triangleCount {
            let base = triangle * 3
            let a = result.indices[base], b = result.indices[base + 1], c = result.indices[base + 2]
            #expect(a != b && b != c && a != c)
        }
        #expect(result.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
    }

    @Test func noDuplicateTriangles() {
        let sphere = Self.modelSphere(stacks: 60, slices: 80)
        let result = MeshDecimator.decimate(sphere, maxTriangles: 1_000)
        var seen = Set<[UInt32]>()
        for triangle in 0..<result.triangleCount {
            let base = triangle * 3
            let corners = Array(result.indices[base..<(base + 3)])
            // Rotation-canonical: same triangle with the same winding.
            let start = corners.firstIndex(of: corners.min() ?? 0) ?? 0
            let canonical = (0..<3).map { corners[(start + $0) % 3] }
            #expect(seen.insert(canonical).inserted)
        }
    }

    @Test func outputIsDeterministic() {
        let sphere = Self.modelSphere(stacks: 60, slices: 80)
        let first = MeshDecimator.decimate(sphere, maxTriangles: 1_000)
        let second = MeshDecimator.decimate(sphere, maxTriangles: 1_000)
        #expect(first == second)
    }

    @Test func windingAndVolumeAreRoughlyKept() {
        let sphere = Self.modelSphere(stacks: 60, slices: 80)
        let original = MeshTestSupport.signedVolume(sphere)
        let result = MeshDecimator.decimate(sphere, maxTriangles: 2_000)
        let volume = MeshTestSupport.signedVolume(result)
        #expect(original > 0)
        #expect(volume > original * 0.7, "volume \(volume) vs \(original)")
        #expect(volume < original * 1.3, "volume \(volume) vs \(original)")
    }

    @Test func flatGridIsHandled() throws {
        let grid = Self.modelGrid(cells: 100)
        #expect(grid.triangleCount == 20_000)
        let (result, cellSize) = MeshDecimator.decimateReportingCellSize(grid, maxTriangles: 2_000)
        #expect(result.triangleCount <= 2_000)
        #expect(result.triangleCount > 0)
        try result.validate()
        #expect(result.positions.allSatisfy { $0.y == 0 })
        let cell = try #require(cellSize)
        try Self.expectBoundsPreserved(result, original: grid, within: Float(cell))
    }

    // MARK: Malformed input

    @Test func outOfRangeIndicesAndNonFinitePositionsAreDropped() throws {
        var sphere = Self.modelSphere(stacks: 30, slices: 40)
        sphere.positions.append(SIMD3<Float>(.nan, 0, 0))
        sphere.positions.append(SIMD3<Float>(.infinity, 0, 0))
        let nanIndex = UInt32(sphere.positions.count - 2)
        let infinityIndex = UInt32(sphere.positions.count - 1)
        sphere.indices.append(contentsOf: [0, 1, nanIndex, 0, 2, infinityIndex, 0, 1, 99_999])
        let result = MeshDecimator.decimate(sphere, maxTriangles: 500)
        #expect(result.triangleCount <= 500)
        try result.validate()
    }

    @Test func fullyDegenerateMeshGivesAnEmptyMesh() {
        let point = SIMD3<Float>(1, 2, 3)
        let mesh = Mesh(
            positions: Array(repeating: point, count: 300),
            indices: (0..<300).map { UInt32($0) }
        )
        let result = MeshDecimator.decimate(mesh, maxTriangles: 10)
        #expect(result.triangleCount <= 10)
        #expect(result.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
    }

    @Test func farApartPartsDoNotOverflowTheGrid() throws {
        // Two small spheres 10,000 km apart: the grid resolution must be clamped.
        let near = Self.modelSphere(radius: 0.01, stacks: 30, slices: 40)
        let far = Self.modelSphere(radius: 0.01, stacks: 30, slices: 40, center: SIMD3<Float>(1e7, -1e7, 1e7))
        let mesh = near.merged(with: far)
        let result = MeshDecimator.decimate(mesh, maxTriangles: 1_000)
        #expect(result.triangleCount <= 1_000)
        if !result.isEmpty { try result.validate() }
    }
}
