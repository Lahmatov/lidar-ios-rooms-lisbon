import Foundation
import simd

/// Every usable part of a procedural model as one triangle mesh in item space, grouped by
/// material role: the renderer draws a whole item with one draw call per role instead of
/// one per part.
///
/// Boxes, cylinders, cones and ellipsoids get flat or smooth normals like the separate
/// parts. A rounded box becomes a plain box, because only low-detail models are merged and
/// those have no chamfers (`ParametricLowDetailModel`). Triangles are counter-clockwise seen
/// from outside.
public struct ParametricMergedMesh: Equatable, Sendable {
    /// The triangles of one material role: three vertex indices each.
    public struct Group: Equatable, Sendable {
        public let role: ParametricMaterialRole
        public fileprivate(set) var indices: [UInt32]
    }

    public private(set) var positions: [SIMD3<Float>] = []
    /// One unit normal per position.
    public private(set) var normals: [SIMD3<Float>] = []
    /// In the order the roles first appear in the model. Empty when nothing is usable.
    public private(set) var groups: [Group] = []

    /// - Parameters:
    ///   - radialSegments: sides of a cylinder or cone (at least 3).
    ///   - sphereSegments: segments of an ellipsoid in both directions (at least 3).
    public init(model: ParametricModel, radialSegments: Int, sphereSegments: Int) {
        for part in model.parts where part.isUsable {
            append(
                UnitShape.make(for: part.primitive, radialSegments: radialSegments, sphereSegments: sphereSegments),
                placedAs: part
            )
        }
    }

    public var isEmpty: Bool { groups.isEmpty }

    public var triangleCount: Int {
        groups.reduce(0) { $0 + $1.indices.count / 3 }
    }

    /// Scales, turns and moves `shape` to where `part` is.
    private mutating func append(_ shape: UnitShape, placedAs part: ParametricPart) {
        let base = UInt32(positions.count)
        let orientation = part.orientation
        for position in shape.positions {
            let world = orientation.act(position * part.size) + part.center
            positions.append(Self.float(world))
        }
        for normal in shape.normals {
            // The inverse scale keeps normals perpendicular on stretched shapes.
            let world = orientation.act(simd_normalize(normal / part.size))
            normals.append(Self.float(world))
        }
        let shifted = shape.indices.map { $0 + base }
        if let index = groups.firstIndex(where: { $0.role == part.role }) {
            groups[index].indices.append(contentsOf: shifted)
        } else {
            groups.append(Group(role: part.role, indices: shifted))
        }
    }

    private static func float(_ value: SIMD3<Double>) -> SIMD3<Float> {
        SIMD3<Float>(Float(value.x), Float(value.y), Float(value.z))
    }
}

/// A primitive filling the box from -0.5 to 0.5 on every axis.
private struct UnitShape {
    var positions: [SIMD3<Double>] = []
    var normals: [SIMD3<Double>] = []
    var indices: [UInt32] = []

    static func make(for primitive: ParametricPrimitive, radialSegments: Int, sphereSegments: Int) -> UnitShape {
        switch primitive {
        case .box, .roundedBox:
            return box()
        case .cylinder:
            return frustum(topScale: 1, segments: Swift.max(radialSegments, 3))
        case .cone(let topScale):
            let scale: Double = topScale.isFinite ? Swift.min(Swift.max(topScale, 0), 1) : 1
            return frustum(topScale: scale, segments: Swift.max(radialSegments, 3))
        case .ellipsoid:
            return sphere(segments: Swift.max(sphereSegments, 3))
        }
    }

    private mutating func addVertex(_ position: SIMD3<Double>, normal: SIMD3<Double>) -> UInt32 {
        positions.append(position)
        normals.append(normal)
        return UInt32(positions.count - 1)
    }

    private mutating func addTriangle(_ first: UInt32, _ second: UInt32, _ third: UInt32) {
        indices.append(first)
        indices.append(second)
        indices.append(third)
    }

