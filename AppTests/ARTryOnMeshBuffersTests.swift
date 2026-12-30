import Foundation
import SceneKit
import simd
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

private func tryOnPart(
    _ name: String, _ primitive: ParametricPrimitive, _ role: ParametricMaterialRole, center: SIMD3<Double>
) -> ParametricPart {
    ParametricPart(name: name, primitive: primitive, role: role, center: center, size: SIMD3<Double>(0.4, 0.2, 0.6))
}

private func tryOnMesh(_ parts: [ParametricPart]) -> ParametricMergedMesh {
    let model = ParametricModel(kind: .generic, size: SIMD3<Double>(1, 1, 1), parts: parts)
    return ParametricMergedMesh(model: model, radialSegments: 8, sphereSegments: 6)
}

private func tryOnItem(width: Double = 2, x: Double = 0, modelPath: String? = nil) -> ARTryOnItem {
    ARTryOnItem(
        id: tryOnItemID, itemID: tryOnItemID, size: SIMD3<Double>(width, 0.8, 0.9), color: .neutral,
        modelPath: modelPath, pose: FurniturePose3D(position: SIMD3<Double>(x, 0, 0), yawRadians: 0), name: "Sofa"
    )
}

private let tryOnItemID = UUID()

/// The pure half of the AR rendering: mesh buffers per material, the model fit and the
/// gesture maths.
@Suite("AR try-on mesh buffers")
struct ARTryOnMeshBuffersTests {
    // MARK: Buffers

    @Test("a one-box model keeps the merged mesh's vertices and triangles")
    func oneBox() throws {
        let mesh = tryOnMesh([tryOnPart("body", .box, .panel, center: SIMD3<Double>(0, 0.1, 0))])

        let buffers = ARTryOnMeshBuffers(mesh: mesh)

        let group = try #require(buffers.groups.first)
        #expect(buffers.groups.count == 1)
        #expect(group.role == .panel)
        #expect(group.positions.count == mesh.positions.count)
        #expect(group.normals.count == group.positions.count)
        #expect(group.indices.count == 36)
    }

    @Test("every role becomes one self-contained mesh with valid indices and unit normals")
    func oneGroupPerRole() {
        let mesh = tryOnMesh([
            tryOnPart("seat", .box, .wood, center: SIMD3<Double>(0, 0.5, 0)),
            tryOnPart("leg", .cylinder, .metal, center: SIMD3<Double>(0, 0.1, 0)),
            tryOnPart("back", .box, .wood, center: SIMD3<Double>(0, 0.8, 0)),
            tryOnPart("knob", .ellipsoid, .plastic, center: SIMD3<Double>(0, 0.9, 0)),
        ])

        let buffers = ARTryOnMeshBuffers(mesh: mesh)

        let roles = buffers.groups.map(\.role)
        #expect(roles == [.wood, .metal, .plastic])
        for group in buffers.groups {
            let remainder = group.indices.count % 3
            let highest = group.indices.max().map { Int($0) } ?? -1
            let normalsAreUnit = group.normals.allSatisfy { abs(simd_length($0) - 1) < 1e-4 }
            #expect(!group.indices.isEmpty)
            #expect(remainder == 0)
            #expect(highest < group.positions.count)
            #expect(group.normals.count == group.positions.count)
            #expect(normalsAreUnit)
        }
    }

    @Test("splitting keeps every triangle corner where it was, in the same order")
    func splitKeepsTheTriangles() {
        let mesh = tryOnMesh([
            tryOnPart("seat", .box, .wood, center: SIMD3<Double>(0, 0.5, 0)),
            tryOnPart("leg", .cylinder, .metal, center: SIMD3<Double>(0.3, 0.1, 0)),
        ])

        let buffers = ARTryOnMeshBuffers(mesh: mesh)

        #expect(buffers.groups.count == mesh.groups.count)
        for (split, merged) in zip(buffers.groups, mesh.groups) {
            let splitCorners = split.indices.map { split.positions[Int($0)] }
            let mergedCorners = merged.indices.map { mesh.positions[Int($0)] }
            #expect(splitCorners == mergedCorners)
        }
    }

    @Test("a model without parts gives no groups")
    func emptyModel() {
        let buffers = ARTryOnMeshBuffers(mesh: tryOnMesh([]))
        #expect(buffers.groups.isEmpty)
    }

    @Test("requests are built off the main actor, one model each")
    func proceduralModels() async throws {
        let sofa = ParametricModelRequest(category: .sofa, name: "Sofa", widthCm: 200, depthCm: 90, heightCm: 80)
        let table = ParametricModelRequest(category: .table, name: "Table", widthCm: 120, depthCm: 80, heightCm: 75)

        let models = await ARTryOnProceduralModel.makeAll(for: [sofa, table])

        #expect(models.count == 2)
        let built = try #require(models[sofa])
        let highest = built.buffers.groups.flatMap(\.positions).map(\.y).max() ?? 0
        #expect(!built.buffers.groups.isEmpty)
        #expect(abs(highest - 0.8) < 0.05)
    }

