import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Plan symbol builder")
struct PlanSymbolBuilderTests {
    private func planSymbolPart(
        _ name: String,
        _ primitive: ParametricPrimitive = .box,
        role: ParametricMaterialRole = .fabric,
        x: Double, y: Double, z: Double,
        width: Double, height: Double, depth: Double,
        pitch: Double = 0,
        yaw: Double = 0
    ) -> ParametricPart {
        ParametricPart(
            name: name, primitive: primitive, role: role,
            center: SIMD3<Double>(x, y, z), size: SIMD3<Double>(width, height, depth),
            pitchRadians: pitch, yawRadians: yaw
        )
    }

    /// 2.0 x 0.9 m sofa: back along -Z, armrests left and right, two seat cushions.
    private func planSymbolSofa() -> ParametricModel {
        ParametricModel(
            kind: .sofa,
            size: SIMD3<Double>(2, 0.8, 0.9),
            parts: [
                planSymbolPart("base", x: 0, y: 0.2, z: 0, width: 2, height: 0.4, depth: 0.9),
                planSymbolPart("back", x: 0, y: 0.6, z: -0.375, width: 1.6, height: 0.4, depth: 0.15),
                planSymbolPart("armrest.1", x: -0.9, y: 0.5, z: 0, width: 0.2, height: 0.2, depth: 0.9),
                planSymbolPart("armrest.2", x: 0.9, y: 0.5, z: 0, width: 0.2, height: 0.2, depth: 0.9),
                planSymbolPart("seatCushion.1", .roundedBox(cornerRadius: 0.03), role: .cushion,
                               x: -0.4, y: 0.5, z: 0.075, width: 0.8, height: 0.2, depth: 0.7),
                planSymbolPart("seatCushion.2", .roundedBox(cornerRadius: 0.03), role: .cushion,
                               x: 0.4, y: 0.5, z: 0.075, width: 0.8, height: 0.2, depth: 0.7),
            ]
        )
    }

    private func planSymbolRectangles(_ symbol: PlanSymbol) -> [PlanSymbolRectangle] {
        symbol.shapes.compactMap { shape in
            if case .rectangle(let rectangle) = shape { rectangle } else { nil }
        }
    }

    private func planSymbolLines(_ symbol: PlanSymbol) -> [PlanSymbolLine] {
        symbol.shapes.compactMap { shape in
            if case .line(let line) = shape { line } else { nil }
        }
    }

    @Test("every shape of every kind stays inside the footprint")
    func shapesStayInsideFootprint() {
        for kind in ParametricFurnitureKind.allCases {
            let model = ParametricFurnitureModelBuilder().model(for: parametricSampleRequest(for: kind))
            let symbol = PlanSymbolBuilder.symbol(for: model)
            #expect(symbol.isContained(tolerance: 1e-6), "kind \(kind.rawValue)")
            #expect(!symbol.shapes.isEmpty, "kind \(kind.rawValue)")
        }
    }

    @Test("every shape stays inside the footprint for a front on each side")
    func shapesStayInsideForEveryFront() {
        let fronts: [FurnitureFront] = [.positiveZ, .positiveX, .negativeZ, .negativeX]
        for front in fronts {
            let model = ParametricFurnitureModelBuilder().model(for: parametricSampleRequest(for: .wardrobe, front: front))
            let symbol = PlanSymbolBuilder.symbol(for: model)
            #expect(symbol.isContained(tolerance: 1e-6))
            #expect(symbol.widthMeters == model.size.x)
            #expect(symbol.depthMeters == model.size.z)
        }
    }

    @Test("the symbol is deterministic")
    func symbolIsDeterministic() {
        let model = planSymbolSofa()
        #expect(PlanSymbolBuilder.symbol(for: model) == PlanSymbolBuilder.symbol(for: model))
    }

