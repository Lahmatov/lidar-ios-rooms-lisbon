import Foundation
import simd

/// Pure maths of the furniture model pipeline: how a source model is turned into a
/// stored catalog model (metres, +Y up, min y == 0, footprint centred on the origin,
/// exactly the item's dimensions, front on the item's `front` side).
///
/// The order is fixed:
/// 1. rotate with `ModelOrientation.rotationMatrix(targetFront:)` (exact quarter turns),
/// 2. take the bounding box of the rotated source box (exact, because the rotation only
///    permutes and negates axes),
/// 3. translate so min y == 0 and the footprint centre is on x = z = 0,
/// 4. scale each axis on its own about the origin to the target size, or not at all
///    when there is no target (source units read as metres, for LiDAR scans).
///
/// Scaling about the origin after step 3 keeps the floor at y == 0 and the footprint
/// centred. Every scale factor is positive and the rotation is proper, so the linear
/// part has a positive determinant and triangle winding is kept.
public enum FurnitureModelNormalizer {
    public struct Normalization: Sendable {
        /// Source position → stored position (apply as `matrix * SIMD4(p, 1)`).
        public var matrix: simd_float4x4
        /// Size of the stored model: the target size, or the measured size.
        public var size: FurnitureSize
        /// The rotation part (step 1), without scale or translation.
        public var rotation: simd_float3x3

        public init(matrix: simd_float4x4, size: FurnitureSize, rotation: simd_float3x3) {
            self.matrix = matrix
            self.size = size
            self.rotation = rotation
        }
    }

    /// - Parameters:
    ///   - sourceBounds: bounding box of the source model in its own file units.
    ///   - targetSize: the box to stretch the model to; `nil` keeps the measured size.
    ///   - targetFront: the side the model's front must face (`FurnitureItem.front`).
    /// - Throws: `FurnitureModelError.degenerateModel` for a zero, negative or non-finite
    ///   extent; `.invalidTargetSize` when `targetSize` is not `isValid`;
    ///   `.sizeOutOfRange` when there is no target and the measured size is outside
    ///   `FurnitureItem.sizeRangeCm`.
    public static func normalization(
        sourceBounds: BoundingBox,
        orientation: ModelOrientation,
        targetSize: FurnitureSize?,
        targetFront: FurnitureFront
    ) throws -> Normalization {
        let rotation = orientation.rotationMatrix(targetFront: targetFront)
        let rotated = try rotatedBounds(sourceBounds, by: rotation)
        let extent = rotated.max - rotated.min
        let centre = (rotated.min + rotated.max) * 0.5
        let translation = SIMD3<Float>(-centre.x, -rotated.min.y, -centre.z)

        let scale: SIMD3<Float>
        let size: FurnitureSize
        if let targetSize {
            guard targetSize.isValid else { throw FurnitureModelError.invalidTargetSize }
            let metres = targetMetres(targetSize)
            scale = metres / extent
            size = targetSize
        } else {
            size = try validatedMeasuredSize(extent: extent)
            scale = SIMD3<Float>(repeating: 1)
        }
        guard isFinite(scale), isFinite(translation), scale.min() > 0 else {
            throw FurnitureModelError.degenerateModel
        }

        let linear = simd_float3x3(diagonal: scale) * rotation
        let offset = scale * translation
        let matrix = simd_float4x4(columns: (
            SIMD4<Float>(linear.columns.0, 0),
            SIMD4<Float>(linear.columns.1, 0),
            SIMD4<Float>(linear.columns.2, 0),
            SIMD4<Float>(offset, 1)
        ))
        return Normalization(matrix: matrix, size: size, rotation: rotation)
    }

