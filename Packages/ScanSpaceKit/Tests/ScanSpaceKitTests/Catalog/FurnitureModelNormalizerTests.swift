import Foundation
import simd
import Testing
@testable import ScanSpaceKit

@Suite("Furniture model normaliser")
struct FurnitureModelNormalizerTests {
    /// Source box 1 m along X, 2 m along Y, 3 m along Z, off-centre and below the floor.
    private let sourceBounds = BoundingBox(min: SIMD3<Float>(4, -5, 6), max: SIMD3<Float>(5, -3, 9))

    private var sourceMesh: Mesh {
        MeshTestSupport.box(size: sourceBounds.size, center: sourceBounds.center)
    }

    private static func transform(_ point: SIMD3<Float>, by matrix: simd_float4x4) -> SIMD3<Float> {
        let result = matrix * SIMD4<Float>(point, 1)
        return SIMD3<Float>(result.x, result.y, result.z)
    }

    private static func linearPart(_ matrix: simd_float4x4) -> simd_float3x3 {
        simd_float3x3(columns: (
            SIMD3<Float>(matrix.columns.0.x, matrix.columns.0.y, matrix.columns.0.z),
            SIMD3<Float>(matrix.columns.1.x, matrix.columns.1.y, matrix.columns.1.z),
            SIMD3<Float>(matrix.columns.2.x, matrix.columns.2.y, matrix.columns.2.z)
        ))
    }

    private static func expectSize(
        _ size: FurnitureSize,
        widthCm: Double,
        depthCm: Double,
        heightCm: Double,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let tolerance = 1e-3
        #expect(abs(size.widthCm - widthCm) <= tolerance, "width \(size.widthCm)", sourceLocation: sourceLocation)
        #expect(abs(size.depthCm - depthCm) <= tolerance, "depth \(size.depthCm)", sourceLocation: sourceLocation)
        #expect(abs(size.heightCm - heightCm) <= tolerance, "height \(size.heightCm)", sourceLocation: sourceLocation)
    }

    private static func expectError(
        _ expected: FurnitureModelError,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ body: () throws -> Void
    ) {
        do {
            try body()
            Issue.record("Expected \(expected), nothing was thrown", sourceLocation: sourceLocation)
        } catch let error as FurnitureModelError {
            switch (expected, error) {
            case (.sizeOutOfRange, .sizeOutOfRange):
                break
            default:
                #expect(error == expected, sourceLocation: sourceLocation)
            }
        } catch {
            Issue.record("Expected \(expected), got \(error)", sourceLocation: sourceLocation)
        }
    }

    // MARK: Measured size

    @Test func measuredSizeReadsTheBoundingBoxAsMetres() throws {
        let size = try FurnitureModelNormalizer.measuredSize(sourceBounds: sourceBounds, orientation: .identity)
        Self.expectSize(size, widthCm: 100, depthCm: 300, heightCm: 200)
    }

    @Test func measuredSizeFollowsTheUpAxis() throws {
        // Z-up file: the 3 m Z extent becomes the height, the 2 m Y extent the depth.
        let size = try FurnitureModelNormalizer.measuredSize(
            sourceBounds: sourceBounds,
            orientation: ModelOrientation(up: .positiveZ)
        )
        Self.expectSize(size, widthCm: 100, depthCm: 200, heightCm: 300)
    }

    @Test func measuredSizeSwapsWidthAndDepthForASideFront() throws {
        let size = try FurnitureModelNormalizer.measuredSize(
            sourceBounds: sourceBounds,
            orientation: ModelOrientation(up: .positiveY, front: .positiveX)
        )
        Self.expectSize(size, widthCm: 300, depthCm: 100, heightCm: 200)
    }

    @Test func measuredSizeDoesNotRejectAnOddScale() throws {
        // A model authored in millimetres reads as 1000 m: measuring still works so the
        // user can enter the real size.
        let huge = BoundingBox(min: .zero, max: SIMD3<Float>(2_000, 800, 900))
        let size = try FurnitureModelNormalizer.measuredSize(sourceBounds: huge, orientation: .identity)
        Self.expectSize(size, widthCm: 200_000, depthCm: 90_000, heightCm: 80_000)
    }

    @Test func measuredSizeOfAFlatModelThrows() {
        let flat = BoundingBox(min: .zero, max: SIMD3<Float>(1, 0, 1))
        Self.expectError(.degenerateModel) {
            _ = try FurnitureModelNormalizer.measuredSize(sourceBounds: flat, orientation: .identity)
        }
    }

    // MARK: Normalisation without a target (measured size)