    @Test("the generic fallback is one rounded rectangle filling the footprint")
    func genericFallbackIsOneRoundedRectangle() {
        let request = parametricRequest(.table, "Thing", 120, 60, 40)
        let model = ParametricModel.genericFallback(for: request)
        let symbol = PlanSymbolBuilder.symbol(for: model)
        let rectangles = planSymbolRectangles(symbol)
        #expect(symbol.shapes.count == 1)
        #expect(rectangles.count == 1)
        #expect(abs((rectangles.first?.width ?? 0) - 1.2) < 1e-9)
        #expect(abs((rectangles.first?.depth ?? 0) - 0.6) < 1e-9)
        #expect((rectangles.first?.cornerRadius ?? 0) > 0)
        #expect(rectangles.first?.fill?.role == .panel)
    }

    @Test("a sofa shows its back and armrests around the seat cushions")
    func sofaShowsBackAndArmrests() {
        let symbol = PlanSymbolBuilder.symbol(for: planSymbolSofa())
        let rectangles = planSymbolRectangles(symbol)
        func named(_ name: String) -> PlanSymbolRectangle? { rectangles.first { $0.name == name } }
        guard let back = named("back"), let left = named("armrest.1"), let right = named("armrest.2"),
              let cushion = named("seatCushion.1"), let secondCushion = named("seatCushion.2")
        else {
            Issue.record("a sofa part is missing from the symbol")
            return
        }
        #expect(back.center.y < cushion.center.y)
        #expect(left.center.x < cushion.center.x - cushion.width / 2 + 1e-9)
        #expect(right.center.x > secondCushion.center.x + secondCushion.width / 2 - 1e-9)
    }

    @Test("higher parts are drawn after lower ones")
    func higherPartsComeLast() {
        let symbol = PlanSymbolBuilder.symbol(for: planSymbolSofa())
        let names = symbol.shapes.map(\.name)
        let cushionIndex = names.firstIndex(of: "seatCushion.1") ?? -1
        let baseIndex = names.firstIndex(of: "base") ?? Int.max
        let backIndex = names.firstIndex(of: "back") ?? -1
        #expect(baseIndex < cushionIndex || !names.contains("base"))
        #expect(backIndex > cushionIndex)
    }

    @Test("shapes are filled with the palette colour of their role")
    func shapesUsePaletteColors() {
        let red = FurnitureColor(red: 1, green: 0, blue: 0)
        var model = planSymbolSofa()
        model.palette = model.palette.setting(red, for: .cushion)
        let rectangles = planSymbolRectangles(PlanSymbolBuilder.symbol(for: model))
        let cushion = rectangles.first { $0.name == "seatCushion.1" }
        #expect(cushion?.fill?.color == red)
        #expect(cushion?.fill?.role == .cushion)
    }

    @Test("a part fully covered by a later opaque part is dropped, a glass cover is not")
    func coveredPartsAreDropped() {
        let hidden = planSymbolPart("body", x: 0, y: 0.1, z: 0, width: 0.5, height: 0.2, depth: 0.5)
        let cover = planSymbolPart("slab", role: .panel, x: 0, y: 0.5, z: 0, width: 1, height: 0.1, depth: 1)
        let opaque = ParametricModel(kind: .generic, size: SIMD3<Double>(1, 0.6, 1), parts: [hidden, cover])
        #expect(PlanSymbolBuilder.symbol(for: opaque).shapes.map(\.name) == ["slab"])

        let glass = planSymbolPart("slab", role: .glass, x: 0, y: 0.5, z: 0, width: 1, height: 0.1, depth: 1)
        let seeThrough = ParametricModel(kind: .generic, size: SIMD3<Double>(1, 0.6, 1), parts: [hidden, glass])
        #expect(PlanSymbolBuilder.symbol(for: seeThrough).shapes.map(\.name) == ["body", "slab"])
    }

