import Foundation
import SceneKit
import simd
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// Records the requests it builds, so a cache's build count is observable. Main actor only.
private final class RenderQualityCountingBuilder: ParametricModelBuilding, @unchecked Sendable {
    private(set) var builtRequests: [ParametricModelRequest] = []

    func model(for request: ParametricModelRequest) -> ParametricModel {
        builtRequests.append(request)
        return ParametricModel.genericFallback(for: request)
    }
}

/// Phase 7 render settings in the SceneKit layer: settings mapping, the pausing view,
/// segment counts per quality, shared geometry and the quality-aware node cache.
@MainActor
@Suite("SceneKit render quality")
struct SceneKitRenderQualityTests {
    // MARK: Helpers

    private func renderQualityRequest(width: Double = 200) -> ParametricModelRequest {
        ParametricModelRequest(category: .sofa, name: "Quality test", widthCm: width, depthCm: 90, heightCm: 80)
    }

    private func renderQualityModel(_ parts: [ParametricPart]) -> ParametricModel {
        ParametricModel(kind: .generic, size: SIMD3<Double>(1, 1, 1), parts: parts)
    }

    private func renderQualityPart(
        _ name: String, primitive: ParametricPrimitive, role: ParametricMaterialRole = .wood,
        size: SIMD3<Double> = SIMD3<Double>(0.5, 0.5, 0.5)
    ) -> ParametricPart {
        ParametricPart(
            name: name, primitive: primitive, role: role, center: SIMD3<Double>(0, size.y / 2, 0), size: size
        )
    }

    private func renderQualityGeometry(
        of part: ParametricPart, quality: GraphicsQuality, registry: SceneKitResourceRegistry
    ) throws -> SCNGeometry {
        let node = ParametricSceneKitNodeBuilder.node(
            for: renderQualityModel([part]), style: ParametricRenderStyle(quality: quality), registry: registry
        )
        return try #require(node.childNodes.first?.geometry)
    }

    // MARK: Settings mapping

    @Test("antialiasing maps one to one onto SceneKit's modes")
    func antialiasingMapping() {
        #expect(Scene3DRenderSettings.Antialiasing.none.sceneKitMode == .none)
        #expect(Scene3DRenderSettings.Antialiasing.multisampling2X.sceneKitMode == .multisampling2X)
        #expect(Scene3DRenderSettings.Antialiasing.multisampling4X.sceneKitMode == .multisampling4X)
    }

    @Test("no shadows gives no shadow rig; hard shadows are unblurred with one sample")
    func shadowMapping() throws {
        #expect(SceneKitLightingRig.Shadows(Scene3DRenderSettings.Shadows.none) == nil)

        let hard = try #require(SceneKitLightingRig.Shadows(.hard(mapSide: 1024)))
        #expect(hard.radius == 0)
        #expect(hard.sampleCount == 1)
        #expect(hard.mapSide == 1024)

        let soft = try #require(SceneKitLightingRig.Shadows(.soft(mapSide: 2048, sampleCount: 8, radius: 4)))
        #expect(soft.radius == 4)
        #expect(soft.sampleCount == 8)
        #expect(soft.mapSide == 2048)
    }

    @Test("the lighting rig installs exactly one shadow-casting directional light", arguments: GraphicsQuality.allCases)
    func oneShadowCaster(quality: GraphicsQuality) {
        let scene = SCNScene()
        let settings = Scene3DRenderSettings.settings(for: quality)
        SceneKitLightingRig.install(
            in: scene, center: .zero, radius: 2, shadows: SceneKitLightingRig.Shadows(settings.shadows)
        )
        var casters = 0
        scene.rootNode.enumerateHierarchy { node, _ in
            if let light = node.light, light.castsShadow { casters += 1 }
        }
        #expect(casters == 1)
    }

