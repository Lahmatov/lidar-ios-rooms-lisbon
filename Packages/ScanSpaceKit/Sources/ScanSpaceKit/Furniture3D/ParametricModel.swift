import Foundation
import simd

// Renderer-agnostic description of a procedural furniture model (Phase 6).
//
// A catalog item without an attached 3D model is drawn from a `ParametricModel`: a list
// of simple parts (boxes, rounded boxes, cylinders, …) with a material role each. The
// description is pure data (Foundation + simd), so every builder is unit-tested without
// SceneKit; `App/` turns it into nodes, thumbnails and the 2D plan symbol.
//
// Coordinates ("item space"): metres, +Y up, the item stands on `y == 0`, its footprint
// is centred on the origin, X runs along the item's width and Z along its depth: the
// same frame as a normalised catalog model (`FurnitureItem`) and as `PlacedFurnitureSolid`.

/// What a part is made of. The renderer maps a role to a material (`surface`), the
/// palette maps it to a colour.
public enum ParametricMaterialRole: String, CaseIterable, Codable, Sendable {
    /// Upholstery of a sofa or chair body.
    case fabric
    /// Seat and back cushions (drawn a little lighter than `fabric`).
    case cushion
    case leather
    /// Solid or veneered wood: legs, table tops, frames.
    case wood
    /// Painted or laminated board: wardrobe bodies, doors, drawer fronts, shelves.
    case panel
    /// Handles, legs, lamp poles, appliance trim.
    case metal
    case glass
    case mattress
    /// Pillows and duvets.
    case bedding
    case plastic
    /// The dark front of a television.
    case screen
    /// Bathroom fixtures.
    case ceramic
    /// Leaves of a plant.
    case foliage
    case rug
    case lampShade
}

/// How a role reacts to light, for a physically based material. All values in `0...1`.
public struct ParametricSurface: Hashable, Sendable {
    public var roughness: Double
    public var metalness: Double
    /// 1 is opaque.
    public var opacity: Double

    public init(roughness: Double, metalness: Double = 0, opacity: Double = 1) {
        self.roughness = roughness
        self.metalness = metalness
        self.opacity = opacity
    }
}

extension ParametricMaterialRole {
    /// Roughness, metalness and opacity of the role.
    public var surface: ParametricSurface {
        switch self {
        case .fabric: ParametricSurface(roughness: 0.95)
        case .cushion: ParametricSurface(roughness: 0.9)
        case .leather: ParametricSurface(roughness: 0.55)
        case .wood: ParametricSurface(roughness: 0.6)
        case .panel: ParametricSurface(roughness: 0.45)
        case .metal: ParametricSurface(roughness: 0.3, metalness: 1)
        case .glass: ParametricSurface(roughness: 0.05, metalness: 0, opacity: 0.35)
        case .mattress: ParametricSurface(roughness: 0.9)
        case .bedding: ParametricSurface(roughness: 0.95)
        case .plastic: ParametricSurface(roughness: 0.5)
        case .screen: ParametricSurface(roughness: 0.15)
        case .ceramic: ParametricSurface(roughness: 0.2)
        case .foliage: ParametricSurface(roughness: 0.8)
        case .rug: ParametricSurface(roughness: 1)
        case .lampShade: ParametricSurface(roughness: 0.85, metalness: 0, opacity: 0.9)
        }
    }

    /// The colour used when a palette has no entry for the role.
    public var defaultColor: FurnitureColor {
        switch self {
        case .fabric: FurnitureColor(red: 0.55, green: 0.58, blue: 0.62)
        case .cushion: FurnitureColor(red: 0.63, green: 0.66, blue: 0.70)
        case .leather: FurnitureColor(red: 0.36, green: 0.24, blue: 0.17)
        case .wood: FurnitureColor(red: 0.72, green: 0.56, blue: 0.38)
        case .panel: FurnitureColor(red: 0.93, green: 0.92, blue: 0.89)
        case .metal: FurnitureColor(red: 0.70, green: 0.71, blue: 0.73)
        case .glass: FurnitureColor(red: 0.78, green: 0.88, blue: 0.92)
        case .mattress: FurnitureColor(red: 0.95, green: 0.94, blue: 0.91)
        case .bedding: FurnitureColor(red: 0.98, green: 0.98, blue: 0.97)
        case .plastic: FurnitureColor(red: 0.20, green: 0.20, blue: 0.22)
        case .screen: FurnitureColor(red: 0.05, green: 0.05, blue: 0.06)
        case .ceramic: FurnitureColor(red: 0.96, green: 0.97, blue: 0.98)
        case .foliage: FurnitureColor(red: 0.24, green: 0.50, blue: 0.28)
        case .rug: FurnitureColor(red: 0.70, green: 0.62, blue: 0.54)
        case .lampShade: FurnitureColor(red: 0.96, green: 0.92, blue: 0.82)
        }
    }
}

