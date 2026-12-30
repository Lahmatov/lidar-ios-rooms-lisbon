import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("IKEAStarterCatalog")
struct IKEAStarterCatalogTests {
    @Test("loads at least 35 items")
    func loads() throws {
        #expect(try IKEAStarterCatalog.load().count >= 35)
    }

    @Test("ids are unique, in the IKEA namespace and do not collide with the generic set")
    func ids() throws {
        let items = try IKEAStarterCatalog.load()
        let ids = items.map(\.id)

        #expect(Set(ids).count == ids.count)
        #expect(ids.allSatisfy { $0.uuidString.hasPrefix("5CA45BAC-E002-4000-8000-") })
        #expect(Set(ids).isDisjoint(with: GenericFurnitureCatalog.items.map(\.id)))
    }

    @Test("every item passes validation unchanged")
    func valid() throws {
        for item in try IKEAStarterCatalog.load() {
            #expect(try item.validated() == item)
        }
    }

    @Test("all items are unverified IKEA items without invented article numbers, prices or links")
    func provenance() throws {
        for item in try IKEAStarterCatalog.load() {
            #expect(item.source == .ikea)
            #expect(item.isVerified == false)
            #expect(item.brand == "IKEA")
            #expect(item.articleNumber == nil)
            #expect(item.price == nil)
            #expect(item.productURL == nil)
            #expect(item.modelPath == nil)
        }
    }

    @Test("the product families of the brief are present", arguments: [
        "KIVIK", "EKTORP", "FRIHETEN", "SÖDERHAMN", "LANDSKRONA", "POÄNG", "STRANDMON", "MALM", "HEMNES",
        "BRIMNES", "PAX", "BILLY", "KALLAX", "LACK", "BESTÅ", "MELLTORP", "EKEDALEN", "LISABO", "INGATORP",
        "BEKANT", "MICKE", "ALEX", "MARKUS", "SUNDVIK", "SNIGLAR",
    ])
    func families(family: String) throws {
        let items = try IKEAStarterCatalog.load()

        #expect(items.contains { $0.name.contains(family) })
    }

    @Test("the disclaimer mentions that sizes are approximate")
    func disclaimer() {
        #expect(IKEAStarterCatalog.disclaimer.localizedCaseInsensitiveContains("approximate"))
    }
}
