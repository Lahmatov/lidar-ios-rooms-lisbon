import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("FurnitureItem")
struct FurnitureItemTests {
    private func encoded(_ item: FurnitureItem) throws -> Data {
        try JSONEncoder().encode(item)
    }

    @Test("a full item survives a JSON round trip")
    func roundTrip() throws {
        let price = try #require(FurniturePrice(amount: Decimal(string: "199.99") ?? 0, currencyCode: "eur"))
        let item = FurnitureItem(
            name: "Sofa", category: .sofa, widthCm: 200, depthCm: 90, heightCm: 80,
            front: .negativeX, color: FurnitureColor(red: 0.1, green: 0.2, blue: 0.3), source: .ikea,
            modelPath: "a/model.usdz", thumbnailPath: "a/thumbnail.jpg", brand: "IKEA",
            articleNumber: "123.456.78", productURL: URL(string: "https://example.com/p"),
            price: price, isVerified: true
        )

        let decoded = try JSONDecoder().decode(FurnitureItem.self, from: try encoded(item))

        #expect(decoded == item)
    }

    @Test("front, color and isVerified default when missing")
    func defaults() throws {
        let json = """
        {"id":"5CA45BAC-E002-4000-8000-000000000001","name":"X","category":"sofa",
         "widthCm":100,"depthCm":50,"heightCm":40,"source":"ikea"}
        """

        let item = try JSONDecoder().decode(FurnitureItem.self, from: Data(json.utf8))

        #expect(item.front == .positiveZ)
        #expect(item.color == .neutral)
        #expect(item.isVerified == false)
        #expect(item.modelPath == nil)
    }

    @Test("an unknown category decodes as other")
    func unknownCategory() throws {
        let json = #"{"id":"5CA45BAC-E002-4000-8000-000000000001","name":"X","category":"hovercraft","widthCm":1,"depthCm":1,"heightCm":1,"source":"generic"}"#

        let item = try JSONDecoder().decode(FurnitureItem.self, from: Data(json.utf8))

        #expect(item.category == .other)
    }

    @Test("a missing required field fails to decode")
    func missingRequired() {
        let json = #"{"id":"5CA45BAC-E002-4000-8000-000000000001","name":"X"}"#

        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(FurnitureItem.self, from: Data(json.utf8))
        }
    }

    @Test("stableID has the documented text form")
    func stableIDText() {
        #expect(FurnitureItem.stableID(namespace: 0x02, index: 0x1A).uuidString == "5CA45BAC-E002-4000-8000-00000000001A")
        #expect(FurnitureItem.stableID(namespace: 0x01, index: 0x0102).uuidString == "5CA45BAC-E001-4000-8000-000000000102")
    }

    @Test("derived metres and size setter")
    func derived() {
        var item = FurnitureTestSupport.item(widthCm: 200, depthCm: 90, heightCm: 80)

        item.size = FurnitureSize(widthCm: 100, depthCm: 50, heightCm: 40)

        #expect(item.widthMeters == 1.0)
        #expect(item.depthMeters == 0.5)
        #expect(item.heightMeters == 0.4)
        #expect(item.hasModel == false)
    }

    // MARK: validated()

    @Test("validated trims the name and joins lines")
    func validatedName() throws {
        let item = FurnitureTestSupport.item(name: "  My\nsofa  ")

        #expect(try item.validated().name == "My sofa")
    }

    @Test("validated rejects empty and too long names", arguments: ["", "   \n ", String(repeating: "a", count: 101)])
    func validatedBadName(name: String) {
        #expect(throws: CatalogError.self) {
            try FurnitureTestSupport.item(name: name).validated()
        }
    }

    @Test("validated accepts the size bounds and rejects values outside",
          arguments: [(1.0, true), (1_000.0, true), (0.5, false), (1_001.0, false), (0.0, false), (-3.0, false),
                      (Double.nan, false), (Double.infinity, false)])
    func validatedSize(value: Double, isAccepted: Bool) {
        let item = FurnitureTestSupport.item(widthCm: value)

        if isAccepted {
            #expect(throws: Never.self) { try item.validated() }
        } else {
            #expect(throws: CatalogError.self) { try item.validated() }
        }
    }

    @Test("validated blanks empty optional text and limits lengths")
    func validatedOptionals() throws {
        var item = FurnitureTestSupport.item()
        item.brand = "  "
        item.articleNumber = " 123.456.78 "

        let valid = try item.validated()

        #expect(valid.brand == nil)
        #expect(valid.articleNumber == "123.456.78")

        item.brand = String(repeating: "b", count: FurnitureItem.maxBrandLength + 1)
        #expect(throws: CatalogError.self) { try item.validated() }
        item.brand = nil
        item.articleNumber = String(repeating: "1", count: FurnitureItem.maxArticleNumberLength + 1)
        #expect(throws: CatalogError.self) { try item.validated() }
    }

    @Test("validated accepts only http(s) product links")
    func validatedURL() throws {
        var item = FurnitureTestSupport.item()
        item.productURL = URL(string: "https://www.ikea.com/pt/p/x")
        #expect(throws: Never.self) { try item.validated() }

        for bad in ["javascript:alert(1)", "file:///etc/passwd", "ftp://example.com/x"] {
            item.productURL = URL(string: bad)
            #expect(throws: CatalogError.self) { try item.validated() }
        }
    }
}

