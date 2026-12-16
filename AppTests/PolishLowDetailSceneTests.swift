import Foundation
import SceneKit
import simd
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// Returns the same chair-like model (box seat, four cylinder legs) for every request and
/// counts the calls. Main actor only (the caches are `@MainActor`).
private final class PolishFixedModelBuilder: ParametricModelBuilding, @unchecked Sendable {
    private(set) var buildCount = 0

    func model(for request: ParametricModelRequest) -> ParametricModel {
        buildCount += 1
        return polishChairModel()
    }
}

/// A 45 x 90 x 50 cm chair: a rounded seat, a back and four round legs, all well above
/// the low-detail volume fraction.
private func polishChairModel() -> ParametricModel {
    let size = SIMD3<Double>(0.45, 0.9, 0.5)
    var parts = [
        ParametricPart(
            name: "seat", primitive: .roundedBox(cornerRadius: 0.02), role: .wood,
            center: SIMD3<Double>(0, 0.45, 0), size: SIMD3<Double>(0.45, 0.04, 0.5)
        ),
        ParametricPart(
            name: "back", primitive: .box, role: .wood,
            center: SIMD3<Double>(0, 0.7, -0.23), size: SIMD3<Double>(0.45, 0.4, 0.04)
        ),
    ]
    let corners: [(Double, Double)] = [(-0.2, -0.22), (0.2, -0.22), (-0.2, 0.22), (0.2, 0.22)]
    for (index, corner) in corners.enumerated() {
        parts.append(ParametricPart(
            name: "leg.\(index + 1)", primitive: .cylinder, role: .metal,
            center: SIMD3<Double>(corner.0, 0.215, corner.1), size: SIMD3<Double>(0.04, 0.43, 0.04)
        ))
    }
    return ParametricModel(kind: .chair, size: size, parts: parts)
}

private func polishChairRequest(name: String = "Polish chair") -> ParametricModelRequest {
    ParametricModelRequest(category: .chair, name: name, widthCm: 45, depthCm: 50, heightCm: 90)
}

/// `count` placements of `request` in a row.
private func polishSolids(count: Int, request: ParametricModelRequest) -> [PlacedFurnitureSolid] {
    (0..<count).map { index in
        let x: Double = Double(index) * 0.6
        return PlacedFurnitureSolid(
            id: UUID(), itemID: UUID(), center: SIMD3<Double>(x, 0.45, 0), size: SIMD3<Double>(0.45, 0.9, 0.5),
            rotationRadians: 0, color: .neutral, modelPath: nil, parametric: request
        )
    }
}

/// The visible content node of every wrapper under `root`.
@MainActor
private func polishContents(of root: SCNNode) -> [SCNNode] {
    root.childNodes.compactMap { wrapper in
        wrapper.childNodes.first { $0.name == FloorPlanSceneBuilder.furnitureContentName }
    }
}

/// Phase 7.1: low-detail procedural models in crowded layout scenes.
@MainActor
@Suite("Low-detail 3D scenes")
struct PolishLowDetailSceneTests {
    private func polishLayer(builder: PolishFixedModelBuilder) -> (layer: FloorPlanFurnitureLayer, root: SCNNode) {
        let root = SCNNode()
        let layer = FloorPlanFurnitureLayer(
            root: root,
            parametricCache: ParametricNodeCache(builder: builder, registry: SceneKitResourceRegistry()),
            modelCache: FurnitureModelNodeCache()
        )
        return (layer, root)
    }

    @Test("at 25 items in Fast every item is one flattened node; at 24 it has its parts")
    func flattenedAboveThreshold() throws {
        let builder = PolishFixedModelBuilder()
        let (layer, root) = polishLayer(builder: builder)
        let threshold = Scene3DRenderSettings.fast.simplifiedModelItemThreshold

        layer.sync(polishSolids(count: threshold, request: polishChairRequest()), catalogDirectory: nil, quality: .fast)
        #expect(layer.currentStyle.detailLevel == .full)
        let fullContent = try #require(polishContents(of: root).first)
        #expect(fullContent.childNodes.count == 6)

        let crowded = polishSolids(count: threshold + 1, request: polishChairRequest())
        layer.sync(crowded, catalogDirectory: nil, quality: .fast)
        #expect(layer.currentStyle.detailLevel == .low)
        #expect(root.childNodes.count == threshold + 1, "Crossing the threshold leaves no stale wrapper")
        let contents = polishContents(of: root)
        #expect(contents.count == threshold + 1)
        for content in contents {
            #expect(PolishLowDetailShape.isLowDetail(content, of: polishChairModel()))
        }
    }