    @Test("cylinders and cones become ellipses, boxes rectangles")
    func primitivesProjectToTheRightShapes() {
        let model = ParametricModel(
            kind: .plant,
            size: SIMD3<Double>(0.4, 0.8, 0.4),
            parts: [
                planSymbolPart("pot", .cylinder, role: .ceramic, x: 0, y: 0.15, z: 0, width: 0.3, height: 0.3, depth: 0.3),
                planSymbolPart("foliage", .ellipsoid, role: .foliage, x: 0, y: 0.55, z: 0, width: 0.4, height: 0.5, depth: 0.4),
            ]
        )
        let symbol = PlanSymbolBuilder.symbol(for: model)
        let isEllipse: [Bool] = symbol.shapes.map { if case .ellipse = $0 { true } else { false } }
        #expect(isEllipse.count == 2)
        #expect(isEllipse.allSatisfy { $0 })
        #expect(symbol.isContained())
    }

    @Test("a pitched part uses the axis-aligned box of its rotated box")
    func pitchedPartUsesAxisAlignedExtents() {
        let tilted = planSymbolPart("back", x: 0, y: 0.5, z: 0, width: 1, height: 0.4, depth: 0.1, pitch: 0.3)
        let model = ParametricModel(kind: .generic, size: SIMD3<Double>(1, 1, 1), parts: [tilted])
        let rectangles = planSymbolRectangles(PlanSymbolBuilder.symbol(for: model))
        let half = tilted.axisAlignedHalfExtents
        #expect(rectangles.count == 1)
        #expect(abs((rectangles.first?.depth ?? 0) - 2 * half.z) < 1e-9)
        #expect(rectangles.first?.yawRadians == 0)
    }

    @Test("unusable parts are skipped")
    func unusablePartsAreSkipped() {
        let broken = planSymbolPart("body", x: 0, y: 0.1, z: 0, width: .nan, height: 0.2, depth: 0.5)
        let good = planSymbolPart("slab", x: 0, y: 0.1, z: 0, width: 0.4, height: 0.2, depth: 0.4)
        let model = ParametricModel(kind: .generic, size: SIMD3<Double>(1, 1, 1), parts: [broken, good])
        #expect(PlanSymbolBuilder.symbol(for: model).shapes.map(\.name) == ["slab"])
    }

    @Test("an empty model gives an empty symbol with the footprint size")
    func emptyModel() {
        let model = ParametricModel(kind: .generic, size: SIMD3<Double>(1, 1, 0.5), parts: [])
        let symbol = PlanSymbolBuilder.symbol(for: model)
        #expect(symbol.shapes.isEmpty)
        #expect(symbol.widthMeters == 1)
        #expect(symbol.depthMeters == 0.5)
    }

    @Test("a table shows only its top")
    func tableShowsOnlyItsTop() {
        let model = ParametricModel(
            kind: .diningTable,
            size: SIMD3<Double>(1.6, 0.75, 0.9),
            parts: [
                planSymbolPart("top", role: .wood, x: 0, y: 0.72, z: 0, width: 1.6, height: 0.04, depth: 0.9),
                planSymbolPart("leg.1", role: .wood, x: -0.7, y: 0.35, z: -0.4, width: 0.06, height: 0.7, depth: 0.06),
                planSymbolPart("leg.2", role: .wood, x: 0.7, y: 0.35, z: 0.4, width: 0.06, height: 0.7, depth: 0.06),
            ]
        )
        #expect(PlanSymbolBuilder.symbol(for: model).shapes.map(\.name) == ["top"])
    }

