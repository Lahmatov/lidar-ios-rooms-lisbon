import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Parametric model foundation")
struct ParametricFoundationTests {
    private func parametricFoundationRequest(
        width: Double = 200,
        depth: Double = 90,
        height: Double = 80
    ) -> ParametricModelRequest {
        ParametricModelRequest(category: .sofa, name: "Test sofa", widthCm: width, depthCm: depth, heightCm: height)
    }

    private func parametricFoundationPart(
        center: SIMD3<Double>,
        size: SIMD3<Double>,
        pitch: Double = 0,
        yaw: Double = 0
    ) -> ParametricPart {
        ParametricPart(
            name: "part", primitive: .box, role: .wood, center: center, size: size, pitchRadians: pitch, yawRadians: yaw
        )
    }

    private func parametricFoundationIsClose(_ lhs: SIMD3<Double>, _ rhs: SIMD3<Double>) -> Bool {
        let delta = lhs - rhs
        return (delta * delta).sum().squareRoot() < 1e-9
    }

    @Test("a request copies the item's category, name, size, colour and front")
    func requestFromItem() {
        let item = FurnitureItem(
            name: "KIVIK", category: .sofa, widthCm: 228, depthCm: 95, heightCm: 83,
            front: .negativeX, color: FurnitureColor(red: 0.1, green: 0.2, blue: 0.3), source: .ikea
        )
        let request = ParametricModelRequest(item: item)
        #expect(request.category == .sofa)
        #expect(request.name == "KIVIK")
        #expect(request.front == .negativeX)
        #expect(request.color == item.color)
        #expect(parametricFoundationIsClose(request.sizeMeters, SIMD3<Double>(2.28, 0.83, 0.95)))
        #expect(request.isUsable)
    }

    @Test("unusable dimensions become the minimum side", arguments: [0.0, -5.0, Double.nan, Double.infinity])
    func unusableSize(value: Double) {
        let request = parametricFoundationRequest(width: value)
        #expect(!request.isUsable)
        #expect(request.sizeMeters.x == ParametricModel.minimumSideMeters)
    }

    @Test("the generic fallback fills the item's box and is contained")
    func genericFallback() {
        let request = parametricFoundationRequest()
        let model = ParametricModel.genericFallback(for: request)
        #expect(model.kind == .generic)
        #expect(model.parts.count == 1)
        #expect(model.isContained())
        #expect(parametricFoundationIsClose(model.size, request.sizeMeters))
        #expect(model.palette.color(for: .panel) == request.color)
        #expect(ParametricFurnitureModelBuilder().model(for: request).isContained())
    }

    @Test("an unrotated part's half extents are half its size")
    func plainExtents() {
        let part = parametricFoundationPart(center: .zero, size: SIMD3<Double>(2, 4, 6))
        #expect(parametricFoundationIsClose(part.axisAlignedHalfExtents, SIMD3<Double>(1, 2, 3)))
    }

    @Test("a quarter turn about Y swaps the x and z extents")
    func yawExtents() {
        let part = parametricFoundationPart(center: .zero, size: SIMD3<Double>(2, 4, 6), yaw: .pi / 2)
        #expect(parametricFoundationIsClose(part.axisAlignedHalfExtents, SIMD3<Double>(3, 2, 1)))
    }

    @Test("a quarter tilt about X swaps the y and z extents")
    func pitchExtents() {
        let part = parametricFoundationPart(center: .zero, size: SIMD3<Double>(2, 4, 6), pitch: .pi / 2)
        #expect(parametricFoundationIsClose(part.axisAlignedHalfExtents, SIMD3<Double>(1, 3, 2)))
    }

    @Test("a part outside the item's box is not contained")
    func containment() {
        let size = SIMD3<Double>(1, 1, 1)
        let inside = parametricFoundationPart(center: SIMD3<Double>(0, 0.5, 0), size: size)
        let outside = parametricFoundationPart(center: SIMD3<Double>(0.2, 0.5, 0), size: size)
        let unusable = parametricFoundationPart(center: SIMD3<Double>(0, 0.5, 0), size: SIMD3<Double>(1, 0, 1))
        #expect(ParametricModel(kind: .generic, size: size, parts: [inside]).isContained())
        #expect(!ParametricModel(kind: .generic, size: size, parts: [outside]).isContained())
        #expect(!ParametricModel(kind: .generic, size: size, parts: [inside, unusable]).isContained())
        #expect(!ParametricModel(kind: .generic, size: size, parts: []).isContained())
    }

    @Test("one quarter turn takes the +Z side to +X and swaps width and depth")
    func quarterTurn() throws {
        let front = parametricFoundationPart(center: SIMD3<Double>(0, 0.1, 0.4), size: SIMD3<Double>(1.8, 0.2, 0.1))
        let model = ParametricModel(kind: .sofa, size: SIMD3<Double>(2, 0.8, 0.9), parts: [front])
        let turned = model.rotated(byQuarterTurns: 1)
        let part = try #require(turned.parts.first)
        #expect(parametricFoundationIsClose(turned.size, SIMD3<Double>(0.9, 0.8, 2)))
        #expect(parametricFoundationIsClose(part.center, SIMD3<Double>(0.4, 0.1, 0)))
        #expect(turned.isContained())
        #expect(model.rotated(byQuarterTurns: 4) == model)
        #expect(model.rotated(byQuarterTurns: -1) == model.rotated(byQuarterTurns: 3))
    }

    @Test("every role has a colour and a surface in range")
    func roles() {
        for role in ParametricMaterialRole.allCases {
            let surface = role.surface
            #expect((0...1).contains(surface.roughness))
            #expect((0...1).contains(surface.metalness))
            #expect(surface.opacity > 0 && surface.opacity <= 1)
            #expect(ParametricPalette().color(for: role) == role.defaultColor)
        }
        let red = FurnitureColor(red: 1, green: 0, blue: 0)
        #expect(ParametricPalette().setting(red, for: .fabric).color(for: .fabric) == red)
    }
}