    @Test func normalizationPutsTheModelOnTheFloorAndCentresTheFootprint() throws {
        let normalization = try FurnitureModelNormalizer.normalization(
            sourceBounds: sourceBounds,
            orientation: .identity,
            targetSize: nil,
            targetFront: .positiveZ
        )
        let result = FurnitureModelNormalizer.apply(normalization, to: sourceMesh)
        let bounds = try #require(result.boundingBox)
        #expect(MeshTestSupport.approxEqual(bounds.min, SIMD3<Float>(-0.5, 0, -1.5)))
        #expect(MeshTestSupport.approxEqual(bounds.max, SIMD3<Float>(0.5, 2, 1.5)))
        #expect(bounds.min.y == 0, "The floor is exact")
        Self.expectSize(normalization.size, widthCm: 100, depthCm: 300, heightCm: 200)
    }

    @Test func normalizationWithoutTargetKeepsTheScale() throws {
        let normalization = try FurnitureModelNormalizer.normalization(
            sourceBounds: sourceBounds,
            orientation: .identity,
            targetSize: nil,
            targetFront: .positiveZ
        )
        let linear = Self.linearPart(normalization.matrix)
        #expect(linear.columns.0 == SIMD3<Float>(1, 0, 0))
        #expect(linear.columns.1 == SIMD3<Float>(0, 1, 0))
        #expect(linear.columns.2 == SIMD3<Float>(0, 0, 1))
    }

    @Test(arguments: [
        SIMD3<Float>(20, 1, 1), // 2000 cm wide
        SIMD3<Float>(1, 0.005, 1), // 0.5 cm high
    ])
    func measuredSizeOutsideTheCatalogRangeThrows(extent: SIMD3<Float>) {
        let bounds = BoundingBox(min: .zero, max: extent)
        Self.expectError(.sizeOutOfRange("")) {
            _ = try FurnitureModelNormalizer.normalization(
                sourceBounds: bounds,
                orientation: .identity,
                targetSize: nil,
                targetFront: .positiveZ
            )
        }
    }

    // MARK: Target size

    @Test func nonUniformScaleHitsTheTargetExactly() throws {
        let target = FurnitureSize(widthCm: 50, depthCm: 40, heightCm: 80)
        let normalization = try FurnitureModelNormalizer.normalization(
            sourceBounds: sourceBounds,
            orientation: .identity,
            targetSize: target,
            targetFront: .positiveZ
        )
        let result = FurnitureModelNormalizer.apply(normalization, to: sourceMesh)
        let bounds = try #require(result.boundingBox)
        #expect(MeshTestSupport.approxEqual(bounds.size, SIMD3<Float>(0.5, 0.8, 0.4)))
        #expect(MeshTestSupport.approxEqual(bounds.center.x, 0))
        #expect(MeshTestSupport.approxEqual(bounds.center.z, 0))
        #expect(MeshTestSupport.approxEqual(bounds.min.y, 0))
        #expect(normalization.size == target)
    }

    @Test(arguments: [
        FurnitureSize(widthCm: 0, depthCm: 40, heightCm: 80),
        FurnitureSize(widthCm: 50, depthCm: -1, heightCm: 80),
        FurnitureSize(widthCm: 50, depthCm: 40, heightCm: 2_000),
        FurnitureSize(widthCm: .nan, depthCm: 40, heightCm: 80),
    ])
    func invalidTargetSizeThrows(target: FurnitureSize) {
        Self.expectError(.invalidTargetSize) {
            _ = try FurnitureModelNormalizer.normalization(
                sourceBounds: sourceBounds,
                orientation: .identity,
                targetSize: target,
                targetFront: .positiveZ
            )
        }
    }

    // MARK: Orientation

    /// A marker at the centre of the upright model's `front` side must end at the centre
    /// of the item's `targetFront` side.
    @Test func frontRotationForAllSidesAndTargets() throws {
        let target = FurnitureSize(widthCm: 60, depthCm: 40, heightCm: 100)
        let uprightCentre = sourceBounds.center
        let half = sourceBounds.size * 0.5
        for front in FurnitureFront.allCases {
            let direction = SIMD3<Float>(Float(front.localX), 0, Float(front.localZ))
            let marker = uprightCentre + direction * half
            for targetFront in FurnitureFront.allCases {
                let normalization = try FurnitureModelNormalizer.normalization(
                    sourceBounds: sourceBounds,
                    orientation: ModelOrientation(up: .positiveY, front: front),
                    targetSize: target,
                    targetFront: targetFront
                )
                let moved = Self.transform(marker, by: normalization.matrix)
                let halfWidth = Float(target.widthCm / 100) / 2
                let halfDepth = Float(target.depthCm / 100) / 2
                let expected = SIMD3<Float>(
                    Float(targetFront.localX) * halfWidth,
                    Float(target.heightCm / 100) / 2,
                    Float(targetFront.localZ) * halfDepth
                )
                #expect(MeshTestSupport.approxEqual(moved, expected, tolerance: 1e-4), "\(front) → \(targetFront)")
            }
        }
    }

