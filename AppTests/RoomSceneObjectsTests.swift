import Foundation
import SceneKit
import simd
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// The room's 3D scene: scanned furniture, doors that fade with their wall, and attached
/// models that are replaced while the scene is open.
@MainActor
@Suite("Room 3D scene")
struct RoomSceneObjectsTests {
    // MARK: Helpers

    private func roomSceneObject(_ category: String) -> FloorPlan.ExistingObject {
        FloorPlan.ExistingObject(
            category: category, center: PlanPoint(x: 2, z: 1.5), elevation: 0.2,
            width: 2, depth: 0.9, height: 0.8, rotationDegrees: 30
        )
    }

    private func roomSceneGraph() -> FloorPlanSceneGraph {
        let registry = SceneKitResourceRegistry()
        return FloorPlanSceneGraph(registry: registry, parametricCache: ParametricNodeCache(registry: registry))
    }

    private func roomSceneLayer(_ layer: Scene3DLayer, of graph: FloorPlanSceneGraph) throws -> SCNNode {
        let roots = graph.scene.rootNode.childNodes
        return try #require(roots.first { $0.name == layer.rawValue })
    }

    /// Polls `condition` for at most ten seconds.
    private func roomSceneWait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: Scanned furniture

    @Test("a scanned sofa is drawn as a sofa standing at its elevation, not as a box")
    func scannedSofaIsAModel() throws {
        let graph = roomSceneGraph()
        _ = graph.update(plan: FloorPlan(objects: [roomSceneObject(PlanObjectCategory.sofa)]), appearance: .standard)

        let layer = try roomSceneLayer(.objects, of: graph)
        let node = try #require(layer.childNodes.first)
        let model = try #require(node.childNodes.first)
        #expect(node.name == FloorPlanSceneBuilder.objectNodeName)
        #expect(node.geometry == nil)
        #expect(model.childNodes.count > 4, "Seat, back, armrests and legs")
        #expect(abs(node.position.x - 2) < 1e-4)
        #expect(abs(node.position.y - 0.2) < 1e-4)
        #expect(abs(node.position.z - 1.5) < 1e-4)
        #expect(abs(node.eulerAngles.y - Float.pi / 6) < 1e-4)
        let (minimum, maximum) = model.boundingBox
        #expect(abs(maximum.x - minimum.x - 2) < 0.01)
        #expect(abs(maximum.y - minimum.y - 0.8) < 0.01)
        #expect(abs(minimum.y) < 0.01)
        // A tap on one of its parts is still a tap on scanned furniture, not on an item.
        let part = try #require(model.childNodes.first)
        #expect(graph.placementID(forHits: [part]) == nil)
    }

    @Test("an object without a furniture model stays a box at the same place")
    func fireplaceIsABox() throws {
        let graph = roomSceneGraph()
        _ = graph.update(plan: FloorPlan(objects: [roomSceneObject(PlanObjectCategory.fireplace)]), appearance: .standard)

        let layer = try roomSceneLayer(.objects, of: graph)
        let node = try #require(layer.childNodes.first)
        #expect(node.geometry is SCNBox)
        #expect(abs(node.position.y - 0.6) < 1e-4)
    }

    @Test("a new style rebuilds the scanned objects once")
    func objectStyle() throws {
        let graph = roomSceneGraph()
        let low = ParametricRenderStyle(quality: .fast, detailLevel: .low)
        _ = graph.update(plan: FloorPlan(objects: [roomSceneObject(PlanObjectCategory.sofa)]), appearance: .standard)

        let changed = graph.setObjectStyle(low)
        let changedAgain = graph.setObjectStyle(low)

        #expect(changed)
        #expect(!changedAgain)
        let layer = try roomSceneLayer(.objects, of: graph)
        #expect(layer.childNodes.count == 1)
        let model = try #require(layer.childNodes.first?.childNodes.first)
        #expect(model.geometry != nil)
        #expect(model.childNodes.isEmpty)
    }

