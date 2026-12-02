import Foundation
import SceneKit
import simd
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// Records the requests it builds, so the cache's build count is observable. Only used
/// from the main actor (the cache is `@MainActor`).
private final class SceneKitBuilderCountingBuilder: ParametricModelBuilding, @unchecked Sendable {
    private(set) var builtRequests: [ParametricModelRequest] = []

    func model(for request: ParametricModelRequest) -> ParametricModel {
        builtRequests.append(request)
        return ParametricModel.genericFallback(for: request)
    }
}

/// Runs the real SceneKit node builder and caches (hosted in the app, Simulator).
@MainActor
@Suite("ParametricSceneKitNodeBuilder")
struct ParametricSceneKitNodeBuilderTests {
    // MARK: Helpers

    private func sceneKitBuilderRequest(
        category: FurnitureCategory = .sofa, width: Double = 200, depth: Double = 90, height: Double = 80
    ) -> ParametricModelRequest {
        ParametricModelRequest(category: category, name: "Test item", widthCm: width, depthCm: depth, heightCm: height)
    }

    private func sceneKitBuilderExtent(of node: SCNNode) -> SIMD3<Double> {
        let (minimum, maximum) = node.boundingBox
        return SIMD3<Double>(
            Double(maximum.x - minimum.x), Double(maximum.y - minimum.y), Double(maximum.z - minimum.z)
        )
    }

    private func sceneKitBuilderIsClose(_ lhs: SIMD3<Double>, _ rhs: SIMD3<Double>, tolerance: Double = 0.001) -> Bool {
        abs(lhs.x - rhs.x) <= tolerance && abs(lhs.y - rhs.y) <= tolerance && abs(lhs.z - rhs.z) <= tolerance
    }

    // MARK: Builder

    @Test("one child node per usable part")
    func nodeCountMatchesUsableParts() {
        let model = ParametricFurnitureModelBuilder().model(for: sceneKitBuilderRequest())
        let node = ParametricSceneKitNodeBuilder.node(for: model)
        #expect(node.childNodes.count == model.parts.filter(\.isUsable).count)
        #expect(node.name == ParametricSceneKitNodeBuilder.containerName)
    }

    @Test("unusable parts are skipped")
    func unusablePartsSkipped() {
        let good = ParametricPart(
            name: "body", primitive: .box, role: .wood, center: SIMD3<Double>(0, 0.5, 0), size: SIMD3<Double>(1, 1, 1)
        )
        let broken = ParametricPart(
            name: "leg", primitive: .cylinder, role: .metal, center: SIMD3<Double>(0, .nan, 0),
            size: SIMD3<Double>(0.1, 0.1, 0.1)
        )
        let flat = ParametricPart(
            name: "shelf", primitive: .box, role: .panel, center: SIMD3<Double>(0, 0.5, 0), size: SIMD3<Double>(1, 0, 1)
        )
        let model = ParametricModel(kind: .generic, size: SIMD3<Double>(1, 1, 1), parts: [good, broken, flat])
        #expect(ParametricSceneKitNodeBuilder.node(for: model).childNodes.count == 1)
    }

    @Test("the generic fallback's node is the item's size within 1 mm")
    func genericFallbackBounds() {
        let request = sceneKitBuilderRequest(width: 120, depth: 45, height: 75)
        let node = ParametricSceneKitNodeBuilder.node(for: ParametricModel.genericFallback(for: request))
        #expect(sceneKitBuilderIsClose(sceneKitBuilderExtent(of: node), request.sizeMeters))
        let (minimum, _) = node.boundingBox
        #expect(abs(minimum.y) <= 0.001)
    }

    @Test("a part turned a quarter turn swaps its width and depth in the bounds")
    func rotatedPartBounds() {
        let part = ParametricPart(
            name: "top", primitive: .box, role: .wood, center: SIMD3<Double>(0, 0.25, 0),
            size: SIMD3<Double>(1.0, 0.5, 0.2), yawRadians: .pi / 2
        )
        let model = ParametricModel(kind: .generic, size: SIMD3<Double>(0.2, 0.5, 1.0), parts: [part])
        let node = ParametricSceneKitNodeBuilder.node(for: model)
        #expect(sceneKitBuilderIsClose(sceneKitBuilderExtent(of: node), SIMD3<Double>(0.2, 0.5, 1.0)))
    }

