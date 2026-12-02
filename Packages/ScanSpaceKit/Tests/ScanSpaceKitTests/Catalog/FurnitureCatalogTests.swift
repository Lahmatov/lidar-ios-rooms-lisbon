import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("FurnitureCatalog")
struct FurnitureCatalogTests {
    private let builtInID = FurnitureItem.stableID(namespace: 1, index: 1)

    @Test("user items come first, then built-ins")
    func order() {
        let user = FurnitureTestSupport.item(name: "Mine")
        let builtIn = FurnitureTestSupport.item(id: builtInID, name: "Built-in")

        let catalog = FurnitureCatalog(userItems: [user], builtInItems: [builtIn])

        #expect(catalog.items.map(\.name) == ["Mine", "Built-in"])
        #expect(catalog.origin(of: user.id) == .user)
        #expect(catalog.origin(of: builtInID) == .builtIn)
    }

    @Test("a user item with a built-in id overrides it")
    func override() {
        var edited = FurnitureTestSupport.item(id: builtInID, name: "Edited")
        edited.isVerified = true
        let builtIn = FurnitureTestSupport.item(id: builtInID, name: "Original")

        let catalog = FurnitureCatalog(userItems: [edited], builtInItems: [builtIn])

        #expect(catalog.items.count == 1)
        #expect(catalog.item(id: builtInID)?.name == "Edited")
        #expect(catalog.origin(of: builtInID) == .userOverride)
    }

    @Test("without the override the built-in item is back")
    func restore() {
        let builtIn = FurnitureTestSupport.item(id: builtInID, name: "Original")

        let catalog = FurnitureCatalog(userItems: [], builtInItems: [builtIn])

        #expect(catalog.item(id: builtInID)?.name == "Original")
    }

    @Test("repeated ids within a list keep the first")
    func duplicates() {
        let first = FurnitureTestSupport.item(id: builtInID, name: "First")
        let second = FurnitureTestSupport.item(id: builtInID, name: "Second")

        let catalog = FurnitureCatalog(userItems: [first, second], builtInItems: [])

        #expect(catalog.items.map(\.name) == ["First"])
    }

    @Test("unknown ids and the empty catalog")
    func unknown() {
        #expect(FurnitureCatalog.empty.isEmpty)
        #expect(FurnitureCatalog.empty.item(id: UUID()) == nil)
        #expect(FurnitureCatalog.empty.origin(of: UUID()) == nil)
    }
}
