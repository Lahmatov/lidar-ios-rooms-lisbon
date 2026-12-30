#if !targetEnvironment(simulator)
import Foundation
import RealityKit
import ScanSpaceKit
import UIKit
import simd

/// Builds the RealityKit entities of the try-on: item wrappers and their content
/// (procedural model, fitted attached model, box), the selection outline and the floor
/// marks. Stateless, in item space (metres, +Y up, standing on `y == 0`, footprint centred),
/// the counterpart of `FloorPlanSceneBuilder` and `ParametricSceneKitNodeBuilder`.
@MainActor
enum ARTryOnEntityFactory {
    /// Thinnest side of a touch box, so a rug can still be tapped.
    private static let minimumTouchSide: Float = 0.02

    // MARK: Items

    /// The entity that carries an item's pose, named with its id. It has a touch box of
    /// the item's size (needed by `ARView.entity(at:)`) and no look of its own.
    static func makeWrapper(id: UUID, size: SIMD3<Double>) -> Entity {
        let wrapper = Entity()
        wrapper.name = id.uuidString
        let sides = simd_max(SIMD3<Float>(size), SIMD3<Float>(repeating: minimumTouchSide))
        let shape = ShapeResource.generateBox(size: sides)
            .offsetBy(translation: SIMD3<Float>(0, sides.y / 2, 0))
        wrapper.components.set(CollisionComponent(shapes: [shape]))
        return wrapper
    }

    /// Places `entity` at `pose`. THE only way a pose reaches RealityKit; the scale is
    /// always 1.
    static func apply(_ pose: FurniturePose3D, to entity: Entity) {
        let rotation = simd_quatf(vector: SIMD4<Float>(pose.orientation.vector))
        entity.transform = Transform(
            scale: SIMD3<Float>(repeating: 1), rotation: rotation, translation: pose.floatPosition
        )
    }

    /// One entity with one mesh part and one material per role.
    /// - Throws: RealityKit's error for a mesh it does not accept.
    static func makeProcedural(_ model: ARTryOnProceduralModel) throws -> Entity {
        let groups = model.buffers.groups
        let descriptors = groups.enumerated().map { index, group -> MeshDescriptor in
            var descriptor = MeshDescriptor(name: group.role.rawValue)
            descriptor.positions = MeshBuffers.Positions(group.positions)
            descriptor.normals = MeshBuffers.Normals(group.normals)
            descriptor.primitives = .triangles(group.indices)
            // The index into the entity's `materials`, which follow the same order.
            descriptor.materials = .allFaces(UInt32(index))
            return descriptor
        }
        let mesh = try MeshResource.generate(from: descriptors)
        let materials: [any Material] = groups.map { group -> any Material in
            material(for: group.role, color: model.palette.color(for: group.role))
        }
        return ModelEntity(mesh: mesh, materials: materials)
    }

    /// The plain box in the item's colour, the last resort of the rendering rule.
    static func makeBox(size: SIMD3<Double>, color: FurnitureColor) -> Entity {
        let sides = SIMD3<Float>(size)
        let box = ModelEntity(
            mesh: MeshResource.generateBox(size: sides),
            materials: [makeMaterial(color: color, roughness: 0.8, metalness: 0)]
        )
        box.position = SIMD3<Float>(0, sides.y / 2, 0)
        let content = Entity()
        content.addChild(box)
        return content
    }

    /// `model` inside a holder that scales it to exactly `size`; `nil` for a model without
    /// a usable size. The model's own transform stays, because RealityKit may keep the
    /// file's unit or up-axis conversion in it.
    // NOTE: Verify with a multi-part model that the fitted size matches the item's.
    static func fitted(_ model: Entity, to size: SIMD3<Double>) -> Entity? {
        let holder = Entity()
        holder.addChild(model)
        let bounds = model.visualBounds(relativeTo: holder)
        guard let fit = ARTryOnModelFit(minimum: bounds.min, maximum: bounds.max, size: size) else { return nil }
        holder.scale = fit.scale
        holder.position = fit.translation
        let content = Entity()
        content.addChild(holder)
        return content
    }

    // MARK: Materials

    /// Roughness, metalness and opacity of the role, like `ParametricSceneKitMaterials`.
    static func material(for role: ParametricMaterialRole, color: FurnitureColor) -> PhysicallyBasedMaterial {
        let surface = role.surface
        var material = makeMaterial(color: color, roughness: surface.roughness, metalness: surface.metalness)
        if role == .glass || role == .lampShade {
            material.faceCulling = .none
        }
        if surface.opacity < 1 {
            let opacity = Float(Swift.max(surface.opacity, 0))
            material.blending = .transparent(opacity: PhysicallyBasedMaterial.Opacity(floatLiteral: opacity))
        }
        return material
    }