/// The shape of a part. Every primitive fills the part's `size` box before rotation.
public enum ParametricPrimitive: Hashable, Sendable {
    case box
    /// A box with rounded edges. The renderer clamps `cornerRadius` (metres) to half the
    /// shortest side.
    case roundedBox(cornerRadius: Double)
    /// Upright (axis along the part's local Y) with an elliptical cross-section of
    /// `size.x` × `size.z`.
    case cylinder
    /// Upright truncated cone: the bottom is `size.x` × `size.z`, the top is that scaled
    /// by `topScale` (0 is a point, 1 a cylinder).
    case cone(topScale: Double)
    /// The ellipsoid inscribed in the box.
    case ellipsoid
}

/// One piece of a procedural model.
///
/// Orientation: a point `p` of the part (relative to its centre) lands at
/// `center + Ry(yawRadians) · Rx(pitchRadians) · p` in item space: the part is first
/// tilted about its own X axis, then turned about +Y (both right-handed). `orientation`
/// is the same rotation as a quaternion.
public struct ParametricPart: Hashable, Sendable {
    /// For tests and debugging, e.g. `seatCushion.2`. Not shown to the user.
    public var name: String
    public var primitive: ParametricPrimitive
    public var role: ParametricMaterialRole
    /// Centre of the part's box in item space (metres).
    public var center: SIMD3<Double>
    /// Full extents along the part's local X, Y and Z before rotation (metres).
    public var size: SIMD3<Double>
    /// Tilt about the part's local X axis (e.g. a leaning backrest).
    public var pitchRadians: Double
    /// Turn about +Y, like `FurniturePlacement.rotationDegrees`.
    public var yawRadians: Double

    public init(
        name: String,
        primitive: ParametricPrimitive,
        role: ParametricMaterialRole,
        center: SIMD3<Double>,
        size: SIMD3<Double>,
        pitchRadians: Double = 0,
        yawRadians: Double = 0
    ) {
        self.name = name
        self.primitive = primitive
        self.role = role
        self.center = center
        self.size = size
        self.pitchRadians = pitchRadians
        self.yawRadians = yawRadians
    }

    /// `Ry(yaw) · Rx(pitch)` as a quaternion, for the renderer.
    public var orientation: simd_quatd {
        let yaw = simd_quatd(angle: yawRadians, axis: SIMD3<Double>(0, 1, 0))
        let pitch = simd_quatd(angle: pitchRadians, axis: SIMD3<Double>(1, 0, 0))
        return yaw * pitch
    }

    /// Half extents of the axis-aligned box around the rotated part's box, in item space.
    /// Conservative for cylinders, cones and ellipsoids (their own box is used).
    public var axisAlignedHalfExtents: SIMD3<Double> {
        let halfX: Double = abs(size.x) / 2
        let halfY: Double = abs(size.y) / 2
        let halfZ: Double = abs(size.z) / 2
        let cosYaw: Double = abs(cos(yawRadians))
        let sinYaw: Double = abs(sin(yawRadians))
        let cosPitch: Double = abs(cos(pitchRadians))
        let sinPitch: Double = abs(sin(pitchRadians))
        // Rows of |Ry · Rx|, see the type's documentation.
        let tiltedY: Double = cosPitch * halfY + sinPitch * halfZ
        let tiltedZ: Double = sinPitch * halfY + cosPitch * halfZ
        let extentX: Double = cosYaw * halfX + sinYaw * tiltedZ
        let extentZ: Double = sinYaw * halfX + cosYaw * tiltedZ
        return SIMD3<Double>(extentX, tiltedY, extentZ)
    }

    /// `true` when the centre, size and angles are finite and every side is positive.
    public var isUsable: Bool {
        let values: [Double] = [
            center.x, center.y, center.z, size.x, size.y, size.z, pitchRadians, yawRadians,
        ]
        guard values.allSatisfy(\.isFinite) else { return false }
        return size.x > 0 && size.y > 0 && size.z > 0
    }
}