    /// Size of the oriented source model with its units read as metres: width along X,
    /// depth along Z, height along Y after the rotation (front towards +Z).
    ///
    /// Unlike `normalization(…targetSize: nil…)` this does not reject sizes outside
    /// `FurnitureItem.sizeRangeCm`: a model authored in millimetres can still be measured
    /// and then stretched to a target size.
    /// - Throws: `FurnitureModelError.degenerateModel`.
    public static func measuredSize(sourceBounds: BoundingBox, orientation: ModelOrientation) throws -> FurnitureSize {
        let rotation = orientation.rotationMatrix(targetFront: .positiveZ)
        let rotated = try rotatedBounds(sourceBounds, by: rotation)
        return size(ofExtent: rotated.max - rotated.min)
    }

    /// `mesh` with every position transformed by `normalization.matrix`. Indices are kept;
    /// normals are dropped (a non-uniform scale changes them; recompute with
    /// `withComputedVertexNormals()`).
    public static func apply(_ normalization: Normalization, to mesh: Mesh) -> Mesh {
        let matrix = normalization.matrix
        return mesh.transformed { point in
            let result = matrix * SIMD4<Float>(point, 1)
            return SIMD3<Float>(result.x, result.y, result.z)
        }
    }

    // MARK: - Helpers

    /// Bounding box of the eight rotated corners of `bounds`.
    /// - Throws: `FurnitureModelError.degenerateModel` unless every side of the result is
    ///   finite and positive.
    static func rotatedBounds(_ bounds: BoundingBox, by rotation: simd_float3x3) throws -> BoundingBox {
        guard isFinite(bounds.min), isFinite(bounds.max) else { throw FurnitureModelError.degenerateModel }
        let corners = (0..<8).map { index -> SIMD3<Float> in
            SIMD3<Float>(
                index & 1 == 0 ? bounds.min.x : bounds.max.x,
                index & 2 == 0 ? bounds.min.y : bounds.max.y,
                index & 4 == 0 ? bounds.min.z : bounds.max.z
            )
        }
        guard let rotated = BoundingBox(points: corners.map { rotation * $0 }) else {
            throw FurnitureModelError.degenerateModel
        }
        let extent = rotated.max - rotated.min
        // `bounds.max - bounds.min` decides positivity: an inverted source box keeps a
        // negative extent before the rotation, which the corner box would hide.
        let sourceExtent = bounds.max - bounds.min
        guard isFinite(extent), extent.min() > 0, isFinite(sourceExtent), sourceExtent.min() > 0 else {
            throw FurnitureModelError.degenerateModel
        }
        return rotated
    }

    private static func validatedMeasuredSize(extent: SIMD3<Float>) throws -> FurnitureSize {
        let extentSize = size(ofExtent: extent)
        guard extentSize.isValid else {
            let lower = Int(FurnitureItem.sizeRangeCm.lowerBound)
            let upper = Int(FurnitureItem.sizeRangeCm.upperBound)
            let measured = [extentSize.widthCm, extentSize.depthCm, extentSize.heightCm]
                .map { String(format: "%.1f", $0) }
                .joined(separator: " × ")
            throw FurnitureModelError.sizeOutOfRange(
                "It measures \(measured) cm; each side must be between \(lower) and \(upper) cm. Enter the real size instead."
            )
        }
        return extentSize
    }

    private static func size(ofExtent extent: SIMD3<Float>) -> FurnitureSize {
        FurnitureSize(
            widthMeters: Double(extent.x),
            depthMeters: Double(extent.z),
            heightMeters: Double(extent.y)
        )
    }

    /// `targetSize` in metres as (x = width, y = height, z = depth).
    private static func targetMetres(_ targetSize: FurnitureSize) -> SIMD3<Float> {
        let perMetre = FurnitureItem.centimetresPerMetre
        let width = Float(targetSize.widthCm / perMetre)
        let height = Float(targetSize.heightCm / perMetre)
        let depth = Float(targetSize.depthCm / perMetre)
        return SIMD3<Float>(width, height, depth)
    }

    private static func isFinite(_ vector: SIMD3<Float>) -> Bool {
        vector.x.isFinite && vector.y.isFinite && vector.z.isFinite
    }
}
