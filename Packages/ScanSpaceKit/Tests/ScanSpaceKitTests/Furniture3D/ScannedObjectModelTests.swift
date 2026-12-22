import Foundation
import simd
import Testing
@testable import ScanSpaceKit

private func scannedObject(
    _ category: String, width: Double = 2.004, depth: Double = 0.9, height: Double = 0.8
) -> FloorPlan.ExistingObject {
    FloorPlan.ExistingObject(
        category: category, center: PlanPoint(x: 1, z: 2), elevation: 0.3, width: width, depth: depth, height: height
    )
}

@Suite("Scanned objects as furniture models")
struct ScannedObjectModelTests {
    @Test("a scanned sofa is a sofa in its measured size and in grey")
    func sofa() throws {
        let request = try #require(ParametricModelRequest(scannedObject: scannedObject(PlanObjectCategory.sofa)))
        #expect(request.category == .sofa)
        #expect(request.front == .positiveZ)
        #expect(request.color == Scene3DAppearance.standard.objectDefault.color)
        #expect(parametricIsClose(request.widthCm, 200.4))
        #expect(parametricIsClose(request.depthCm, 90))
        #expect(parametricIsClose(request.heightCm, 80))
        #expect(parametricBuild(request).kind == .sofa)
    }

    @Test("every furniture category of a scan has a model of more than one part")
    func furnitureCategories() throws {
        let withoutModel = [PlanObjectCategory.fireplace, PlanObjectCategory.stairs]
        for category in PlanObjectCategory.all where !withoutModel.contains(category) {
            let request = try #require(ParametricModelRequest(scannedObject: scannedObject(category)), "\(category)")
            let model = parametricBuild(request)
            #expect(model.kind != .generic, "\(category)")
            #expect(model.parts.count > 1, "\(category)")
        }
    }

    @Test(
        "objects without a furniture model stay boxes",
        arguments: [PlanObjectCategory.fireplace, PlanObjectCategory.stairs, PlanObjectCategory.unknown, "lamp"]
    )
    func otherCategories(category: String) {
        #expect(ParametricModelRequest(scannedObject: scannedObject(category)) == nil)
    }

    @Test("an unusable size stays a box")
    func unusableSize() {
        let flat = scannedObject(PlanObjectCategory.sofa, depth: 0)
        let broken = scannedObject(PlanObjectCategory.sofa, height: .nan)
        #expect(ParametricModelRequest(scannedObject: flat) == nil)
        #expect(ParametricModelRequest(scannedObject: broken) == nil)
    }

    @Test("the 3D shell's solid and the 2D plan's shape use the same model")
    func solidAndShapeAgree() throws {
        let plan = FloorPlan(objects: [scannedObject(PlanObjectCategory.bed), scannedObject(PlanObjectCategory.stairs)])
        let shell = PlanSolidBuilder.makeShell(for: plan)
        let solidRequests = shell.solids.map { ParametricModelRequest(scannedSolid: $0) }
        let layout = PlanLayoutTestSupport.layout(plan)
        let shapeRequests = layout.objects.map { $0.parametric }
        let bed = ParametricModelRequest(scannedObject: scannedObject(PlanObjectCategory.bed))
        #expect(bed != nil)
        #expect(solidRequests == [bed, nil])
        #expect(shapeRequests == [bed, nil])
    }

    @Test("walls have no furniture model")
    func walls() {
        let wall = PlanSolid(
            kind: .wall, elementID: UUID(), center: SIMD3<Double>(0, 1, 0), size: SIMD3<Double>(2, 2, 0.1),
            rotationRadians: 0, category: PlanObjectCategory.sofa
        )
        #expect(ParametricModelRequest(scannedSolid: wall) == nil)
    }
}