/// Colours of a model, by material role. Roles without an entry use
/// `ParametricMaterialRole.defaultColor`.
public struct ParametricPalette: Hashable, Sendable {
    public var colors: [ParametricMaterialRole: FurnitureColor]

    public init(colors: [ParametricMaterialRole: FurnitureColor] = [:]) {
        self.colors = colors
    }

    public func color(for role: ParametricMaterialRole) -> FurnitureColor {
        colors[role] ?? role.defaultColor
    }

    /// A copy with `color` for `role`.
    public func setting(_ color: FurnitureColor, for role: ParametricMaterialRole) -> ParametricPalette {
        var copy = self
        copy.colors[role] = color
        return copy
    }
}

/// A procedural furniture model: parts in item space that together fill `size`.
///
/// Contract for builders: every part stays inside the box
/// `x ∈ ±size.x/2`, `y ∈ 0...size.y`, `z ∈ ±size.z/2` (`isContained()`), the result is
/// deterministic for a given request, and the front of the piece is on the side the
/// request names (`+Z` unless turned with `rotated(byQuarterTurns:)`).
public struct ParametricModel: Hashable, Sendable {
    public var kind: ParametricFurnitureKind
    /// The item's outer size in metres: `x` width, `y` height, `z` depth.
    public var size: SIMD3<Double>
    /// In drawing order; later parts may sit on earlier ones.
    public var parts: [ParametricPart]
    public var palette: ParametricPalette

    public init(
        kind: ParametricFurnitureKind,
        size: SIMD3<Double>,
        parts: [ParametricPart],
        palette: ParametricPalette = ParametricPalette()
    ) {
        self.kind = kind
        self.size = size
        self.parts = parts
        self.palette = palette
    }

    /// The axis-aligned box around all usable parts; `nil` when there are none.
    public var bounds: (min: SIMD3<Double>, max: SIMD3<Double>)? {
        var lower: SIMD3<Double>?
        var upper: SIMD3<Double>?
        for part in parts where part.isUsable {
            let half = part.axisAlignedHalfExtents
            let partLower = part.center - half
            let partUpper = part.center + half
            lower = lower.map { pointwiseMin($0, partLower) } ?? partLower
            upper = upper.map { pointwiseMax($0, partUpper) } ?? partUpper
        }
        guard let lower, let upper else { return nil }
        return (lower, upper)
    }

    /// `true` when every part is usable and lies inside the item's box, with `tolerance`
    /// metres of slack for rounding. An empty model is not contained.
    public func isContained(tolerance: Double = 1e-6) -> Bool {
        guard !parts.isEmpty, parts.allSatisfy(\.isUsable), let bounds else { return false }
        let halfWidth: Double = size.x / 2 + tolerance
        let halfDepth: Double = size.z / 2 + tolerance
        let top: Double = size.y + tolerance
        let insideX = bounds.min.x >= -halfWidth && bounds.max.x <= halfWidth
        let insideY = bounds.min.y >= -tolerance && bounds.max.y <= top
        let insideZ = bounds.min.z >= -halfDepth && bounds.max.z <= halfDepth
        return insideX && insideY && insideZ
    }

    /// The model turned by `turns` right-handed quarter turns about +Y (one turn takes
    /// the `+Z` side to `+X`, like `FurnitureFront.quarterTurnsFromPositiveZ`). Width and
    /// depth of `size` swap for an odd number of turns.
    public func rotated(byQuarterTurns turns: Int) -> ParametricModel {
        let steps = ((turns % 4) + 4) % 4
        guard steps != 0 else { return self }
        let cosines: [Double] = [1, 0, -1, 0]
        let sines: [Double] = [0, 1, 0, -1]
        let cosine = cosines[steps]
        let sine = sines[steps]
        let angle = Double(steps) * Double.pi / 2
        var copy = self
        copy.parts = parts.map { part in
            var turned = part
            let turnedX: Double = part.center.x * cosine + part.center.z * sine
            let turnedZ: Double = part.center.z * cosine - part.center.x * sine
            turned.center = SIMD3<Double>(turnedX, part.center.y, turnedZ)
            turned.yawRadians = part.yawRadians + angle
            return turned
        }
        if steps % 2 == 1 {
            copy.size = SIMD3<Double>(size.z, size.y, size.x)
        }
        return copy
    }
}