    @Test("unit shapes are scaled to the part's size")
    func unitShapesScaled() {
        let part = ParametricPart(
            name: "pot", primitive: .cylinder, role: .ceramic, center: SIMD3<Double>(0, 0.2, 0),
            size: SIMD3<Double>(0.3, 0.4, 0.2)
        )
        let model = ParametricModel(kind: .plant, size: SIMD3<Double>(0.3, 0.4, 0.2), parts: [part])
        let node = ParametricSceneKitNodeBuilder.node(for: model)
        #expect(sceneKitBuilderIsClose(sceneKitBuilderExtent(of: node), SIMD3<Double>(0.3, 0.4, 0.2)))
    }

    @Test("parts with the same shape and material share one geometry")
    func geometryShared() throws {
        let legs = (1...4).map { index in
            ParametricPart(
                name: "leg.\(index)", primitive: .cylinder, role: .metal,
                center: SIMD3<Double>(Double(index) * 0.1 - 0.25, 0.1, 0), size: SIMD3<Double>(0.03, 0.2, 0.03)
            )
        }
        let model = ParametricModel(kind: .generic, size: SIMD3<Double>(0.6, 0.2, 0.1), parts: legs)
        let node = ParametricSceneKitNodeBuilder.node(for: model)
        let first = try #require(node.childNodes.first?.geometry)
        #expect(node.childNodes.allSatisfy { $0.geometry === first })
    }

    @Test("a chamfer is clamped to half the shortest side")
    func chamferClamped() {
        let size = SIMD3<Double>(1, 0.1, 0.5)
        #expect(ParametricSceneKitNodeBuilder.clampedChamfer(0.2, size: size) == 0.05)
        #expect(ParametricSceneKitNodeBuilder.clampedChamfer(0.02, size: size) == 0.02)
        #expect(ParametricSceneKitNodeBuilder.clampedChamfer(-1, size: size) == 0)
        #expect(ParametricSceneKitNodeBuilder.clampedChamfer(.nan, size: size) == 0)
    }

    @Test("glass is a transparent, double-sided physically based material")
    func glassMaterial() {
        let material = ParametricSceneKitMaterials.material(for: .glass, color: .neutral)
        #expect(material.lightingModel == .physicallyBased)
        #expect(material.isDoubleSided)
        #expect(!material.writesToDepthBuffer)
        #expect(material.transparency < 1)
        let wood = ParametricSceneKitMaterials.material(for: .wood, color: .neutral)
        #expect(wood.transparency == 1)
        #expect(wood.writesToDepthBuffer)
    }

    // MARK: Cache

    @Test("the cache builds a request once and hands out clones that share geometry")
    func cacheClonesShareGeometry() throws {
        let builder = SceneKitBuilderCountingBuilder()
        let cache = ParametricNodeCache(builder: builder)
        let request = sceneKitBuilderRequest()
        let first = cache.node(for: request)
        let second = cache.node(for: request)
        #expect(builder.builtRequests.count == 1)
        #expect(first !== second)
        let firstGeometry = try #require(first.childNodes.first?.geometry)
        #expect(second.childNodes.first?.geometry === firstGeometry)
    }

    @Test("the cache drops the least recently used model when full")
    func cacheBounded() {
        let builder = SceneKitBuilderCountingBuilder()
        let cache = ParametricNodeCache(builder: builder, maximumEntries: 2)
        let small = sceneKitBuilderRequest(width: 50)
        let medium = sceneKitBuilderRequest(width: 100)
        let large = sceneKitBuilderRequest(width: 150)
        _ = cache.node(for: small)
        _ = cache.node(for: medium)
        _ = cache.node(for: small)  // `medium` is now the least recently used
        _ = cache.node(for: large)
        #expect(cache.count == 2)
        _ = cache.node(for: small)
        #expect(builder.builtRequests.count == 3)
        _ = cache.node(for: medium)
        #expect(builder.builtRequests.count == 4)
    }
}