    private static func makeMaterial(
        color: FurnitureColor, roughness: Double, metalness: Double
    ) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = PhysicallyBasedMaterial.BaseColor(tint: ParametricSceneKitMaterials.uiColor(color))
        material.roughness = PhysicallyBasedMaterial.Roughness(floatLiteral: Float(roughness))
        material.metallic = PhysicallyBasedMaterial.Metallic(floatLiteral: Float(metalness))
        return material
    }

    // MARK: Selection outline

    private static let outlineMargin: Float = 0.03
    private static let edgeThickness: Float = 0.008
    private static let floorBarWidth: Float = 0.03
    private static let floorBarHeight: Float = 0.012
    /// The dark border around the bright floor frame.
    private static let floorBorder: Float = 0.012
    private static let outlineColor = UIColor(red: 1, green: 0.85, blue: 0, alpha: 1)

    /// The selection marker in wrapper space: a wire box around the item and a frame on
    /// the floor, bright yellow with a black border so it stands out on light and dark
    /// floors. Solid bars, because RealityKit has no line primitive. No touch shapes.
    static func makeOutline(size: SIMD3<Double>) -> Entity {
        let outline = Entity()
        let bright = UnlitMaterial(color: outlineColor)
        let dark = UnlitMaterial(color: UIColor.black)
        let halfX = Float(size.x / 2) + outlineMargin
        let halfZ = Float(size.z / 2) + outlineMargin
        let top = Float(size.y) + outlineMargin

        let border = floorBarWidth + floorBorder * 2
        addFrame(to: outline, halfX: halfX, halfZ: halfZ, y: floorBarHeight / 4,
                 width: border, height: floorBarHeight / 2, material: dark)
        addFrame(to: outline, halfX: halfX, halfZ: halfZ, y: floorBarHeight / 2,
                 width: floorBarWidth, height: floorBarHeight, material: bright)
        addFrame(to: outline, halfX: halfX, halfZ: halfZ, y: top,
                 width: edgeThickness, height: edgeThickness, material: bright)
        for x in [-halfX, halfX] {
            for z in [-halfZ, halfZ] {
                let center = SIMD3<Float>(x, top / 2, z)
                let bar = SIMD3<Float>(edgeThickness, top, edgeThickness)
                outline.addChild(makeBar(center: center, size: bar, material: bright))
            }
        }
        return outline
    }

    /// Four bars around the footprint at height `y`.
    private static func addFrame(
        to parent: Entity, halfX: Float, halfZ: Float, y: Float, width: Float, height: Float, material: UnlitMaterial
    ) {
        let alongX = SIMD3<Float>(halfX * 2 + width, height, width)
        let alongZ = SIMD3<Float>(width, height, halfZ * 2 + width)
        for z in [-halfZ, halfZ] {
            parent.addChild(makeBar(center: SIMD3<Float>(0, y, z), size: alongX, material: material))
        }
        for x in [-halfX, halfX] {
            parent.addChild(makeBar(center: SIMD3<Float>(x, y, 0), size: alongZ, material: material))
        }
    }

    private static func makeBar(center: SIMD3<Float>, size: SIMD3<Float>, material: UnlitMaterial) -> Entity {
        let bar = ModelEntity(mesh: MeshResource.generateBox(size: size), materials: [material])
        bar.position = center
        return bar
    }

    // MARK: Floor marks

    private static let markerRadius: Float = 0.07
    /// High enough to stay above the bumps of the scene mesh when occlusion is on.
    // NOTE: Check on a device that the marks do not sink into the reconstructed floor.
    private static let markerHeight: Float = 0.012
    private static let markerDigitSize: CGFloat = 0.09
    private static let digitThickness: Float = 0.002

    /// A flat disc with its number: 1 is dark blue with a white digit, the others are
    /// yellow with a black digit, so they differ in brightness and not only in hue.
    /// - Parameter cameraYaw: the digit reads upright from a camera looking this way.
    static func makeMarker(_ marker: ARTryOnMarker, cameraYaw: Double) -> Entity {
        let isFirst = marker.id == 1
        let discColor = isFirst ? UIColor(red: 0, green: 0.1, blue: 0.5, alpha: 1) : outlineColor
        let digitColor = isFirst ? UIColor.white : UIColor.black

        let disc = ModelEntity(
            mesh: MeshResource.generateCylinder(height: markerHeight, radius: markerRadius),
            materials: [UnlitMaterial(color: discColor)]
        )
        disc.position = SIMD3<Float>(0, markerHeight / 2, 0)

        let digitMesh = MeshResource.generateText(
            String(marker.id), extrusionDepth: digitThickness, font: UIFont.boldSystemFont(ofSize: markerDigitSize)
        )
        let digit = ModelEntity(mesh: digitMesh, materials: [UnlitMaterial(color: digitColor)])
        let bounds = digit.visualBounds(relativeTo: digit)
        let center: SIMD3<Float> = (bounds.min + bounds.max) / 2
        digit.position = SIMD3<Float>(-center.x, -center.y, 0)
        // Text stands upright facing +Z; tip it back so it lies on the disc, top to -Z.
        let flat = Entity()
        flat.addChild(digit)
        flat.orientation = simd_quatf(angle: -Float.pi / 2, axis: SIMD3<Float>(1, 0, 0))
        flat.position = SIMD3<Float>(0, markerHeight + digitThickness, 0)

        let entity = Entity()
        entity.addChild(disc)
        entity.addChild(flat)
        apply(FurniturePose3D(position: marker.position, yawRadians: cameraYaw), to: entity)
        return entity
    }
}
#endif