@Suite("FurniturePrice")
struct FurniturePriceTests {
    private func decode(_ json: String) throws -> FurniturePrice {
        try JSONDecoder().decode(FurniturePrice.self, from: Data(json.utf8))
    }

    @Test("decodes a string amount exactly")
    func stringAmount() throws {
        let price = try decode(#"{"amount":"199.99","currency":"eur"}"#)

        #expect(price.amount == Decimal(string: "199.99"))
        #expect(price.currencyCode == "EUR")
    }

    @Test("decodes a number amount")
    func numberAmount() throws {
        let price = try decode(#"{"amount":19.5,"currency":"EUR"}"#)

        #expect(price.amount == Decimal(string: "19.5"))
    }

    @Test("rejects negative amounts, bad currencies and non-numeric text")
    func rejects() {
        for json in [
            #"{"amount":"-1","currency":"EUR"}"#,
            #"{"amount":"10","currency":"EURO"}"#,
            #"{"amount":"10","currency":"E1R"}"#,
            #"{"amount":"abc","currency":"EUR"}"#,
            #"{"amount":10}"#,
        ] {
            #expect(throws: (any Error).self) { try decode(json) }
        }
    }

    @Test("approximate amounts are rounded to four digits")
    func rounding() throws {
        let price = try #require(FurniturePrice(approximateAmount: 1.234_56, currencyCode: "usd"))

        #expect(price.amount == Decimal(string: "1.2346"))
        #expect(FurniturePrice(approximateAmount: -1, currencyCode: "USD") == nil)
        #expect(FurniturePrice(approximateAmount: .nan, currencyCode: "USD") == nil)
        #expect(FurniturePrice(approximateAmount: .infinity, currencyCode: "USD") == nil)
        #expect(FurniturePrice(amount: 5, currencyCode: "EU") == nil)
    }

    @Test("encodes the amount as a string")
    func encodes() throws {
        let price = try #require(FurniturePrice(amount: Decimal(string: "12.5") ?? 0, currencyCode: "EUR"))

        let text = String(decoding: try JSONEncoder().encode(price), as: UTF8.self)

        #expect(text.contains("\"12.5\""))
        #expect(text.contains("\"EUR\""))
    }
}

@Suite("FurnitureColor")
struct FurnitureColorTests {
    @Test("parses hex with and without hash")
    func parse() throws {
        let color = try #require(FurnitureColor(hex: "#FF8000"))

        #expect(color.red == 1)
        #expect(abs(color.green - 128.0 / 255.0) < 1e-9)
        #expect(color.blue == 0)
        #expect(FurnitureColor(hex: "00ff00")?.green == 1)
    }

    @Test("rejects malformed hex", arguments: ["", "#FFF", "GGGGGG", "#1234567", "12 456"])
    func invalid(text: String) {
        #expect(FurnitureColor(hex: text) == nil)
    }

    @Test("hexString round-trips and is upper case")
    func hexString() {
        #expect(FurnitureColor(hex: "#0a1B2c")?.hexString == "#0A1B2C")
    }

    @Test("components are clamped")
    func clamped() {
        let color = FurnitureColor(red: 2, green: -1, blue: .nan)

        #expect(color.red == 1)
        #expect(color.green == 0)
        #expect(color.blue == 0)
    }
}

@Suite("CatalogLayout.resolve")
struct CatalogLayoutResolveTests {
    private let catalog = URL(filePath: "/tmp/Catalog", directoryHint: .isDirectory)

    @Test("accepts item-folder paths")
    func accepts() {
        let url = CatalogLayout.resolve(relativePath: "ABC/model.usdz", inCatalog: catalog)

        #expect(url?.path(percentEncoded: false) == "/tmp/Catalog/ABC/model.usdz")
    }

    @Test("rejects traversal and unsafe paths",
          arguments: ["", "/etc/passwd", "../x", "a/../../x", "a/./b", "a//b", "a\\b", "..", ".", "a/b/c/d/e", "a/"])
    func rejects(path: String) {
        #expect(CatalogLayout.resolve(relativePath: path, inCatalog: catalog) == nil)
    }

    @Test("relative path helpers use the id and the constants")
    func helpers() {
        let id = UUID()

        #expect(CatalogLayout.modelRelativePath(for: id) == "\(id.uuidString)/model.usdz")
        #expect(CatalogLayout.thumbnailRelativePath(for: id) == "\(id.uuidString)/thumbnail.jpg")
    }
}
