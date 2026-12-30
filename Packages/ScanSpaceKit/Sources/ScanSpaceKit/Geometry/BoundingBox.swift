import Foundation
import simd

/// Axis-aligned bounding box. Units follow the points it was built from
/// (metres for app meshes, millimetres for `PreparedExport.mesh`).
public struct BoundingBox: Equatable, Sendable {
    public var min: SIMD3<Float>
    public var max: SIMD3<Float>

    public init(min: SIMD3<Float>, max: SIMD3<Float>) {
        self.min = min
        self.max = max
    }

    /// The smallest box containing all `points`, or `nil` for an empty sequence.
    public init?<Points: Sequence>(points: Points) where Points.Element == SIMD3<Float> {
        var iterator = points.makeIterator()
        guard let first = iterator.next() else { return nil }
        var lower = first
        var upper = first
        while let point = iterator.next() {
            lower = pointwiseMin(lower, point)
            upper = pointwiseMax(upper, point)
        }
        self.init(min: lower, max: upper)
    }

    /// Edge lengths along x, y, z.
    public var size: SIMD3<Float> { max - min }

    public var center: SIMD3<Float> { (min + max) * 0.5 }
}

extension Mesh {
    /// Bounding box of all vertex positions, `nil` for a mesh without vertices.
    public var boundingBox: BoundingBox? { BoundingBox(points: positions) }
}