    // MARK: Fit

    @Test("an attached model is fitted exactly like in the 3D view")
    @MainActor
    func fitMatchesTheSceneKitView() throws {
        let child = SCNNode(geometry: SCNBox(width: 2, height: 1, length: 0.5, chamferRadius: 0))
        child.position = SCNVector3(1, 2, 3)
        let model = SCNNode()
        model.addChildNode(child)
        let (minimum, maximum) = model.boundingBox
        let size = SIMD3<Double>(1.8, 0.75, 0.9)

        let fit = try #require(ARTryOnModelFit(
            minimum: SIMD3<Float>(minimum.x, minimum.y, minimum.z),
            maximum: SIMD3<Float>(maximum.x, maximum.y, maximum.z),
            size: size
        ))
        let didFit = FloorPlanSceneBuilder.fit(model, to: size)

        let scaleError = simd_length(fit.scale - model.simdScale)
        let positionError = simd_length(fit.translation - model.simdPosition)
        #expect(didFit)
        #expect(scaleError < 1e-4)
        #expect(positionError < 1e-4)
    }

    @Test("a flat, inverted or non-finite model has no fit")
    func unusableFit() {
        let zero = SIMD3<Float>(0, 0, 0)
        let one = SIMD3<Float>(1, 1, 1)
        let size = SIMD3<Double>(1, 1, 1)
        let flat = ARTryOnModelFit(minimum: zero, maximum: SIMD3<Float>(1, 0, 1), size: size)
        // RealityKit's bounds of an entity without a mesh.
        let empty = ARTryOnModelFit(
            minimum: SIMD3<Float>(repeating: .infinity), maximum: SIMD3<Float>(repeating: -.infinity), size: size
        )
        let noSize = ARTryOnModelFit(minimum: zero, maximum: one, size: SIMD3<Double>(1, .nan, 1))
        #expect(flat == nil)
        #expect(empty == nil)
        #expect(noSize == nil)
    }

    // MARK: Gestures

    @Test("a touch ray meets the plane the item stands on")
    func rayMeetsThePlane() throws {
        let origin = SIMD3<Float>(0, 1.5, 0)
        let down = simd_normalize(SIMD3<Float>(0, -1, -1))

        let floor = try #require(ARTryOnGestureMath.point(origin: origin, direction: down, atHeight: 0))
        let shelf = try #require(ARTryOnGestureMath.point(origin: origin, direction: down, atHeight: 0.5))

        #expect(floor.y == 0)
        #expect(abs(floor.z + 1.5) < 1e-5)
        #expect(shelf.y == 0.5)
        #expect(abs(shelf.z + 1) < 1e-5)
    }

    @Test("a ray that is level, looks away or ends far outside the room gives no point")
    func rayMissesThePlane() {
        let origin = SIMD3<Float>(0, 1.5, 0)
        let level = ARTryOnGestureMath.point(origin: origin, direction: SIMD3<Float>(0, 0, -1), atHeight: 0)
        let away = ARTryOnGestureMath.point(origin: origin, direction: SIMD3<Float>(0, 1, 0), atHeight: 0)
        let nearHorizon = simd_normalize(SIMD3<Float>(0, -0.05, -1))
        let far = ARTryOnGestureMath.point(origin: origin, direction: nearHorizon, atHeight: 0)
        #expect(level == nil)
        #expect(away == nil)
        #expect(far == nil)
    }

    @Test("a clockwise turn on the screen lowers the yaw and moves nothing")
    func screenTurn() {
        let pose = FurniturePose3D(position: SIMD3<Double>(1, 0, 2), yawRadians: 0.5)
        let turned = ARTryOnGestureMath.turned(pose, byScreenRadians: 0.2)
        #expect(abs(turned.yawRadians - 0.3) < 1e-9)
        #expect(turned.position == pose.position)
    }

    // MARK: Diffing

    @Test("a move keeps the look; another size or model changes it")
    func looksTheSame() {
        let item = tryOnItem()
        #expect(tryOnItem(x: 3).looksTheSame(as: item))
        #expect(!tryOnItem(width: 1).looksTheSame(as: item))
        #expect(!tryOnItem(modelPath: "a/model.usdz").looksTheSame(as: item))
    }

    @Test("items without a usable size or place are not drawn")
    func drawable() {
        #expect(tryOnItem().isDrawable)
        #expect(!tryOnItem(width: 0).isDrawable)
        #expect(!tryOnItem(width: .nan).isDrawable)
        #expect(!tryOnItem(x: .infinity).isDrawable)
    }
}