    @Test("items of the same shape, size and colour share one geometry")
    func identicalItemsShareGeometry() throws {
        let builder = PolishFixedModelBuilder()
        let cache = ParametricNodeCache(builder: builder, registry: SceneKitResourceRegistry())
        let style = ParametricRenderStyle(quality: .fast, detailLevel: .low)

        let first = cache.node(for: polishChairRequest(), style: style)
        let second = cache.node(for: polishChairRequest(), style: style)
        let firstGeometry = try #require(PolishLowDetailShape.firstGeometry(of: first))
        let secondGeometry = try #require(PolishLowDetailShape.firstGeometry(of: second))
        #expect(first !== second)
        #expect(firstGeometry === secondGeometry)

        // Another catalog item that builds the same model shares it too.
        let other = cache.node(for: polishChairRequest(name: "Polish chair, second entry"), style: style)
        let otherGeometry = try #require(PolishLowDetailShape.firstGeometry(of: other))
        #expect(otherGeometry === firstGeometry)
        #expect(builder.buildCount == 2)
    }

    @Test("a lamp keeps round geometry at low detail")
    func lampStaysRound() throws {
        let request = ParametricModelRequest(category: .lighting, name: "Floor lamp", widthCm: 40, depthCm: 40, heightCm: 160)
        let model = ParametricFurnitureModelBuilder().model(for: request)
        let simplified = ParametricLowDetailModel.simplified(model)
        let style = ParametricRenderStyle(quality: .fast, detailLevel: .low)
        let registry = SceneKitResourceRegistry()

        let source = ParametricSceneKitNodeBuilder.partsNode(for: simplified, style: style, registry: registry)
        let roundSegments = source.childNodes.compactMap { node -> Int? in
            if let cylinder = node.geometry as? SCNCylinder { return cylinder.radialSegmentCount }
            if let cone = node.geometry as? SCNCone { return cone.radialSegmentCount }
            return nil
        }
        #expect(!roundSegments.isEmpty, "The lamp lost its round parts")
        let expectedSegments = Scene3DRenderSettings.lowDetailRadialSegmentCount
        let coarse = roundSegments.filter { $0 == expectedSegments }
        #expect(coarse.count == roundSegments.count)

        // Counted on the unmerged parts: a merged geometry does not expose its elements
        // (SceneKit reports no primitives for it outside a renderer).
        let triangles = SceneKitTriangleEstimate.triangles(in: source)
        let boxesOnly = 12 * simplified.parts.count
        #expect(triangles > boxesOnly, "A lamp of boxes would have \(boxesOnly) triangles, got \(triangles)")

        // Merged or not, what is drawn spans the lamp's height: an empty merge is never used.
        let flattened = ParametricSceneKitNodeBuilder.node(for: model, style: style, registry: registry)
        #expect(PolishLowDetailShape.isLowDetail(flattened, of: model))
        let (minimum, maximum) = flattened.boundingBox
        let mergedHeight = Double(maximum.y - minimum.y)
        let minimumHeight = 1.0
        #expect(mergedHeight > minimumHeight, "The merged lamp is \(mergedHeight) m tall")
    }

