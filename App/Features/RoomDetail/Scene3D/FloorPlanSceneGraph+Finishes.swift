import Foundation
import SceneKit
import ScanSpaceKit

/// Applies the chosen finishes to the nodes the graph already has (Phase 8, docs/adr/0005).
/// Every wall piece and every floor has its own geometry (`FloorPlanSceneBuilder`), so
/// swapping `geometry.materials` changes one surface only. Shared materials are never
/// changed in place.
extension FloorPlanSceneGraph {
    static let ceilingsRootName = "plan.ceilings"

    /// What the scene shows of the finishes.
    struct FinishState {
        var finishes = Scene3DFinishes.none
        /// Fast shows plain colours, Nice draws the patterns.
        var quality = GraphicsQuality.fast
        var ceilingShapes: [UUID: CeilingShape] = [:]
        var ceilingNodes: [UUID: SCNNode] = [:]
    }

    /// What a ceiling node's geometry depends on; its look is only a material.
    struct CeilingShape: Equatable {
        var floor: PlanFloor
        var height: Double
    }

    /// Shows `finishes`, touching only the surfaces whose look changed (every finished
    /// surface when the quality changed). The camera, the lights, the wall opacities and
    /// the nodes of the plan layers stay.
    ///
    /// Before the first plan this only stores the values: `update(plan:appearance:)`
    /// dresses every node it builds.
    /// - Returns: `true` when a surface of the scene changed.
    @discardableResult
    func apply(finishes: Scene3DFinishes, quality: GraphicsQuality) -> Bool {
        let changes = Scene3DFinishChanges(from: finishState.finishes, to: finishes)
        let isNewQuality = quality != finishState.quality
        guard isNewQuality || !changes.isEmpty else { return false }
        finishState.finishes = finishes
        finishState.quality = quality

        var wallIDs = changes.wallIDs
        var floorIDs = changes.floorRoomIDs
        if isNewQuality {
            wallIDs.formUnion(finishedWallIDs)
            floorIDs.formUnion(finishes.floors.keys)
        }
        let wallsChanged = dressWalls(wallIDs)
        let floorsChanged = dressFloors(floorIDs)
        let ceilingsChanged = (isNewQuality || changes.hasCeilingChanges) ? syncCeilings() : false
        // The merged nodes hold copies of the old materials.
        if wallsChanged { refreshMergedWalls() }
        if floorsChanged { refreshMergedFloors() }
        return wallsChanged || floorsChanged || ceilingsChanged
    }

    /// Puts the current finishes on every node, after a plan update built new ones. Nodes
    /// that have their materials already are not touched. The caller refreshes the
    /// merged nodes.
    func dressAllSurfaces() {
        dressWalls(finishedWallIDs)
        dressFloors(Set(finishState.finishes.floors.keys))
        syncCeilings()
    }

    private var finishedWallIDs: Set<UUID> {
        Set(finishState.finishes.wallFaces.keys.map { $0.wallID })
    }

    // MARK: Walls

    @discardableResult
    private func dressWalls(_ ids: Set<UUID>) -> Bool {
        guard let appearance else { return false }
        var hasChanged = false
        for id in ids {
            guard let wall = wallNodes[id] else { continue }
            let left = finishState.finishes.wallFaces[Scene3DWallFaceKey(wallID: id, side: .left)]
            let right = finishState.finishes.wallFaces[Scene3DWallFaceKey(wallID: id, side: .right)]
            let standard = material(for: appearance.finish(for: .wall(id)))
            for piece in wall.childNodes {
                guard let box = piece.geometry as? SCNBox else { continue }
                let materials = wallMaterials(for: box, left: left, right: right, standard: standard)
                if Self.setMaterials(materials, on: box) { hasChanged = true }
            }
        }
        return hasChanged
    }

