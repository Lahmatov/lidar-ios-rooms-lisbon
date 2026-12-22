import Foundation
import Testing
@testable import ScanSpaceKit

/// Expected grid of a cube shelf of the given size (centimetres).
struct ParametricCubeGrid: Sendable, CustomTestStringConvertible {
    var width: Double
    var height: Double
    var columns: Int
    var rows: Int

    var testDescription: String { "\(width)x\(height) cm" }
}

@Suite("Parametric builder proportions")
struct ParametricBuilderProportionTests {
    private func parametricTop(of part: ParametricPart) -> Double {
        part.center.y + part.axisAlignedHalfExtents.y
    }

    private func parametricBottom(of part: ParametricPart) -> Double {
        part.center.y - part.axisAlignedHalfExtents.y
    }

    @Test("a sofa's seat is between 25 % and 70 % of its height", arguments: [
        (220.0, 95.0, 85.0), (180, 88, 66), (228, 95, 83), (160, 80, 100),
    ])
    func sofaSeatHeight(width: Double, depth: Double, height: Double) throws {
        let model = parametricBuild(parametricRequest(.sofa, "Sofa", width, depth, height))
        let cushion = try #require(parametricParts("seatCushion", in: model).first)
        let share: Double = parametricTop(of: cushion) / model.size.y
        #expect(share >= 0.25 && share <= 0.7, "seat at \(share)")
    }

    @Test("a chair's seat is between 25 % and 70 % of its height")
    func chairSeatHeight() throws {
        let model = parametricBuild(parametricSampleRequest(for: .chair))
        let seat = try #require(parametricParts("seat", in: model).first)
        let share: Double = parametricTop(of: seat) / model.size.y
        #expect(share >= 0.25 && share <= 0.7)
        #expect(parametricParts("leg", in: model).count == 4)
    }

    @Test(
        "sofa seat cushions follow the width (about one per 65-70 cm, 1 to 5)",
        arguments: [(100.0, 1), (178, 2), (190, 2), (228, 3), (300, 4), (1_000, 5)]
    )
    func seatCushions(width: Double, expected: Int) {
        let model = parametricBuild(parametricRequest(.sofa, "Sofa", width, 95, 85))
        #expect(parametricParts("seatCushion", in: model).count == expected)
        #expect(parametricParts("backCushion", in: model).count == expected)
        #expect(parametricParts("armrest", in: model).count == 2)
    }

    @Test("a sofa has four legs up to 2 m wide and six beyond", arguments: [(180.0, 4), (228, 6)])
    func sofaLegs(width: Double, expected: Int) {
        let model = parametricBuild(parametricRequest(.sofa, "Sofa", width, 95, 85))
        #expect(parametricParts("leg", in: model).count == expected)
    }

    @Test("a corner sofa has a chaise and seats along the main run")
    func cornerSofa() {
        let model = parametricBuild(parametricRequest(.sofa, "FRIHETEN corner sofa-bed", 230, 151, 66))
        #expect(model.kind == .cornerSofa)
        #expect(parametricParts("chaise", in: model).count == 1)
        #expect(!parametricParts("seatCushion", in: model).isEmpty)
        #expect(parametricParts("armrest", in: model).count == 1)
    }

    @Test("an office chair has a seat, a back, a gas pole and a five-arm star base")
    func officeChair() {
        let model = parametricBuild(parametricSampleRequest(for: .officeChair))
        #expect(parametricParts("seat", in: model).count == 1)
        #expect(parametricParts("back", in: model).count == 1)
        #expect(parametricParts("pole", in: model).count == 1)
        #expect(parametricParts("base", in: model).count == 5)
    }

    @Test("a table top is thinner than 15 % of the height", arguments: [
        ParametricFurnitureKind.diningTable, .desk, .coffeeTable, .sideTable,
    ])
    func tableTop(kind: ParametricFurnitureKind) throws {
        for height in [30.0, 45, 75, 110] {
            let request = parametricResized(parametricSampleRequest(for: kind), width: 120, depth: 70, height: height)
            let model = parametricBuild(request)
            let top = try #require(parametricParts("top", in: model).first)
            let share: Double = top.size.y / model.size.y
            #expect(share < 0.15, "\(kind.rawValue) at \(height) cm: top is \(share)")
            #expect(parametricIsClose(parametricTop(of: top), model.size.y, tolerance: 1e-9))
        }
    }