    @Test("the cache key separates detail levels")
    func cacheKeySeparatesLevels() throws {
        let builder = PolishFixedModelBuilder()
        let cache = ParametricNodeCache(builder: builder, registry: SceneKitResourceRegistry())
        let request = polishChairRequest()
        let full = cache.node(for: request, style: ParametricRenderStyle(quality: .fast))
        let low = cache.node(for: request, style: ParametricRenderStyle(quality: .fast, detailLevel: .low))
        let box = cache.node(for: request, style: ParametricRenderStyle(quality: .fast, detailLevel: .box))

        #expect(builder.buildCount == 3)
        #expect(cache.count == 3)
        #expect(full.childNodes.count == 6)
        #expect(PolishLowDetailShape.isLowDetail(low, of: polishChairModel()))
        #expect(!PolishLowDetailShape.isBoxLevel(low))
        #expect(PolishLowDetailShape.isBoxLevel(box))
        for level in ParametricDetailLevel.allCases {
            #expect(cache.contains(request, style: ParametricRenderStyle(quality: .fast, detailLevel: level)))
        }
        #expect(!cache.contains(request, style: ParametricRenderStyle(quality: .nice, detailLevel: .low)))
    }

    @Test("boxes appear only above the box threshold")
    func boxesOnlyAboveThreshold() throws {
        let builder = PolishFixedModelBuilder()
        let (layer, root) = polishLayer(builder: builder)
        let boxThreshold = Scene3DRenderSettings.fast.boxModelItemThreshold

        layer.sync(polishSolids(count: boxThreshold, request: polishChairRequest()), catalogDirectory: nil, quality: .fast)
        #expect(layer.currentStyle.detailLevel == .low)
        let lowContent = try #require(polishContents(of: root).first)
        #expect(PolishLowDetailShape.isLowDetail(lowContent, of: polishChairModel()))
        #expect(!PolishLowDetailShape.isBoxLevel(lowContent))

        layer.sync(polishSolids(count: boxThreshold + 1, request: polishChairRequest()), catalogDirectory: nil, quality: .fast)
        #expect(layer.currentStyle.detailLevel == .box)
        let contents = polishContents(of: root)
        #expect(contents.count == boxThreshold + 1)
        let boxes = contents.filter { $0.geometry is SCNBox }
        #expect(boxes.count == contents.count)
    }

    @Test("a drag tick moves only the dragged item and rebuilds nothing")
    func dragTickMovesOneNode() throws {
        let builder = PolishFixedModelBuilder()
        let (layer, root) = polishLayer(builder: builder)
        let solids = polishSolids(count: 30, request: polishChairRequest())
        layer.sync(solids, catalogDirectory: nil, quality: .fast)
        let before = root.childNodes.map { ObjectIdentifier($0) }
        let positions = root.childNodes.map { $0.position.x }
        let builds = builder.buildCount

        let dragged = try #require(solids.first)
        layer.apply(livePose: LivePlacementPose(
            placementID: dragged.id, position: PlanPoint(x: 5, z: 5), rotationDegrees: 0
        ))
        let changed = layer.sync(solids, catalogDirectory: nil, quality: .fast)

        #expect(!changed)
        #expect(builder.buildCount == builds)
        let after = root.childNodes.map { ObjectIdentifier($0) }
        #expect(after == before)
        let moved = root.childNodes.filter { node in
            guard let index = root.childNodes.firstIndex(of: node) else { return false }
            return node.position.x != positions[index]
        }
        #expect(moved.count == 1)
        let movedWrapper = try #require(moved.first)
        let movedID = layer.placementID(forWrapper: movedWrapper)
        #expect(movedID == dragged.id)
    }
}

/// A low-detail item is one merged node, or (when SceneKit returns an empty merge) the
/// simplified parts under a container. Both draw the same picture.
enum PolishLowDetailShape {
    /// `node` draws the simplified `model`: one merged geometry without children, or
    /// exactly the usable parts of the simplified model.
    static func isLowDetail(_ node: SCNNode, of model: ParametricModel) -> Bool {
        if node.geometry != nil { return node.childNodes.isEmpty }
        let simplifiedParts = ParametricLowDetailModel.simplified(model).parts.filter { $0.isUsable }
        return !simplifiedParts.isEmpty && node.childNodes.count == simplifiedParts.count
    }

    /// `node` is the box level: one `SCNBox` and no parts.
    static func isBoxLevel(_ node: SCNNode) -> Bool {
        node.childNodes.isEmpty && node.geometry is SCNBox
    }

    /// The merged geometry, else the geometry of the first part.
    static func firstGeometry(of node: SCNNode) -> SCNGeometry? {
        node.geometry ?? node.childNodes.first?.geometry
    }
}
