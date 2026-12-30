import Foundation
import SceneKit
import simd
import Testing
import UIKit
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// Two rooms side by side: A (4 m x 3 m) and B (3 m x 3 m), with one partition between
/// them that is stored once. It runs from (4, 0) to (4, 3), so its right side looks into
/// A (towards -x) and its left side into B. A door cuts it into three pieces.
private struct SceneFinishesPlan {
    let roomA = UUID()
    let roomB = UUID()
    let partition = UUID()
    let northA = UUID()
    let northB = UUID()
    let door = UUID()

    func plan(doorStart: Double = 1, includesRoomB: Bool = true) -> FloorPlan {
        func wall(_ id: UUID, _ room: UUID, _ x1: Double, _ z1: Double, _ x2: Double, _ z2: Double) -> FloorPlan.Wall {
            FloorPlan.Wall(
                id: id, roomID: room, start: PlanPoint(x: x1, z: z1), end: PlanPoint(x: x2, z: z2),
                thickness: 0.1, height: 2.5
            )
        }
        var rooms = [FloorPlan.Room(id: roomA, name: "A", polygon: [
            PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 3), PlanPoint(x: 0, z: 3),
        ])]
        var walls = [wall(northA, roomA, 0, 0, 4, 0), wall(partition, roomA, 4, 0, 4, 3)]
        if includesRoomB {
            rooms.append(FloorPlan.Room(id: roomB, name: "B", polygon: [
                PlanPoint(x: 4, z: 0), PlanPoint(x: 7, z: 0), PlanPoint(x: 7, z: 3), PlanPoint(x: 4, z: 3),
            ]))
            walls.append(wall(northB, roomB, 4, 0, 7, 0))
        }
        let doorPanel = FloorPlan.Door(
            id: door, wallID: partition, start: PlanPoint(x: 4, z: doorStart), end: PlanPoint(x: 4, z: doorStart + 0.9),
            height: 2
        )
        return FloorPlan(rooms: rooms, walls: walls, doors: [doorPanel])
    }

    func key(_ wall: UUID, _ side: WallSide) -> Scene3DWallFaceKey {
        Scene3DWallFaceKey(wallID: wall, side: side)
    }
}

private let sceneFinishesRed = Scene3DSurfaceLook(color: FurnitureColor(red: 0.8, green: 0.1, blue: 0.1))
private let sceneFinishesBlue = Scene3DSurfaceLook(color: FurnitureColor(red: 0.1, green: 0.2, blue: 0.8))
private let sceneFinishesTiles = Scene3DSurfaceLook(
    color: FurnitureColor(red: 0.8, green: 0.85, blue: 0.9),
    pattern: .tiles(width: 0.25, length: 0.5, isStaggered: true, isDiagonal: false),
    roughness: 0.4
)
private let sceneFinishesPlanks = Scene3DSurfaceLook(
    color: FurnitureColor(red: 0.6, green: 0.45, blue: 0.3),
    pattern: .planks(width: 0.19, length: 1.2, isDiagonal: false),
    roughness: 0.6
)

/// Phase 8: finishes swap materials on the nodes the scene already has.
@MainActor
@Suite("3D scene finishes")
struct SceneFinishesTests {
    // Material order of an `SCNBox`: front (+z) is the wall's right side, back its left.
    private let rightSide = 0
    private let leftSide = 2

    private func makeGraph(
        _ plan: FloorPlan, registry: SceneKitResourceRegistry = SceneKitResourceRegistry()
    ) -> FloorPlanSceneGraph {
        let graph = FloorPlanSceneGraph(registry: registry, parametricCache: ParametricNodeCache(registry: registry))
        _ = graph.update(plan: plan, appearance: .standard)
        return graph
    }

    private func pieceMaterials(of wall: UUID, in graph: FloorPlanSceneGraph) throws -> [[SCNMaterial]] {
        let node = try #require(graph.wallNodes[wall])
        return node.childNodes.compactMap { $0.geometry?.materials }
    }