    @Test("a view gets the quality's antialiasing and frame rate and renders only on change")
    func viewSettingsApplied() {
        let view = RenderPausingSCNView()
        #expect(view.apply(.fast))
        #expect(view.antialiasingMode == .multisampling2X)
        #expect(view.preferredFramesPerSecond == Scene3DRenderSettings.fast.preferredFramesPerSecond)
        #expect(!view.rendersContinuously)
        #expect(!view.isPlaying)
        #expect(!view.apply(.fast), "The same quality is not applied twice")
        #expect(view.apply(.nice))
        #expect(view.antialiasingMode == .multisampling4X)
    }

    @Test("a view without a window or with the app inactive pauses its scene")
    func viewPausesWhenSuspended() {
        let view = RenderPausingSCNView()
        let scene = SCNScene()
        view.scene = scene
        // Not in a window yet.
        #expect(view.isSuspended)
        #expect(scene.isPaused)
        view.setAppActive(false)
        #expect(view.isSuspended)
        view.releaseScene()
        #expect(view.scene == nil)
        #expect(view.pointOfView == nil)
    }

    @Test("the camera turns ambient occlusion and HDR off in Fast")
    func cameraSettings() {
        let camera = SCNCamera()
        SceneKitViewSettings.apply(.fast, to: camera, usesAmbientOcclusion: true)
        #expect(camera.screenSpaceAmbientOcclusionIntensity == 0)
        #expect(!camera.wantsHDR)
        SceneKitViewSettings.apply(.nice, to: camera, usesAmbientOcclusion: true)
        #expect(abs(Double(camera.screenSpaceAmbientOcclusionIntensity) - Scene3DRenderSettings.nice.ambientOcclusionIntensity) < 1e-6)
        SceneKitViewSettings.apply(.nice, to: camera, usesAmbientOcclusion: false)
        #expect(camera.screenSpaceAmbientOcclusionIntensity == 0)
    }

    @Test("the layout scene's camera follows the quality")
    func graphCameraFollowsQuality() throws {
        let graph = FloorPlanSceneGraph()
        graph.apply(.nice)
        let camera = try #require(graph.cameraNode.camera)
        #expect(camera.screenSpaceAmbientOcclusionIntensity > 0)
        graph.apply(.fast)
        #expect(camera.screenSpaceAmbientOcclusionIntensity == 0)
    }

    // MARK: Segment counts

    @Test("cylinders, rounded boxes and spheres take their segment counts from the quality", arguments: GraphicsQuality.allCases)
    func segmentCountsPerQuality(quality: GraphicsQuality) throws {
        let settings = Scene3DRenderSettings.settings(for: quality)
        let registry = SceneKitResourceRegistry()

        let cylinder = try renderQualityGeometry(
            of: renderQualityPart("leg", primitive: .cylinder), quality: quality, registry: registry
        )
        #expect((cylinder as? SCNCylinder)?.radialSegmentCount == settings.radialSegmentCount)

        let cone = try renderQualityGeometry(
            of: renderQualityPart("shade", primitive: .cone(topScale: 0.5)), quality: quality, registry: registry
        )
        #expect((cone as? SCNCone)?.radialSegmentCount == settings.radialSegmentCount)

        let rounded = try renderQualityGeometry(
            of: renderQualityPart("cushion", primitive: .roundedBox(cornerRadius: 0.05)), quality: quality, registry: registry
        )
        #expect((rounded as? SCNBox)?.chamferSegmentCount == settings.chamferSegmentCount)

        let sphere = try renderQualityGeometry(
            of: renderQualityPart("ball", primitive: .ellipsoid), quality: quality, registry: registry
        )
        #expect((sphere as? SCNSphere)?.segmentCount == settings.sphereSegmentCount)
    }

    // MARK: Sharing

    @Test("two identical parts of two different models share one geometry and one material")
    func geometrySharedAcrossModels() throws {
        let registry = SceneKitResourceRegistry()
        let part = renderQualityPart("seat", primitive: .roundedBox(cornerRadius: 0.02))
        let first = ParametricSceneKitNodeBuilder.node(for: renderQualityModel([part]), registry: registry)
        let second = ParametricSceneKitNodeBuilder.node(
            for: renderQualityModel([part, renderQualityPart("leg", primitive: .cylinder, role: .metal)]),
            registry: registry
        )
        let firstGeometry = try #require(first.childNodes.first?.geometry)
        let secondGeometry = try #require(second.childNodes.first?.geometry)
        #expect(firstGeometry === secondGeometry)
        #expect(firstGeometry.firstMaterial === secondGeometry.firstMaterial)
    }