    @Test("scanned objects count towards the detail level of the placed items")
    func otherItemsCount() {
        let layer = FloorPlanFurnitureLayer(root: SCNNode())
        let threshold = Scene3DRenderSettings.fast.simplifiedModelItemThreshold
        layer.sync([], catalogDirectory: nil, quality: .fast, otherItemCount: threshold)
        #expect(layer.currentStyle.detailLevel == .full)
        layer.sync([], catalogDirectory: nil, quality: .fast, otherItemCount: threshold + 1)
        #expect(layer.currentStyle.detailLevel == .low)
    }

    // MARK: Doors

    @Test("a door fades with its wall; a door without a wall stays opaque")
    func doorsFadeWithTheirWall() throws {
        let wall = FloorPlan.Wall(
            id: UUID(), roomID: nil, start: PlanPoint(x: 0, z: 0), end: PlanPoint(x: 4, z: 0), thickness: 0.1, height: 2.5
        )
        let door = FloorPlan.Door(
            wallID: wall.id, start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 1.9, z: 0), height: 2
        )
        let looseDoor = FloorPlan.Door(
            wallID: nil, start: PlanPoint(x: 1, z: 2), end: PlanPoint(x: 1.9, z: 2), height: 2
        )
        let graph = roomSceneGraph()
        _ = graph.update(plan: FloorPlan(walls: [wall], doors: [door, looseDoor]), appearance: .standard)

        graph.setWallOpacities { _ in 0.15 }

        let openings = try roomSceneLayer(.openings, of: graph).childNodes
        let fading = try #require(openings.first { $0.name == door.id.uuidString })
        let loose = try #require(openings.first { $0.name == looseDoor.id.uuidString })
        #expect(abs(fading.opacity - 0.15) < 1e-4)
        #expect(abs(loose.opacity - 1) < 1e-4)

        graph.setWallOpacities { _ in 1 }
        #expect(abs(fading.opacity - 1) < 1e-4)
    }

    // MARK: Attached models

    @Test("a replaced model file is shown after the catalog was re-read")
    func replacedModelIsReloaded() async throws {
        let catalog = FileManager.default.temporaryDirectory
            .appending(path: "ScanSpaceReplacedModelTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = catalog.appending(path: "item", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: catalog) }
        let url = folder.appending(path: "model.usdz", directoryHint: .notDirectory)
        let color = FurnitureColor(red: 0.3, green: 0.5, blue: 0.7)
        try SceneKitFurnitureModelImporter().writeModel(Mesh.cube(edge: 1, center: .zero), color: color, to: url)

        let root = SCNNode()
        let cache = FurnitureModelNodeCache(performance: NoopPerformanceRecorder())
        let layer = FloorPlanFurnitureLayer(root: root, modelCache: cache)
        let solid = PlacedFurnitureSolid(
            id: UUID(), itemID: UUID(), center: SIMD3<Double>(1, 0.5, 1), size: SIMD3<Double>(1, 1, 1),
            rotationRadians: 0, color: .neutral, modelPath: "item/model.usdz", parametric: nil
        )
        layer.sync([solid], catalogDirectory: catalog)
        try await roomSceneWait { cache.count == 1 }
        let wrapper = try #require(root.childNodes.first)

        let unchanged = layer.refreshReplacedModels()
        #expect(!unchanged)
        #expect(root.childNodes.first === wrapper)

        // The importer removes the old file and writes a new one at the same path.
        try SceneKitFurnitureModelImporter().writeModel(Mesh.cube(edge: 2, center: .zero), color: color, to: url)
        let replaced = layer.refreshReplacedModels()
        #expect(replaced)
        #expect(root.childNodes.count == 1)
        #expect(root.childNodes.first !== wrapper)
        try await roomSceneWait { cache.count == 2 }
        #expect(cache.count == 2, "The new file was read")
        layer.cancelLoads()
    }
}