    private func floorMaterial(of room: UUID, in graph: FloorPlanSceneGraph) throws -> SCNMaterial {
        let geometry = try #require(graph.floorNodes[room]?.geometry)
        return try #require(geometry.firstMaterial)
    }

    /// The identities of every wall parent, wall piece and floor node, and of the camera.
    private func nodeIdentities(of graph: FloorPlanSceneGraph) -> Set<ObjectIdentifier> {
        var result: Set<ObjectIdentifier> = [ObjectIdentifier(graph.cameraNode)]
        for node in graph.floorNodes.values { result.insert(ObjectIdentifier(node)) }
        for node in graph.wallNodes.values {
            result.insert(ObjectIdentifier(node))
            for piece in node.childNodes { result.insert(ObjectIdentifier(piece)) }
        }
        return result
    }

    // MARK: Walls and floors

    @Test("finishes change materials only: nodes and camera stay, the partition's sides differ")
    func applySwapsMaterials() throws {
        let fixture = SceneFinishesPlan()
        let graph = makeGraph(fixture.plan())
        graph.cameraNode.simdPosition = SIMD3<Float>(1, 5, 9)
        let before = nodeIdentities(of: graph)
        let camera = graph.cameraNode.simdTransform
        let oldPieces = try pieceMaterials(of: fixture.partition, in: graph)
        let standardWall = try #require(oldPieces.first?.first)
        let standardFloor = try floorMaterial(of: fixture.roomB, in: graph)
        #expect(oldPieces.count == 3, "Beside, above and beside the door")

        let changed = graph.apply(finishes: Scene3DFinishes(
            wallFaces: [
                fixture.key(fixture.partition, .right): sceneFinishesRed,
                fixture.key(fixture.partition, .left): sceneFinishesTiles,
            ],
            floors: [fixture.roomA: sceneFinishesPlanks]
        ), quality: .nice)

        #expect(changed)
        let after = nodeIdentities(of: graph)
        #expect(after == before)
        let cameraUnchanged = graph.cameraNode.simdTransform == camera
        #expect(cameraUnchanged)
        let pieces = try pieceMaterials(of: fixture.partition, in: graph)
        #expect(pieces.count == 3)
        for materials in pieces {
            try #require(materials.count == 6)
            #expect(materials[rightSide] !== materials[leftSide])
            #expect(materials[rightSide].diffuse.contents is UIColor)
            #expect(materials[leftSide].diffuse.contents is UIImage)
            #expect(materials[rightSide] !== standardWall)
            #expect(materials[leftSide] !== standardWall)
            for edge in [1, 3, 4, 5] { #expect(materials[edge] === standardWall) }
        }
        let floorA = try floorMaterial(of: fixture.roomA, in: graph)
        #expect(floorA.diffuse.contents is UIImage)
        #expect(floorA.isDoubleSided)
        let floorB = try floorMaterial(of: fixture.roomB, in: graph)
        #expect(floorB === standardFloor)
        let otherWall = try pieceMaterials(of: fixture.northA, in: graph)
        #expect(otherWall.first?.count == 1)
    }

    @Test("the box's front faces the wall's right side")
    func frontIsRightSide() throws {
        let fixture = SceneFinishesPlan()
        let graph = makeGraph(fixture.plan())
        // The north wall of A runs along +x: its right side is +z. The partition runs
        // along +z: its right side is -x.
        let north = try #require(graph.wallNodes[fixture.northA]?.childNodes.first)
        let partition = try #require(graph.wallNodes[fixture.partition]?.childNodes.first)
        let northFront = north.simdConvertVector(SIMD3<Float>(0, 0, 1), to: nil)
        let partitionFront = partition.simdConvertVector(SIMD3<Float>(0, 0, 1), to: nil)
        let northError = simd_length(northFront - SIMD3<Float>(0, 0, 1))
        let partitionError = simd_length(partitionFront - SIMD3<Float>(-1, 0, 0))
        #expect(northError < 1e-4)
        #expect(partitionError < 1e-4)
    }

    @Test("the same finishes again reuse the cached materials")
    func materialsAreReused() throws {
        let fixture = SceneFinishesPlan()
        let registry = SceneKitResourceRegistry()
        let graph = makeGraph(fixture.plan(), registry: registry)
        let finishes = Scene3DFinishes(
            wallFaces: [fixture.key(fixture.northA, .right): sceneFinishesTiles],
            floors: [fixture.roomA: sceneFinishesPlanks]
        )
        graph.apply(finishes: finishes, quality: .nice)
        let wall = try pieceMaterials(of: fixture.northA, in: graph)
        let floor = try floorMaterial(of: fixture.roomA, in: graph)
        let materialCount = registry.materialCount
        #expect(registry.patternImageCount == 2)

        let appliedAgain = graph.apply(finishes: finishes, quality: .nice)
        #expect(!appliedAgain)
        graph.apply(finishes: .none, quality: .nice)
        graph.apply(finishes: finishes, quality: .nice)

        let wallAgain = try pieceMaterials(of: fixture.northA, in: graph)
        let floorAgain = try floorMaterial(of: fixture.roomA, in: graph)
        let front = try #require(wall.first?.first)
        let frontAgain = try #require(wallAgain.first?.first)
        #expect(frontAgain === front)
        #expect(floorAgain === floor)
        #expect(registry.materialCount == materialCount)
        #expect(registry.patternImageCount == 2)

        registry.removeAll()
        #expect(registry.patternImageCount == 0)
    }

    @Test("clearing the finishes restores the standard materials")
    func clearingRestoresStandard() throws {
        let fixture = SceneFinishesPlan()
        let graph = makeGraph(fixture.plan())
        let standardWall = try #require(try pieceMaterials(of: fixture.partition, in: graph).first?.first)
        let standardFloor = try floorMaterial(of: fixture.roomA, in: graph)

        graph.apply(finishes: Scene3DFinishes(
            wallFaces: [fixture.key(fixture.partition, .right): sceneFinishesRed],
            floors: [fixture.roomA: sceneFinishesBlue]
        ), quality: .fast)
        let changed = graph.apply(finishes: .none, quality: .fast)

        #expect(changed)
        for materials in try pieceMaterials(of: fixture.partition, in: graph) {
            #expect(materials.count == 1)
            #expect(materials.first === standardWall)
        }
        let floor = try floorMaterial(of: fixture.roomA, in: graph)
        #expect(floor === standardFloor)
    }

    // MARK: Quality

    @Test("Fast shows one plain material per colour; switching the quality keeps the nodes")
    func fastModeIsPlain() throws {
        let fixture = SceneFinishesPlan()
        let registry = SceneKitResourceRegistry()
        let graph = makeGraph(fixture.plan(), registry: registry)
        // Two walls of different length (4 m and 3 m) with the same tiles.
        let finishes = Scene3DFinishes(
            wallFaces: [
                fixture.key(fixture.northA, .right): sceneFinishesTiles,
                fixture.key(fixture.northB, .right): sceneFinishesTiles,
            ],
            floors: [fixture.roomA: sceneFinishesPlanks]
        )
        graph.apply(finishes: finishes, quality: .fast)
        let before = nodeIdentities(of: graph)
        let first = try #require(try pieceMaterials(of: fixture.northA, in: graph).first?.first)
        let second = try #require(try pieceMaterials(of: fixture.northB, in: graph).first?.first)
        #expect(first === second)
        #expect(first.diffuse.contents is UIColor)
        let floor = try floorMaterial(of: fixture.roomA, in: graph)
        #expect(floor.diffuse.contents is UIColor)
        #expect(registry.patternImageCount == 0)

        let changed = graph.apply(finishes: finishes, quality: .nice)
        #expect(changed)
        let after = nodeIdentities(of: graph)
        #expect(after == before)
        let firstNice = try #require(try pieceMaterials(of: fixture.northA, in: graph).first?.first)
        let secondNice = try #require(try pieceMaterials(of: fixture.northB, in: graph).first?.first)
        #expect(firstNice.diffuse.contents is UIImage)
        // Different sizes need different texture transforms but share the image.
        #expect(firstNice !== secondNice)
        #expect(registry.patternImageCount == 2)
    }

    // MARK: Plan updates

    @Test("a wall rebuilt by a plan change keeps its finish; other walls keep their nodes")
    func planUpdateKeepsFinishes() throws {
        let fixture = SceneFinishesPlan()
        let graph = makeGraph(fixture.plan())
        graph.apply(finishes: Scene3DFinishes(
            wallFaces: [fixture.key(fixture.partition, .right): sceneFinishesRed],
            ceilings: [
                fixture.roomA: Scene3DCeiling(height: 2.5, look: sceneFinishesBlue),
                fixture.roomB: Scene3DCeiling(height: 2.5, look: sceneFinishesBlue),
            ]
        ), quality: .fast)
        let partition = try #require(graph.wallNodes[fixture.partition])
        let north = try #require(graph.wallNodes[fixture.northA])
        let red = try #require(try pieceMaterials(of: fixture.partition, in: graph).first?.first)
        let ceiling = try #require(graph.finishState.ceilingNodes[fixture.roomA])

        _ = graph.update(plan: fixture.plan(doorStart: 1.5), appearance: .standard)
        #expect(graph.wallNodes[fixture.partition] !== partition)
        #expect(graph.wallNodes[fixture.northA] === north)
        for materials in try pieceMaterials(of: fixture.partition, in: graph) {
            #expect(materials.count == 6)
            #expect(materials.first === red)
        }
        #expect(graph.ceilingsRoot.childNodes.count == 2)
        #expect(graph.finishState.ceilingNodes[fixture.roomA] === ceiling)

        // Room B leaves the plan, and its ceiling with it.
        _ = graph.update(plan: fixture.plan(doorStart: 1.5, includesRoomB: false), appearance: .standard)
        #expect(graph.ceilingsRoot.childNodes.count == 1)
        #expect(graph.finishState.ceilingNodes[fixture.roomA] === ceiling)
    }

    @Test("finishes set before the first plan are on the nodes it builds")
    func finishesBeforePlan() throws {
        let fixture = SceneFinishesPlan()
        let registry = SceneKitResourceRegistry()
        let graph = FloorPlanSceneGraph(registry: registry, parametricCache: ParametricNodeCache(registry: registry))
        let changed = graph.apply(
            finishes: Scene3DFinishes(floors: [fixture.roomA: sceneFinishesPlanks]), quality: .nice
        )
        #expect(!changed, "Nothing to change yet")

        _ = graph.update(plan: fixture.plan(), appearance: .standard)
        let floor = try floorMaterial(of: fixture.roomA, in: graph)
        #expect(floor.diffuse.contents is UIImage)
    }

    // MARK: Ceilings

    @Test("a ceiling appears, changes its look and disappears without touching other nodes")
    func ceilings() throws {
        let fixture = SceneFinishesPlan()
        let graph = makeGraph(fixture.plan())
        let before = nodeIdentities(of: graph)
        #expect(graph.ceilingsRoot.childNodes.isEmpty)

        graph.apply(finishes: Scene3DFinishes(
            ceilings: [fixture.roomA: Scene3DCeiling(height: 2.5, look: sceneFinishesRed)]
        ), quality: .fast)
        let ceiling = try #require(graph.ceilingsRoot.childNodes.first)
        let red = try #require(ceiling.geometry?.firstMaterial)
        #expect(graph.ceilingsRoot.childNodes.count == 1)
        #expect(abs(ceiling.position.y - 2.5) < 1e-4)
        #expect(!ceiling.castsShadow)
        #expect(!red.isDoubleSided)

        // Another colour keeps the node, another height replaces it.
        graph.apply(finishes: Scene3DFinishes(
            ceilings: [fixture.roomA: Scene3DCeiling(height: 2.5, look: sceneFinishesBlue)]
        ), quality: .fast)
        #expect(graph.ceilingsRoot.childNodes.first === ceiling)
        #expect(ceiling.geometry?.firstMaterial !== red)
        graph.apply(finishes: Scene3DFinishes(
            ceilings: [fixture.roomA: Scene3DCeiling(height: 2.7, look: sceneFinishesBlue)]
        ), quality: .fast)
        let raised = try #require(graph.ceilingsRoot.childNodes.first)
        #expect(raised !== ceiling)
        #expect(abs(raised.position.y - 2.7) < 1e-4)

        let changed = graph.apply(finishes: .none, quality: .fast)
        #expect(changed)
        #expect(graph.ceilingsRoot.childNodes.isEmpty)
        let after = nodeIdentities(of: graph)
        #expect(after == before)
    }

    @Test("a tap goes through a ceiling to the item below it")
    func tapsIgnoreCeilings() throws {
        let fixture = SceneFinishesPlan()
        let graph = makeGraph(fixture.plan())
        graph.apply(finishes: Scene3DFinishes(
            ceilings: [fixture.roomA: Scene3DCeiling(height: 2.5, look: sceneFinishesRed)]
        ), quality: .fast)
        let solid = PlacedFurnitureSolid(
            id: UUID(), itemID: UUID(), center: SIMD3<Double>(1, 0.4, 1), size: SIMD3<Double>(1, 0.8, 1),
            rotationRadians: 0, color: .neutral, modelPath: nil, parametric: nil
        )
        graph.furniture.sync([solid], catalogDirectory: nil)
        let layers = graph.scene.rootNode.childNodes
        let furnitureRoot = try #require(layers.first { $0.name == Scene3DLayer.furniture.nodeName })
        let item = try #require(furnitureRoot.childNodes.first)
        let ceiling = try #require(graph.ceilingsRoot.childNodes.first)

        let hit = graph.placementID(forHits: [ceiling, item])
        #expect(hit == solid.id)
        let ceilingOnly = graph.placementID(forHits: [ceiling])
        #expect(ceilingOnly == nil)
    }

    @Test("ceiling triangles are wound to face down whatever the outline's direction")
    func ceilingWinding() {
        // (0,0), (1,0), (0,1) in (x, z): the normal of 0-1-2 is
        // y = 0 * 0 - 1 * 1 = -1, already facing down; 0-2-1 faces up and is turned.
        let points = [SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(0, 1)]
        let kept = FloorPlanSceneBuilder.downwardFacing([0, 1, 2], points: points)
        let turned = FloorPlanSceneBuilder.downwardFacing([0, 2, 1], points: points)
        #expect(kept == [0, 1, 2])
        #expect(turned == [0, 1, 2])
    }

    // MARK: Patterns

    @Test("floors have texture coordinates in plan metres")
    func floorTextureCoordinates() throws {
        let fixture = SceneFinishesPlan()
        let graph = makeGraph(fixture.plan())
        let geometry = try #require(graph.floorNodes[fixture.roomB]?.geometry)
        let source = try #require(geometry.sources(for: .texcoord).first)
        #expect(source.vectorCount == 4)
        // Room B's corners as they are in the plan (u is x, v is z): not normalised to
        // 0...1 and not swapped, or a pattern would have the wrong size or direction.
        let pairs = texturePairs(of: source)
        let expected: Set<[Double]> = [[4, 0], [7, 0], [7, 3], [4, 3]]
        #expect(pairs.count == 4)
        #expect(Set(pairs) == expected)
    }

    /// The (u, v) pairs of a texture coordinate source.
    // NOTE: SceneKit chooses the component type of `SCNGeometrySource(textureCoordinates:)`
    // (Float on iOS as far as known); both float sizes are read, anything else gives no pairs.
    private func texturePairs(of source: SCNGeometrySource) -> [[Double]] {
        let data = source.data
        let size = source.bytesPerComponent
        guard source.componentsPerVector >= 2 else { return [] }
        return (0..<source.vectorCount).compactMap { index -> [Double]? in
            let offset = source.dataOffset + index * source.dataStride
            guard offset >= 0, offset + 2 * size <= data.count else { return nil }
            return data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> [Double]? in
                switch size {
                case MemoryLayout<Float>.size:
                    let u = bytes.loadUnaligned(fromByteOffset: offset, as: Float.self)
                    let v = bytes.loadUnaligned(fromByteOffset: offset + size, as: Float.self)
                    return [Double(u), Double(v)]
                case MemoryLayout<Double>.size:
                    let u = bytes.loadUnaligned(fromByteOffset: offset, as: Double.self)
                    let v = bytes.loadUnaligned(fromByteOffset: offset + size, as: Double.self)
                    return [u, v]
                default:
                    return nil
                }
            }
        }
    }