    @Test("plain boxes of different sizes share one unit box scaled by their nodes")
    func plainBoxesShareUnitGeometry() throws {
        let registry = SceneKitResourceRegistry()
        let small = renderQualityPart("small", primitive: .box, size: SIMD3<Double>(0.2, 0.3, 0.4))
        let large = renderQualityPart("large", primitive: .box, size: SIMD3<Double>(1.2, 0.1, 0.6))
        let node = ParametricSceneKitNodeBuilder.node(for: renderQualityModel([small, large]), registry: registry)
        let geometries = node.childNodes.compactMap(\.geometry)
        #expect(geometries.count == 2)
        #expect(geometries[0] === geometries[1])
        #expect(abs(node.childNodes[1].simdScale.x - 1.2) < 1e-5)
    }

    @Test("the same shape in two materials keeps separate geometries")
    func materialsKeepGeometriesApart() throws {
        let registry = SceneKitResourceRegistry()
        let wood = renderQualityPart("a", primitive: .cylinder, role: .wood)
        let metal = renderQualityPart("b", primitive: .cylinder, role: .metal)
        let node = ParametricSceneKitNodeBuilder.node(for: renderQualityModel([wood, metal]), registry: registry)
        let first = try #require(node.childNodes.first?.geometry)
        let second = try #require(node.childNodes.last?.geometry)
        #expect(first !== second)
        #expect(first.firstMaterial !== second.firstMaterial)
    }

    @Test("the registry stays within its limits and empties on request")
    func registryBounded() {
        let registry = SceneKitResourceRegistry(geometryLimit: 2, materialLimit: 2)
        for index in 1...5 {
            let part = renderQualityPart(
                "box\(index)", primitive: .roundedBox(cornerRadius: 0.01), size: SIMD3<Double>(Double(index) * 0.1, 0.2, 0.2)
            )
            _ = ParametricSceneKitNodeBuilder.node(for: renderQualityModel([part]), registry: registry)
        }
        #expect(registry.geometryCount <= 2)
        registry.removeAll()
        #expect(registry.geometryCount == 0)
        #expect(registry.materialCount == 0)
    }

    // MARK: Detail levels (Phase 7.1: low-detail models replace the Phase 7 boxes)

    @Test("low-detail models drop small parts, lose chamfers, keep round shapes and are one node")
    func lowDetailModels() throws {
        let body = renderQualityPart("body", primitive: .roundedBox(cornerRadius: 0.05), size: SIMD3<Double>(1, 0.8, 0.9))
        // 0.15 % of the model's box: kept. The handle (0.001 %) is a small part.
        let leg = renderQualityPart("leg", primitive: .cylinder, role: .metal, size: SIMD3<Double>(0.06, 0.4, 0.06))
        let handle = renderQualityPart("handle", primitive: .cylinder, role: .metal, size: SIMD3<Double>(0.01, 0.01, 0.08))
        let model = ParametricModel(kind: .generic, size: SIMD3<Double>(1, 1.1, 0.9), parts: [body, leg, handle])
        let style = ParametricRenderStyle(quality: .fast, detailLevel: .low)
        let registry = SceneKitResourceRegistry()

        let simplified = ParametricLowDetailModel.simplified(model)
        let source = ParametricSceneKitNodeBuilder.partsNode(for: simplified, style: style, registry: registry)
        let names = source.childNodes.map { $0.name ?? "" }
        #expect(names == ["body", "leg"])
        let bodyBox = try #require(source.childNodes.first?.geometry as? SCNBox)
        #expect(bodyBox.chamferRadius == 0)
        let legCylinder = try #require(source.childNodes.last?.geometry as? SCNCylinder)
        #expect(legCylinder.radialSegmentCount == Scene3DRenderSettings.lowDetailRadialSegmentCount)

        let node = ParametricSceneKitNodeBuilder.node(for: model, style: style, registry: registry)
        #expect(PolishLowDetailShape.isLowDetail(node, of: model), "One merged node, or the simplified parts")
        #expect(node.name == ParametricSceneKitNodeBuilder.containerName)
    }