    @Test("a wardrobe with three door parts gets two divisions along its front")
    func wardrobeDivisionsFromDoorParts() {
        let doors: [ParametricPart] = (0..<3).map { index in
            let x: Double = -0.5 + Double(index) * 0.5
            return planSymbolPart("door.\(index + 1)", role: .panel, x: x, y: 1, z: 0.28, width: 0.5, height: 2, depth: 0.04)
        }
        let body = planSymbolPart("body", role: .panel, x: 0, y: 1, z: -0.02, width: 1.5, height: 2, depth: 0.56)
        let model = ParametricModel(kind: .wardrobe, size: SIMD3<Double>(1.5, 2, 0.6), parts: [body] + doors)
        let symbol = PlanSymbolBuilder.symbol(for: model)
        let lines = planSymbolLines(symbol)
        #expect(lines.count == 2)
        let xs = lines.map { $0.start.x }.sorted()
        #expect(abs(xs[0] - -0.25) < 1e-9)
        #expect(abs(xs[1] - 0.25) < 1e-9)
        #expect(lines.allSatisfy { $0.start.y == 0.3 && $0.end.y < $0.start.y })
        #expect(symbol.isContained())
    }

    @Test("a sideboard without door parts gets one division per about 50 cm")
    func sideboardDivisionsFromWidth() {
        let body = planSymbolPart("body", role: .panel, x: 0, y: 0.35, z: 0, width: 1.5, height: 0.7, depth: 0.4)
        let model = ParametricModel(kind: .sideboard, size: SIMD3<Double>(1.5, 0.7, 0.4), parts: [body])
        #expect(planSymbolLines(PlanSymbolBuilder.symbol(for: model)).count == 2)
    }

    @Test("a single door gets no division")
    func singleDoorNoDivision() {
        let body = planSymbolPart("body", role: .panel, x: 0, y: 0.35, z: 0, width: 0.5, height: 0.7, depth: 0.4)
        let model = ParametricModel(kind: .kitchenCabinet, size: SIMD3<Double>(0.5, 0.7, 0.4), parts: [body])
        #expect(planSymbolLines(PlanSymbolBuilder.symbol(for: model)).isEmpty)
    }

    @Test("a bed shows its pillows at the head with an outline each")
    func bedShowsPillowsAtTheHead() {
        let model = ParametricModel(
            kind: .bed,
            size: SIMD3<Double>(1.6, 0.5, 2.0),
            parts: [
                planSymbolPart("mattress", role: .mattress, x: 0, y: 0.3, z: 0, width: 1.5, height: 0.2, depth: 1.9),
                planSymbolPart("pillow.1", .roundedBox(cornerRadius: 0.05), role: .bedding,
                               x: -0.38, y: 0.45, z: -0.75, width: 0.6, height: 0.1, depth: 0.35),
                planSymbolPart("pillow.2", .roundedBox(cornerRadius: 0.05), role: .bedding,
                               x: 0.38, y: 0.45, z: -0.75, width: 0.6, height: 0.1, depth: 0.35),
            ]
        )
        let symbol = PlanSymbolBuilder.symbol(for: model)
        let pillows = planSymbolRectangles(symbol).filter { $0.name.hasPrefix("pillow") }
        #expect(pillows.count == 2)
        #expect(pillows.allSatisfy { $0.center.y < 0 })
        #expect(planSymbolLines(symbol).count == 8)
        #expect(symbol.isContained())
    }

    @Test("a quarter-turned model gives a consistent symbol")
    func quarterTurnKeepsSymbolConsistent() {
        let model = planSymbolSofa()
        let turned = model.rotated(byQuarterTurns: 1)
        let symbol = PlanSymbolBuilder.symbol(for: model)
        let turnedSymbol = PlanSymbolBuilder.symbol(for: turned)
        #expect(turnedSymbol.widthMeters == model.size.z)
        #expect(turnedSymbol.depthMeters == model.size.x)
        #expect(turnedSymbol.shapes.map(\.name) == symbol.shapes.map(\.name))
        #expect(turnedSymbol.isContained())
        let before = planSymbolRectangles(symbol)
        let after = planSymbolRectangles(turnedSymbol)
        #expect(before.count == after.count)
        for (original, moved) in zip(before, after) {
            // One right-handed quarter turn maps (x, z) to (z, -x).
            #expect(abs(moved.center.x - original.center.y) < 1e-9)
            #expect(abs(moved.center.y - -original.center.x) < 1e-9)
        }
    }
}
