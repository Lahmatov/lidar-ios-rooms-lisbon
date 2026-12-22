import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("GenericFurnitureCatalog")
struct GenericFurnitureCatalogTests {
    @Test("has the eleven starter items with the specified sizes")
    func sizes() {
        let sizes = GenericFurnitureCatalog.items.map { [$0.widthCm, $0.depthCm, $0.heightCm] }

        #expect(sizes.count == 11)
        #expect(sizes.contains([220, 95, 85]))
        #expect(sizes.contains([160, 200, 45]))
        #expect(sizes.contains([90, 200, 45]))
        #expect(sizes.contains([66, 126, 90]))
    }

    @Test("ids are unique, stable and in the generic namespace")
    func ids() {
        let ids = GenericFurnitureCatalog.items.map(\.id)

        #expect(Set(ids).count == ids.count)
        #expect(GenericFurnitureCatalog.items.first?.id.uuidString == "5CA45BAC-E001-4000-8000-000000000001")
        #expect(ids.allSatisfy { $0.uuidString.hasPrefix("5CA45BAC-E001-") })
    }

    @Test("every item is valid, generic and coloured by category")
    func valid() throws {
        for item in GenericFurnitureCatalog.items {
            #expect(try item.validated() == item)
            #expect(item.source == .generic)
            #expect(item.color == GenericFurnitureCatalog.defaultColor(for: item.category))
        }
    }

    @Test("customItem makes a fresh generic item")
    func custom() throws {
        let size = FurnitureSize(widthCm: 70, depthCm: 40, heightCm: 60)

        let first = GenericFurnitureCatalog.customItem(name: "Stool", category: .chair, size: size)
        let second = GenericFurnitureCatalog.customItem(name: "Stool", category: .chair, size: size)

        #expect(first.id != second.id)
        #expect(first.source == .generic)
        #expect(first.size == size)
        #expect(first.color == GenericFurnitureCatalog.defaultColor(for: .chair))
        #expect(try first.validated().name == "Stool")
    }

    @Test("every category has a colour with components in range", arguments: FurnitureCategory.allCases)
    func colors(category: FurnitureCategory) {
        let color = GenericFurnitureCatalog.defaultColor(for: category)

        #expect((0...1).contains(color.red) && (0...1).contains(color.green) && (0...1).contains(color.blue))
    }

    @Test("the built-in catalog is the generic set plus the IKEA set")
    func builtIn() throws {
        let items = BuiltInFurnitureCatalog().builtInItems()
        let ikea = try IKEAStarterCatalog.load()

        #expect(items.count == GenericFurnitureCatalog.items.count + ikea.count)
        #expect(Set(items.map(\.id)).count == items.count)
        #expect(items.prefix(GenericFurnitureCatalog.items.count).map(\.id) == GenericFurnitureCatalog.items.map(\.id))
    }
}