    @Test("a dining table stands on four legs")
    func diningTableLegs() {
        let model = parametricBuild(parametricSampleRequest(for: .diningTable))
        #expect(parametricParts("leg", in: model).count == 4)
    }

    @Test("a wide desk stands on legs, a narrow one on side panels")
    func deskSupports() {
        let wide = parametricBuild(parametricRequest(.desk, "BEKANT desk 160x80", 160, 80, 75))
        #expect(parametricParts("leg", in: wide).count == 4)
        let narrow = parametricBuild(parametricRequest(.desk, "MICKE desk", 105, 50, 75))
        #expect(parametricParts("sidePanel", in: narrow).count == 2)
    }

    @Test(
        "wardrobe doors follow the width (about one per 50 cm), each with a handle",
        arguments: [(40.0, 1), (78, 2), (100, 2), (150, 3), (200, 4), (1_000, 8)]
    )
    func wardrobeDoors(width: Double, expected: Int) {
        let model = parametricBuild(parametricRequest(.wardrobe, "Wardrobe", width, 58, 201))
        #expect(parametricParts("door", in: model).count == expected)
        #expect(parametricParts("handle", in: model).count == expected)
        #expect(parametricParts("plinth", in: model).count == 1)
    }

    @Test(
        "chest drawers follow the height (about one per 20 cm) and two columns when wide",
        arguments: [(80.0, 78.0, 3), (160, 78, 6), (108, 131, 6), (80, 30, 1), (80, 300, 8)]
    )
    func chestDrawers(width: Double, height: Double, expected: Int) {
        let model = parametricBuild(parametricRequest(.storage, "Chest of drawers", width, 48, height))
        #expect(parametricParts("drawer", in: model).count == expected)
        #expect(parametricParts("handle", in: model).count == expected)
    }

    @Test("bookcase shelves follow the height", arguments: [(202.0, 5), (106, 3), (40, 1)])
    func bookcaseShelves(height: Double, compartments: Int) {
        let model = parametricBuild(parametricRequest(.bookshelf, "BILLY bookcase", 80, 28, height))
        // Boards: the bottom shelf, the shelves between compartments and the top.
        #expect(parametricParts("shelf", in: model).count == compartments)
        #expect(parametricParts("top", in: model).count == 1)
        #expect(parametricParts("sidePanel", in: model).count == 2)
        #expect(parametricParts("backPanel", in: model).count == 1)
    }

    @Test("a cube shelf is a grid of about 37 cm cells", arguments: [
        ParametricCubeGrid(width: 77, height: 77, columns: 2, rows: 2),
        ParametricCubeGrid(width: 77, height: 147, columns: 2, rows: 4),
        ParametricCubeGrid(width: 147, height: 147, columns: 4, rows: 4),
    ])
    func cubeShelf(grid: ParametricCubeGrid) {
        let model = parametricBuild(parametricRequest(.bookshelf, "KALLAX shelf unit", grid.width, 39, grid.height))
        #expect(parametricParts("sidePanel", in: model).count == grid.columns + 1)
        // Horizontal boards: `rows` shelves (bottom included) plus the top.
        #expect(parametricParts("shelf", in: model).count == grid.rows)
        #expect(parametricParts("top", in: model).count == 1)
    }

    @Test("a bed has one pillow below 120 cm and two from 120 cm", arguments: [
        (90.0, 1), (96, 1), (119, 1), (120, 2), (166, 2), (209, 2),
    ])
    func pillows(width: Double, expected: Int) {
        let model = parametricBuild(parametricRequest(.bed, "Bed", width, 209, 100))
        #expect(parametricParts("pillow", in: model).count == expected)
        #expect(parametricParts("mattress", in: model).count == 1)
        #expect(parametricParts("headboard", in: model).count == 1)
        #expect(parametricParts("duvet", in: model).count == 1)
    }

