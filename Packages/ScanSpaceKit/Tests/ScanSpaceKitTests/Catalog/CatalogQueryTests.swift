import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("CatalogQuery")
struct CatalogQueryTests {
    private let sofa = FurnitureItem(
        name: "SÖDERHAMN 3-seat sofa", category: .sofa, widthCm: 198, depthCm: 99, heightCm: 83,
        source: .ikea, brand: "IKEA", articleNumber: "123.456.78"
    )
    private let table = FurnitureTestSupport.item(name: "Dining table", category: .table, source: .generic)
    private let mine = FurnitureTestSupport.item(name: "Grandma chair", category: .chair, source: .scanned)

    private var all: [FurnitureItem] { [sofa, table, mine] }

    @Test("a blank search matches everything")
    func blank() {
        #expect(CatalogQuery().filter(all) == all)
        #expect(CatalogQuery(searchText: "  \n ").filter(all) == all)
    }

    @Test("search ignores case and diacritics")
    func caseAndDiacritics() {
        #expect(CatalogQuery(searchText: "soderhamn").matches(sofa))
        #expect(CatalogQuery(searchText: "SÖDERHAMN").matches(sofa))
        #expect(CatalogQuery(searchText: "söderhamn").matches(sofa))
        #expect(!CatalogQuery(searchText: "soderhamn").matches(table))
    }

    @Test("search looks at brand and category name")
    func brandAndCategory() {
        #expect(CatalogQuery(searchText: "ikea").matches(sofa))
        #expect(CatalogQuery(searchText: "Table").matches(table))
        #expect(CatalogQuery(searchText: "chair").matches(mine))
    }

    @Test("an article number matches with and without dots")
    func articleNumber() {
        #expect(CatalogQuery(searchText: "123.456.78").matches(sofa))
        #expect(CatalogQuery(searchText: "12345678").matches(sofa))
        #expect(CatalogQuery(searchText: "456").matches(sofa))
        #expect(!CatalogQuery(searchText: "99999999").matches(sofa))
        #expect(!CatalogQuery(searchText: "12345678").matches(table))
    }

    @Test("all words must match")
    func multipleWords() {
        #expect(CatalogQuery(searchText: "seat sofa").matches(sofa))
        #expect(!CatalogQuery(searchText: "seat desk").matches(sofa))
    }

    @Test("category and source filters combine with the search")
    func filters() {
        #expect(CatalogQuery(category: .table).filter(all) == [table])
        #expect(CatalogQuery(source: .scanned).filter(all) == [mine])
        #expect(CatalogQuery(searchText: "sofa", category: .table).filter(all).isEmpty)
        #expect(CatalogQuery(searchText: "sofa", category: .sofa, source: .ikea).filter(all) == [sofa])
    }

    @Test("sections group own furniture, IKEA and generic in that order")
    func sections() {
        let roomplan = FurnitureTestSupport.item(name: "Found", source: .roomplan)

        let sections = CatalogSections.make(from: [table, sofa, roomplan, mine])

        #expect(sections.map(\.kind) == [.myFurniture, .ikea, .generic])
        #expect(sections.map(\.title) == ["My furniture", "IKEA", "Generic"])
        #expect(sections[0].items == [roomplan, mine])
        #expect(sections.map(\.id) == ["myFurniture", "ikea", "generic"])
    }

    @Test("empty sections are omitted")
    func emptySections() {
        #expect(CatalogSections.make(from: []).isEmpty)
        #expect(CatalogSections.make(from: [table]).map(\.kind) == [.generic])
    }
}