    /// The six materials of a wall piece, or `standard` alone when neither side has a
    /// finish. Edges and the reveals around doors and windows keep `standard`.
    ///
    /// `SCNBox` takes its materials in the order front (+z), right, back (-z), left, top,
    /// bottom. The builder turns the box so that its +x axis runs from the wall's start to
    /// its end; +z then points to `PlanGeometry.normal(of:side: .right)`.
    // NOTE: Derived from the documented order, not verified on screen. Check on device
    // that a finish shows on the side facing its room, not on the back.
    // NOTE: Every piece starts its own pattern (texture coordinates are 0...1 per piece),
    // so joints do not line up between the pieces around a door or window.
    private func wallMaterials(
        for box: SCNBox, left: Scene3DSurfaceLook?, right: Scene3DSurfaceLook?, standard: SCNMaterial
    ) -> [SCNMaterial] {
        guard left != nil || right != nil else { return [standard] }
        let size = SIMD2<Double>(Double(box.width), Double(box.height))
        let front = right.map { finishMaterial(for: $0, size: size, isDoubleSided: false) } ?? standard
        let back = left.map { finishMaterial(for: $0, size: size, isDoubleSided: false) } ?? standard
        return [front, standard, back, standard, standard, standard]
    }

    // MARK: Floors

    @discardableResult
    private func dressFloors(_ ids: Set<UUID>) -> Bool {
        guard let appearance else { return false }
        var hasChanged = false
        for id in ids {
            guard let geometry = floorNodes[id]?.geometry else { continue }
            let material: SCNMaterial
            if let look = finishState.finishes.floors[id] {
                // Double-sided like the standard floor (plan and SceneKit windings differ).
                material = finishMaterial(for: look, size: SceneKitFinishMaterials.metreCoordinates, isDoubleSided: true)
            } else {
                material = floorMaterial(for: appearance.finish(for: .floor(id)))
            }
            if Self.setMaterials([material], on: geometry) { hasChanged = true }
        }
        return hasChanged
    }

    // MARK: Ceilings

    /// Adds, rebuilds and removes ceiling nodes for the current finishes and floors, and
    /// updates the materials of those that stay.
    @discardableResult
    private func syncCeilings() -> Bool {
        let ceilings = finishState.finishes.ceilings
        var shapes: [UUID: CeilingShape] = [:]
        for (id, ceiling) in ceilings {
            guard let floor = layers.floors[id] else { continue }
            shapes[id] = CeilingShape(floor: floor, height: ceiling.height)
        }
        var hasChanged = shapes != finishState.ceilingShapes
        let nodes = synced(
            old: finishState.ceilingShapes, new: shapes, nodes: finishState.ceilingNodes, root: ceilingsRoot
        ) { id, shape in
            guard let look = ceilings[id]?.look else { return nil }
            return FloorPlanSceneBuilder.makeCeilingNode(
                for: shape.floor, height: shape.height, material: self.ceilingMaterial(for: look)
            )
        }
        finishState.ceilingShapes = shapes
        finishState.ceilingNodes = nodes
        for (id, node) in nodes {
            guard let look = ceilings[id]?.look, let geometry = node.geometry else { continue }
            if Self.setMaterials([ceilingMaterial(for: look)], on: geometry) { hasChanged = true }
        }
        return hasChanged
    }

    /// Single-sided: seen from below only.
    private func ceilingMaterial(for look: Scene3DSurfaceLook) -> SCNMaterial {
        finishMaterial(for: look, size: SceneKitFinishMaterials.metreCoordinates, isDoubleSided: false)
    }

    // MARK: Materials

    private func finishMaterial(
        for look: Scene3DSurfaceLook, size: SIMD2<Double>, isDoubleSided: Bool
    ) -> SCNMaterial {
        registry.material(for: SceneKitFinishMaterials.key(
            for: look, size: size, isDoubleSided: isDoubleSided, showsPattern: finishState.quality == .nice
        ))
    }

    /// Sets `materials` unless the geometry has exactly these already.
    private static func setMaterials(_ materials: [SCNMaterial], on geometry: SCNGeometry) -> Bool {
        let current = geometry.materials
        if current.count == materials.count, zip(current, materials).allSatisfy({ $0 === $1 }) { return false }
        geometry.materials = materials
        return true
    }
}