    @Test("a model made only of small parts keeps its largest part at low detail")
    func lowDetailKeepsLargestPart() {
        let tiny = renderQualityPart("tiny", primitive: .box, size: SIMD3<Double>(0.01, 0.01, 0.01))
        let small = renderQualityPart("small", primitive: .box, size: SIMD3<Double>(0.02, 0.02, 0.02))
        let model = ParametricModel(kind: .generic, size: SIMD3<Double>(2, 2, 2), parts: [tiny, small])
        let names = ParametricLowDetailModel.simplified(model).parts.map { $0.name }
        #expect(names == ["small"])
        let node = ParametricSceneKitNodeBuilder.node(
            for: model, style: ParametricRenderStyle(quality: .fast, detailLevel: .low), registry: SceneKitResourceRegistry()
        )
        #expect(PolishLowDetailShape.isLowDetail(node, of: model))
    }

    @Test("the box level is one box with the model's bounding size")
    func boxLevelIsOneBox() throws {
        let body = renderQualityPart("body", primitive: .roundedBox(cornerRadius: 0.05), size: SIMD3<Double>(1, 0.8, 0.9))
        let model = ParametricModel(kind: .generic, size: SIMD3<Double>(1, 0.8, 0.9), parts: [body])
        let node = ParametricSceneKitNodeBuilder.node(
            for: model, style: ParametricRenderStyle(quality: .fast, detailLevel: .box), registry: SceneKitResourceRegistry()
        )
        #expect(node.childNodes.isEmpty)
        let box = try #require(node.geometry as? SCNBox)
        #expect(box.chamferRadius == 0)
        #expect(abs(node.simdScale.x - 1) < 1e-5)
        #expect(abs(node.simdScale.y - 0.8) < 1e-5)
        #expect(abs(node.simdPosition.y - 0.4) < 1e-5)
    }

    @Test("the scene style follows the quality's item thresholds", arguments: GraphicsQuality.allCases)
    func sceneStyleThreshold(quality: GraphicsQuality) {
        let settings = Scene3DRenderSettings.settings(for: quality)
        let simplified = settings.simplifiedModelItemThreshold
        let boxes = settings.boxModelItemThreshold
        let atSimplified = ParametricRenderStyle.forScene(quality: quality, itemCount: simplified)
        let aboveSimplified = ParametricRenderStyle.forScene(quality: quality, itemCount: simplified + 1)
        let atBoxes = ParametricRenderStyle.forScene(quality: quality, itemCount: boxes)
        let aboveBoxes = ParametricRenderStyle.forScene(quality: quality, itemCount: boxes + 1)
        #expect(atSimplified.detailLevel == .full)
        #expect(!atSimplified.isSimplified)
        #expect(aboveSimplified.detailLevel == .low)
        #expect(aboveSimplified.isSimplified)
        #expect(atBoxes.detailLevel == .low)
        #expect(aboveBoxes.detailLevel == .box)
    }

    // MARK: Node cache key

    @Test("the node cache keeps one model per request, quality and detail level")
    func nodeCacheKeyedByQuality() {
        let builder = RenderQualityCountingBuilder()
        let cache = ParametricNodeCache(builder: builder, registry: SceneKitResourceRegistry())
        let request = renderQualityRequest()
        _ = cache.node(for: request, style: ParametricRenderStyle(quality: .fast))
        _ = cache.node(for: request, style: ParametricRenderStyle(quality: .fast))
        #expect(builder.builtRequests.count == 1)
        _ = cache.node(for: request, style: ParametricRenderStyle(quality: .nice))
        #expect(builder.builtRequests.count == 2)
        _ = cache.node(for: request, style: ParametricRenderStyle(quality: .fast, detailLevel: .low))
        #expect(builder.builtRequests.count == 3)
        _ = cache.node(for: request, style: ParametricRenderStyle(quality: .fast, detailLevel: .box))
        #expect(builder.builtRequests.count == 4)
        #expect(cache.count == 4)
        #expect(cache.contains(request, style: ParametricRenderStyle(quality: .nice)))
        #expect(cache.contains(request, style: ParametricRenderStyle(quality: .fast, detailLevel: .low)))
    }

