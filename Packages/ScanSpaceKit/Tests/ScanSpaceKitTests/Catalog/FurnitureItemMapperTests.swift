import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("FurnitureItemMapper")
struct FurnitureItemMapperTests {
    private func object(
        category: String = PlanObjectCategory.sofa,
        width: Double = 2.0,
        depth: Double = 0.9,
        height: Double = 0.85
    ) -> FloorPlan.ExistingObject {
        FloorPlan.ExistingObject(category: category, center: .zero, width: width, depth: depth, height: height)
    }

    @Test("converts metres to centimetres and fills the defaults")
    func basic() throws {
        let id = UUID()

        let item = try #require(FurnitureItemMapper.item(from: object(), id: id))

        #expect(item.id == id)
        #expect(item.widthCm == 200)
        #expect(item.depthCm == 90)
        #expect(item.heightCm == 85)
        #expect(item.name == "Sofa")
        #expect(item.category == .sofa)
        #expect(item.source == .roomplan)
        #expect(item.front == .positiveZ)
        #expect(item.isVerified)
        #expect(item.color == GenericFurnitureCatalog.defaultColor(for: .sofa))
    }

    @Test("rounds to 0.1 cm")
    func rounding() throws {
        let item = try #require(FurnitureItemMapper.item(from: object(width: 1.2346, depth: 0.5, height: 0.8)))

        #expect(item.widthCm == 123.5)
    }

    @Test("uses the given name")
    func customName() throws {
        let item = try #require(FurnitureItemMapper.item(from: object(), name: "Grandma's sofa"))

        #expect(item.name == "Grandma's sofa")
    }

    @Test("sizes that are not usable give nil",
          arguments: [0.0, -1.0, Double.nan, Double.infinity, 0.004, 10.5])
    func invalidSizes(value: Double) {
        #expect(FurnitureItemMapper.item(from: object(width: value)) == nil)
        #expect(FurnitureItemMapper.item(from: object(depth: value)) == nil)
        #expect(FurnitureItemMapper.item(from: object(height: value)) == nil)
    }

    @Test("the boundary sizes are accepted")
    func boundaries() {
        #expect(FurnitureItemMapper.item(from: object(width: 0.01)) != nil)
        #expect(FurnitureItemMapper.item(from: object(width: 10)) != nil)
    }

    static let categoryTable: [(String, FurnitureCategory)] = [
        ("sofa", .sofa), ("chair", .chair), ("bed", .bed), ("table", .table),
        ("storage", .storage), ("television", .television), ("refrigerator", .appliance),
        ("stove", .appliance), ("oven", .appliance), ("dishwasher", .appliance),
        ("washerDryer", .appliance), ("sink", .bathroom), ("toilet", .bathroom), ("bathtub", .bathroom),
        ("fireplace", .other), ("stairs", .other), ("unknown", .other), ("whatever", .other),
    ]

    @Test("category table", arguments: FurnitureItemMapperTests.categoryTable)
    func categories(plan: String, expected: FurnitureCategory) {
        #expect(FurnitureItemMapper.category(forPlanCategory: plan) == expected)
    }

    @Test("a mapped item passes validation")
    func validates() throws {
        let item = try #require(FurnitureItemMapper.item(from: object(category: "washerDryer")))

        #expect(try item.validated().name == "Washer / dryer")
    }
}