    private static func box() -> UnitShape {
        let axes: [SIMD3<Double>] = [
            SIMD3<Double>(1, 0, 0), SIMD3<Double>(0, 1, 0), SIMD3<Double>(0, 0, 1),
        ]
        var shape = UnitShape()
        for index in 0..<3 {
            for isPositive in [true, false] {
                let normal: SIMD3<Double> = isPositive ? axes[index] : -axes[index]
                // `right × up` is the outward normal, so the corners run counter-clockwise.
                let right = axes[(index + (isPositive ? 1 : 2)) % 3]
                let up = axes[(index + (isPositive ? 2 : 1)) % 3]
                let first = shape.addVertex((normal - right - up) * 0.5, normal: normal)
                let second = shape.addVertex((normal + right - up) * 0.5, normal: normal)
                let third = shape.addVertex((normal + right + up) * 0.5, normal: normal)
                let fourth = shape.addVertex((normal - right + up) * 0.5, normal: normal)
                shape.addTriangle(first, second, third)
                shape.addTriangle(first, third, fourth)
            }
        }
        return shape
    }

    /// The horizontal unit vector at step `index` of `segments` around +Y.
    private static func direction(_ index: Int, of segments: Int) -> SIMD3<Double> {
        let angle: Double = 2 * Double.pi * Double(index) / Double(segments)
        return SIMD3<Double>(cos(angle), 0, sin(angle))
    }

    /// An upright cylinder (`topScale` 1) or cone, with both caps.
    private static func frustum(topScale: Double, segments: Int) -> UnitShape {
        var shape = UnitShape()
        let up = SIMD3<Double>(0, 1, 0)
        let half: SIMD3<Double> = up * 0.5
        let topRadius: Double = 0.5 * topScale
        let slope: Double = 0.5 - topRadius
        let isPointed = topRadius <= 0

        var bottomRing: [UInt32] = []
        var topRing: [UInt32] = []
        for index in 0...segments {
            let outward = direction(index, of: segments)
            let normal = simd_normalize(outward + up * slope)
            bottomRing.append(shape.addVertex(outward * 0.5 - half, normal: normal))
            topRing.append(shape.addVertex(outward * topRadius + half, normal: normal))
        }
        for index in 0..<segments {
            shape.addTriangle(bottomRing[index], topRing[index], bottomRing[index + 1])
            if !isPointed {
                shape.addTriangle(topRing[index], topRing[index + 1], bottomRing[index + 1])
            }
        }

        shape.addCap(center: -half, radius: 0.5, normal: -up, segments: segments)
        if !isPointed {
            shape.addCap(center: half, radius: topRadius, normal: up, segments: segments)
        }
        return shape
    }

    /// A flat disc facing `normal` (up or down).
    private mutating func addCap(center: SIMD3<Double>, radius: Double, normal: SIMD3<Double>, segments: Int) {
        let middle = addVertex(center, normal: normal)
        var ring: [UInt32] = []
        for index in 0...segments {
            ring.append(addVertex(center + Self.direction(index, of: segments) * radius, normal: normal))
        }
        for index in 0..<segments {
            if normal.y > 0 {
                addTriangle(middle, ring[index + 1], ring[index])
            } else {
                addTriangle(middle, ring[index], ring[index + 1])
            }
        }
    }

    private static func sphere(segments: Int) -> UnitShape {
        var shape = UnitShape()
        var rings: [[UInt32]] = []
        for row in 0...segments {
            let polar: Double = Double.pi * Double(row) / Double(segments)
            let height = SIMD3<Double>(0, cos(polar), 0)
            var ring: [UInt32] = []
            for index in 0...segments {
                let normal: SIMD3<Double> = direction(index, of: segments) * sin(polar) + height
                ring.append(shape.addVertex(normal * 0.5, normal: normal))
            }
            rings.append(ring)
        }
        for row in 0..<segments {
            let upper = rings[row]
            let lower = rings[row + 1]
            for index in 0..<segments {
                // At a pole one ring is a single point: only one triangle per segment.
                if row < segments - 1 {
                    shape.addTriangle(lower[index], upper[index], lower[index + 1])
                }
                if row > 0 {
                    shape.addTriangle(upper[index], upper[index + 1], lower[index + 1])
                }
            }
        }
        return shape
    }
}