    @Test("the node cache is bounded by triangles as well as by count")
    func nodeCacheBoundedByTriangles() {
        let builder = RenderQualityCountingBuilder()
        let cache = ParametricNodeCache(
            builder: builder, maximumEntries: 100, maximumTriangles: 1, registry: SceneKitResourceRegistry()
        )
        _ = cache.node(for: renderQualityRequest(width: 100))
        _ = cache.node(for: renderQualityRequest(width: 120))
        // Every model costs more than one triangle, so none is kept.
        #expect(cache.count == 0)
        cache.removeAll()
        #expect(cache.count == 0)
    }

    @Test("the triangle estimate grows with the segment counts")
    func triangleEstimate() {
        let part = renderQualityPart("leg", primitive: .cylinder)
        let fast = ParametricSceneKitNodeBuilder.node(
            for: renderQualityModel([part]), style: ParametricRenderStyle(quality: .fast), registry: SceneKitResourceRegistry()
        )
        let nice = ParametricSceneKitNodeBuilder.node(
            for: renderQualityModel([part]), style: ParametricRenderStyle(quality: .nice), registry: SceneKitResourceRegistry()
        )
        let fastCount = SceneKitTriangleEstimate.triangles(in: fast)
        let niceCount = SceneKitTriangleEstimate.triangles(in: nice)
        #expect(fastCount > 0)
        #expect(niceCount > fastCount)
    }

    // MARK: Furniture layer

    @Test("moving a placed item keeps its node; a quality change rebuilds it")
    func furnitureLayerKeepsNodesOnMove() throws {
        let builder = RenderQualityCountingBuilder()
        let root = SCNNode()
        let layer = FloorPlanFurnitureLayer(
            root: root,
            parametricCache: ParametricNodeCache(builder: builder, registry: SceneKitResourceRegistry()),
            modelCache: FurnitureModelNodeCache()
        )
        let solid = PlacedFurnitureSolid(
            id: UUID(), itemID: UUID(), center: SIMD3<Double>(1, 0.4, 2), size: SIMD3<Double>(2, 0.8, 0.9),
            rotationRadians: 0, color: .neutral, modelPath: nil, parametric: renderQualityRequest()
        )
        layer.sync([solid], catalogDirectory: nil, quality: .fast)
        let wrapper = try #require(root.childNodes.first)
        let content = try #require(wrapper.childNodes.first { $0.name == FloorPlanSceneBuilder.furnitureContentName })

        var moved = solid
        moved.center = SIMD3<Double>(3, 0.4, -1)
        moved.rotationRadians = .pi / 2
        layer.sync([moved], catalogDirectory: nil, quality: .fast)
        #expect(root.childNodes.count == 1)
        #expect(root.childNodes.first === wrapper)
        #expect(wrapper.childNodes.first { $0.name == FloorPlanSceneBuilder.furnitureContentName } === content)
        #expect(abs(wrapper.position.x - 3) < 1e-5)
        #expect(abs(wrapper.position.z + 1) < 1e-5)
        #expect(builder.builtRequests.count == 1)

        layer.sync([moved], catalogDirectory: nil, quality: .nice)
        #expect(builder.builtRequests.count == 2)
        #expect(root.childNodes.count == 1)
        let rebuilt = try #require(root.childNodes.first)
        #expect(rebuilt !== wrapper)
        #expect(layer.placementID(forWrapper: rebuilt) == solid.id)
    }
}