    @Test("the mattress lies on the frame and the pillows on the mattress")
    func bedLayers() throws {
        let model = parametricBuild(parametricSampleRequest(for: .bed))
        let frame = try #require(parametricParts("frame", in: model).first)
        let mattress = try #require(parametricParts("mattress", in: model).first)
        let pillow = try #require(parametricParts("pillow", in: model).first)
        #expect(parametricIsClose(parametricBottom(of: mattress), parametricTop(of: frame), tolerance: 1e-9))
        #expect(parametricIsClose(parametricBottom(of: pillow), parametricTop(of: mattress), tolerance: 1e-9))
    }

    @Test("a crib has a mattress, four posts and slatted rails")
    func crib() {
        let model = parametricBuild(parametricSampleRequest(for: .crib))
        #expect(parametricParts("mattress", in: model).count == 1)
        #expect(parametricParts("leg", in: model).count == 4)
        #expect(parametricParts("rail", in: model).count > 8)
    }

    @Test("a lamp has a base, a pole and a cone shade at the top")
    func lamp() throws {
        let model = parametricBuild(parametricSampleRequest(for: .lamp))
        let shade = try #require(parametricParts("shade", in: model).first)
        if case .cone = shade.primitive {} else { Issue.record("the shade is not a cone") }
        #expect(parametricIsClose(parametricTop(of: shade), model.size.y, tolerance: 1e-9))
        #expect(parametricParts("pole", in: model).count == 1)
        #expect(parametricParts("base", in: model).count == 1)
    }

    @Test("a rug is one thin slab that fills its footprint")
    func rug() throws {
        let request = parametricSampleRequest(for: .rug)
        let model = parametricBuild(request)
        let slab = try #require(parametricParts("slab", in: model).first)
        #expect(model.parts.count == 1)
        #expect(parametricIsClose(slab.size, request.sizeMeters))
    }

    @Test("a plant has a pot and ellipsoid foliage")
    func plant() {
        let model = parametricBuild(parametricSampleRequest(for: .plant))
        #expect(parametricParts("pot", in: model).count == 1)
        let foliage = parametricParts("foliage", in: model)
        #expect(!foliage.isEmpty)
        #expect(foliage.allSatisfy { $0.primitive == .ellipsoid })
    }

    @Test("a television is a thin screen on a stand")
    func television() {
        let model = parametricBuild(parametricSampleRequest(for: .television))
        #expect(parametricParts("screen", in: model).count == 1)
        #expect(!parametricParts("stand", in: model).isEmpty)
    }

    @Test("an appliance has a body, a door, a handle and a control strip; a washer gets a round door")
    func appliance() throws {
        let fridge = parametricBuild(parametricSampleRequest(for: .appliance))
        #expect(parametricParts("body", in: fridge).count == 1)
        #expect(!parametricParts("door", in: fridge).isEmpty)
        #expect(!parametricParts("handle", in: fridge).isEmpty)
        #expect(parametricParts("screen", in: fridge).count == 1)
        let washer = parametricBuild(parametricRequest(.appliance, "Washing machine", 60, 60, 85))
        let glass = try #require(parametricParts("door", in: washer).first(where: { $0.primitive == .cylinder }))
        #expect(abs(glass.pitchRadians - Double.pi / 2) < 1e-12)
        #expect(washer.isContained())
    }

    @Test("a bathroom fixture has a ceramic body and a basin")
    func bathroom() {
        let model = parametricBuild(parametricSampleRequest(for: .bathroomFixture))
        #expect(parametricParts("body", in: model).allSatisfy { $0.role == .ceramic })
        #expect(parametricParts("basin", in: model).count == 1)
    }

    @Test("no model goes over the part budget, even at the largest size", arguments: ParametricFurnitureKind.allCases)
    func partBudget(kind: ParametricFurnitureKind) {
        let request = parametricResized(parametricSampleRequest(for: kind), width: 1_000, depth: 1_000, height: 1_000)
        #expect(parametricBuild(request).parts.count <= 80)
        #expect(ParametricFurnitureModelBuilder.maximumPartCount == 80)
    }

    @Test("a leaning back is still contained in a shallow item")
    func leaningBack() {
        let model = parametricBuild(parametricRequest(.sofa, "Sofa", 200, 30, 85))
        #expect(model.isContained())
        #expect(model.kind == .sofa)
    }
}