    @Test("a pattern cell has the real size of its pieces")
    func patternLayouts() throws {
        // The longer side runs along the rows: two rows of 0.25 m make the brick cell.
        let brick = try #require(FinishPatternLayout(sceneFinishesTiles.pattern))
        #expect(brick.cellSize == SIMD2<Double>(0.5, 0.5))
        #expect(brick.rows.map { $0.offset } == [0, 0.5])
        #expect(!brick.isDiagonal)

        let diagonal = try #require(FinishPatternLayout(
            .tiles(width: 0.3, length: 0.6, isStaggered: false, isDiagonal: true)
        ))
        #expect(diagonal.cellSize == SIMD2<Double>(0.6, 0.3))
        #expect(diagonal.isDiagonal)

        let planks = try #require(FinishPatternLayout(.planks(width: 0.25, length: 1.5, isDiagonal: false)))
        #expect(planks.cellSize == SIMD2<Double>(1.5, 0.75))

        #expect(FinishPatternLayout(.plain) == nil)
        #expect(FinishPatternLayout(.planks(width: 0, length: 1.2, isDiagonal: false)) == nil)
        #expect(FinishPatternLayout(.planks(width: 0.2, length: Double.nan, isDiagonal: false)) == nil)
    }

    @Test("pattern images are small and keep the cell's proportions")
    func patternImages() throws {
        // 0.6 m by 0.3 m: 256 by 128 pixels.
        let layout = try #require(FinishPatternLayout(
            .tiles(width: 0.3, length: 0.6, isStaggered: false, isDiagonal: false)
        ))
        let image = FinishPatternImageRenderer.image(for: layout, color: sceneFinishesTiles.color)
        #expect(image.size == CGSize(width: 256, height: 128))
        #expect(image.scale == CGFloat(1))
        // A 3 m by 1 cm strip would be less than a pixel high: at least 16.
        let strip = FinishPatternImageRenderer.pixelSize(of: SIMD2<Double>(3, 0.01))
        #expect(strip == CGSize(width: 256, height: 16))
    }

    @Test("joints contrast with light and dark pieces")
    func jointColors() {
        let light = FinishPatternImageRenderer.jointColor(for: FurnitureColor(red: 0.9, green: 0.9, blue: 0.9))
        let dark = FinishPatternImageRenderer.jointColor(for: FurnitureColor(red: 0.1, green: 0.1, blue: 0.1))
        #expect(light.green < Double(0.9))
        #expect(dark.green > Double(0.1))
    }

    @Test("the texture transform scales to real size and turns diagonal patterns")
    func textureTransform() {
        // 4 m by 2 m with a 0.5 m by 0.25 m cell: 8 cells each way.
        let straight = SceneKitFinishMaterials.textureTransform(
            size: SIMD2<Double>(4, 2), cell: SIMD2<Double>(0.5, 0.25), isDiagonal: false
        )
        #expect(abs(straight.m11 - 8) < 1e-4)
        #expect(abs(straight.m22 - 8) < 1e-4)
        #expect(abs(straight.m12) < 1e-4)
        #expect(abs(straight.m21) < 1e-4)

        // Metre coordinates, 0.5 m cell, 45 degrees: cos(45) / 0.5 = 1.41421.
        let diagonal = SceneKitFinishMaterials.textureTransform(
            size: SIMD2<Double>(1, 1), cell: SIMD2<Double>(0.5, 0.5), isDiagonal: true
        )
        #expect(abs(diagonal.m11 - 1.41421) < 1e-3)
        #expect(abs(diagonal.m21 - 1.41421) < 1e-3)
        #expect(abs(diagonal.m12 + 1.41421) < 1e-3)
        #expect(abs(diagonal.m22 - 1.41421) < 1e-3)
    }
}