    @Test(arguments: ModelAxis.allCases)
    func eachUpAxisBecomesTheHeight(up: ModelAxis) throws {
        // Make the up axis 2 m long and the other two 0.5 m.
        let axis = up.vector
        let magnitude = SIMD3<Float>(abs(axis.x), abs(axis.y), abs(axis.z))
        let one = SIMD3<Float>(repeating: 1)
        let extent = magnitude * 2 + (one - magnitude) * 0.5
        let bounds = BoundingBox(min: SIMD3<Float>(1, 1, 1), max: SIMD3<Float>(1, 1, 1) + extent)
        let normalization = try FurnitureModelNormalizer.normalization(
            sourceBounds: bounds,
            orientation: ModelOrientation(up: up),
            targetSize: nil,
            targetFront: .positiveZ
        )
        Self.expectSize(normalization.size, widthCm: 50, depthCm: 50, heightCm: 200)
        // The point at the top of the source box along `up` ends at the top.
        let top = bounds.center + axis * (extent * 0.5)
        let moved = Self.transform(top, by: normalization.matrix)
        #expect(MeshTestSupport.approxEqual(moved, SIMD3<Float>(0, 2, 0), tolerance: 1e-5))
    }

    @Test func rotationIsTheOrientationMatrix() throws {
        let orientation = ModelOrientation(up: .negativeX, front: .negativeZ)
        let normalization = try FurnitureModelNormalizer.normalization(
            sourceBounds: sourceBounds,
            orientation: orientation,
            targetSize: nil,
            targetFront: .positiveX
        )
        let expected = orientation.rotationMatrix(targetFront: .positiveX)
        #expect(normalization.rotation.columns.0 == expected.columns.0)
        #expect(normalization.rotation.columns.1 == expected.columns.1)
        #expect(normalization.rotation.columns.2 == expected.columns.2)
    }

    // MARK: Winding

    @Test func windingIsKeptForEveryPose() throws {
        let target = FurnitureSize(widthCm: 30, depthCm: 70, heightCm: 110)
        let cube = Mesh.cube(edge: 1, center: SIMD3<Float>(2, 3, 4))
        #expect(MeshTestSupport.signedVolume(cube) > 0)
        for up in ModelAxis.allCases {
            for front in FurnitureFront.allCases {
                let normalization = try FurnitureModelNormalizer.normalization(
                    sourceBounds: try #require(cube.boundingBox),
                    orientation: ModelOrientation(up: up, front: front),
                    targetSize: target,
                    targetFront: .negativeX
                )
                #expect(simd_determinant(Self.linearPart(normalization.matrix)) > 0)
                let result = FurnitureModelNormalizer.apply(normalization, to: cube)
                let volume = MeshTestSupport.signedVolume(result)
                let expected: Double = 0.3 * 0.7 * 1.1
                #expect(abs(volume - expected) <= 1e-4, "\(up)/\(front): \(volume)")
            }
        }
    }

    @Test func applyKeepsIndicesAndDropsNormals() throws {
        let mesh = sourceMesh.withComputedVertexNormals()
        let normalization = try FurnitureModelNormalizer.normalization(
            sourceBounds: sourceBounds,
            orientation: .identity,
            targetSize: nil,
            targetFront: .positiveZ
        )
        let result = FurnitureModelNormalizer.apply(normalization, to: mesh)
        #expect(result.indices == mesh.indices)
        #expect(result.positions.count == mesh.positions.count)
        #expect(result.normals.isEmpty)
    }

    // MARK: Degenerate input

    @Test(arguments: [
        BoundingBox(min: .zero, max: .zero),
        BoundingBox(min: .zero, max: SIMD3<Float>(1, 1, 0)),
        BoundingBox(min: SIMD3<Float>(1, 1, 1), max: .zero),
        BoundingBox(min: .zero, max: SIMD3<Float>(.nan, 1, 1)),
        BoundingBox(min: SIMD3<Float>(-.infinity, 0, 0), max: SIMD3<Float>(1, 1, 1)),
        BoundingBox(min: SIMD3<Float>(-3e38, 0, 0), max: SIMD3<Float>(3e38, 1, 1)),
    ])
    func degenerateBoundsThrow(bounds: BoundingBox) {
        let target = FurnitureSize(widthCm: 50, depthCm: 40, heightCm: 80)
        Self.expectError(.degenerateModel) {
            _ = try FurnitureModelNormalizer.normalization(
                sourceBounds: bounds,
                orientation: .identity,
                targetSize: target,
                targetFront: .positiveZ
            )
        }
    }
}
