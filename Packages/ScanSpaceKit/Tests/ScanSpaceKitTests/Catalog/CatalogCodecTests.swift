import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("CatalogCodec")
struct CatalogCodecTests {
    private func data(_ text: String) -> Data { Data(text.utf8) }

    private func itemJSON(id: UUID = UUID(), name: String = "Chair", width: Double = 40, extra: String = "") -> String {
        """
        {"id":"\(id.uuidString)","name":"\(name)","category":"chair","widthCm":\(width),\
        "depthCm":40,"heightCm":90,"source":"generic"\(extra)}
        """
    }

    @Test("encode then decode returns the same items")
    func roundTrip() throws {
        let items = [
            FurnitureTestSupport.item(name: "A"),
            FurnitureTestSupport.item(name: "B", price: FurniturePrice(amount: 10, currencyCode: "EUR")),
        ]

        let decoded = try CatalogCodec.decode(try CatalogCodec.encode(items))

        #expect(decoded == items)
    }

    @Test("encoded output is pretty printed with the schema version")
    func shape() throws {
        let text = String(decoding: try CatalogCodec.encode([]), as: UTF8.self)

        #expect(text.contains("\"schemaVersion\" : 1"))
        #expect(text.contains("\n"))
    }

    @Test("a non-finite number fails to encode")
    func nonFinite() {
        var item = FurnitureTestSupport.item()
        item.widthCm = .nan

        #expect(throws: CatalogError.self) { try CatalogCodec.encode([item]) }
    }

    @Test("garbage and files without a header are unreadable")
    func garbage() {
        #expect(throws: CatalogError.unreadable("It is not a ScanSpace catalog.")) {
            try CatalogCodec.decode(data("garbage"))
        }
        #expect(throws: CatalogError.self) { try CatalogCodec.decode(data("{\"items\":[]}")) }
    }

    @Test("a file without an items list is unreadable")
    func missingItems() {
        #expect(throws: CatalogError.self) { try CatalogCodec.decode(data("{\"schemaVersion\":1}")) }
    }

    @Test("a newer schema version is reported, even if the rest does not decode")
    func newerVersion() {
        #expect(throws: CatalogError.unsupportedSchemaVersion(2)) {
            try CatalogCodec.decode(data("{\"schemaVersion\":2,\"items\":\"new shape\"}"))
        }
        #expect(throws: CatalogError.unsupportedSchemaVersion(0)) {
            try CatalogCodec.decode(data("{\"schemaVersion\":0,\"items\":[]}"))
        }
    }

    @Test("a file above the size limit is unreadable")
    func tooLarge() {
        let big = Data(count: CatalogLimits.maxCatalogFileBytes + 1)

        #expect(throws: CatalogError.unreadable("The file is too large.")) { try CatalogCodec.decode(big) }
    }

    @Test("damaged and invalid items are skipped, the rest survives")
    func lossy() throws {
        let good = UUID()
        let json = """
        {"schemaVersion":1,"items":[
          \(itemJSON(id: good, name: "Good")),
          {"id":"not-a-uuid","name":"Bad id"},
          42,
          \(itemJSON(name: "Too wide", width: 5000)),
          \(itemJSON(name: "   "))
        ]}
        """

        let items = try CatalogCodec.decode(data(json))

        #expect(items.map(\.id) == [good])
    }

    @Test("items are tidied by validation")
    func tidied() throws {
        let json = "{\"schemaVersion\":1,\"items\":[\(itemJSON(name: "  Padded  "))]}"

        #expect(try CatalogCodec.decode(data(json)).first?.name == "Padded")
    }

    @Test("a repeated id keeps the first entry")
    func duplicateIDs() throws {
        let id = UUID()
        let json = "{\"schemaVersion\":1,\"items\":[\(itemJSON(id: id, name: "One")),\(itemJSON(id: id, name: "Two"))]}"

        #expect(try CatalogCodec.decode(data(json)).map(\.name) == ["One"])
    }

    @Test("unsafe model and thumbnail paths are dropped")
    func unsafePaths() throws {
        let extra = #","modelPath":"../../etc/passwd","thumbnailPath":"/abs/thumb.jpg""#
        let json = "{\"schemaVersion\":1,\"items\":[\(itemJSON(extra: extra))]}"

        let item = try #require(try CatalogCodec.decode(data(json)).first)

        #expect(item.modelPath == nil)
        #expect(item.thumbnailPath == nil)
    }

    @Test("safe paths are kept")
    func safePaths() throws {
        let id = UUID()
        let extra = ",\"modelPath\":\"\(id.uuidString)/model.usdz\""
        let json = "{\"schemaVersion\":1,\"items\":[\(itemJSON(id: id, extra: extra))]}"

        #expect(try CatalogCodec.decode(data(json)).first?.modelPath == "\(id.uuidString)/model.usdz")
    }

    @Test("more than maxItems items are cut off")
    func cap() throws {
        let elements = (0..<(CatalogLimits.maxItems + 3)).map { _ in itemJSON(id: UUID()) }
        let json = "{\"schemaVersion\":1,\"items\":[\(elements.joined(separator: ","))]}"

        let items = try CatalogCodec.decode(data(json))

        #expect(items.count == CatalogLimits.maxItems)
    }

    @Test("encoding more than maxItems fails")
    func encodeCap() {
        let items = (0...CatalogLimits.maxItems).map { _ in FurnitureTestSupport.item() }

        #expect(throws: CatalogError.tooManyItems) { try CatalogCodec.encode(items) }
    }
}
