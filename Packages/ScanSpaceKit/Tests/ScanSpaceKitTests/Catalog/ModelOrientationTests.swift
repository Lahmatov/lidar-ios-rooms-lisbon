import Foundation
import simd
import Testing
@testable import ScanSpaceKit

/// Checks the foundation's single definition of `up` / `front`
/// (`ModelAxis.uprightRotation`, `ModelOrientation.rotationMatrix(targetFront:)`).
@Suite("Model orientation")
struct ModelOrientationTests {
    private static let up = SIMD3<Float>(0, 1, 0)

    /// All 24 axis-aligned poses (6 up axes × 4 fronts).
    private static let allPoses: [ModelOrientation] = ModelAxis.allCases.flatMap { axis in
        FurnitureFront.allCases.map { ModelOrientation(up: axis, front: $0) }
    }

    private static func frontVector(_ front: FurnitureFront) -> SIMD3<Float> {
        SIMD3<Float>(Float(front.localX), 0, Float(front.localZ))
    }

    /// Compared column by column (exact: every entry is 0 or ±1).
    private static func isIdentity(_ matrix: simd_float3x3) -> Bool {
        matrix.columns.0 == SIMD3<Float>(1, 0, 0)
            && matrix.columns.1 == SIMD3<Float>(0, 1, 0)
            && matrix.columns.2 == SIMD3<Float>(0, 0, 1)
    }

    /// Orthonormal (RᵀR == I) with determinant +1 and only 0 / ±1 entries.
    private static func isExactProperRotation(_ matrix: simd_float3x3) -> Bool {
        let entries = [matrix.columns.0, matrix.columns.1, matrix.columns.2].flatMap { [$0.x, $0.y, $0.z] }
        let exact = entries.allSatisfy { $0 == 0 || $0 == 1 || $0 == -1 }
        return exact && isIdentity(matrix.transpose * matrix) && simd_determinant(matrix) == 1
    }

    // MARK: Upright rotation

    @Test(arguments: ModelAxis.allCases)
    func uprightRotationTakesTheUpAxisToPlusY(axis: ModelAxis) {
        #expect(axis.uprightRotation * axis.vector == Self.up)
    }

    @Test(arguments: ModelAxis.allCases)
    func uprightRotationIsAnExactProperRotation(axis: ModelAxis) {
        #expect(Self.isExactProperRotation(axis.uprightRotation))
    }

    @Test func positiveYIsAlreadyUpright() {
        #expect(Self.isIdentity(ModelAxis.positiveY.uprightRotation))
    }

    // MARK: Full orientation

    @Test func identityOrientationIsTheIdentityMatrix() {
        #expect(Self.isIdentity(ModelOrientation.identity.rotationMatrix()))
        #expect(Self.isIdentity(ModelOrientation.identity.rotationMatrix(targetFront: .positiveZ)))
    }

    @Test func allPosesAreProperRotationsForEveryTarget() {
        #expect(Self.allPoses.count == 24)
        for pose in Self.allPoses {
            for target in FurnitureFront.allCases {
                let rotation = pose.rotationMatrix(targetFront: target)
                #expect(Self.isExactProperRotation(rotation), "\(pose) → \(target)")
            }
        }
    }

    @Test func theUpAxisAlwaysEndsOnPlusY() {
        for pose in Self.allPoses {
            for target in FurnitureFront.allCases {
                let rotation = pose.rotationMatrix(targetFront: target)
                #expect(rotation * pose.up.vector == Self.up, "\(pose) → \(target)")
            }
        }
    }

    /// `front` is read in the upright frame: the source direction of the front side is
    /// `uprightRotation⁻¹ · front`, and the full rotation must take it to `targetFront`.
    @Test func theFrontSideEndsOnTheTargetFront() {
        for pose in Self.allPoses {
            let sourceFront = pose.up.uprightRotation.transpose * Self.frontVector(pose.front)
            for target in FurnitureFront.allCases {
                let rotation = pose.rotationMatrix(targetFront: target)
                #expect(rotation * sourceFront == Self.frontVector(target), "\(pose) → \(target)")
            }
        }
    }

    @Test func the24PosesAreDistinct() {
        let matrices = Self.allPoses.map { pose -> [Float] in
            let rotation = pose.rotationMatrix(targetFront: .positiveZ)
            return [rotation.columns.0, rotation.columns.1, rotation.columns.2].flatMap { [$0.x, $0.y, $0.z] }
        }
        #expect(Set(matrices).count == 24)
    }

    @Test func oneQuarterTurnTakesPlusZToPlusX() {
        let rotation = ModelOrientation.identity.rotationMatrix(targetFront: .positiveX)
        #expect(rotation * SIMD3<Float>(0, 0, 1) == SIMD3<Float>(1, 0, 0))
        #expect(rotation * SIMD3<Float>(1, 0, 0) == SIMD3<Float>(0, 0, -1))
    }

    @Test func aFrontOnTheTargetSideNeedsNoTurn() {
        for front in FurnitureFront.allCases {
            let rotation = ModelOrientation(up: .positiveY, front: front).rotationMatrix(targetFront: front)
            #expect(Self.isIdentity(rotation), "\(front)")
        }
    }

    @Test func zUpModelIsTurnedUpright() {
        // A Z-up file (CAD style) whose front faces −Y in the file: turned upright, the
        // file's +Z points up and its −Y side becomes the +Z (front) side.
        let pose = ModelOrientation(up: .positiveZ, front: .positiveZ)
        let rotation = pose.rotationMatrix(targetFront: .positiveZ)
        #expect(rotation * SIMD3<Float>(0, 0, 1) == SIMD3<Float>(0, 1, 0))
        #expect(rotation * SIMD3<Float>(0, -1, 0) == SIMD3<Float>(0, 0, 1))
    }

    @Test func turningAMeasurementMatchesMeasuringTheTurnedModel() throws {
        let bounds = BoundingBox(min: SIMD3<Float>(4, -5, 6), max: SIMD3<Float>(5, -3, 9))
        let upright = FurnitureModelMeasurement(
            size: try FurnitureModelNormalizer.measuredSize(sourceBounds: bounds, orientation: .identity),
            triangleCount: 12
        )
        for pose in Self.allPoses {
            let expected = try FurnitureModelNormalizer.measuredSize(sourceBounds: bounds, orientation: pose)
            let turned = upright.turned(to: pose)
            #expect(abs(turned.size.widthCm - expected.widthCm) < 0.001, "\(pose)")
            #expect(abs(turned.size.depthCm - expected.depthCm) < 0.001, "\(pose)")
            #expect(abs(turned.size.heightCm - expected.heightCm) < 0.001, "\(pose)")
            #expect(turned.triangleCount == 12)
        }
    }
}
