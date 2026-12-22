import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("ClaudeIKEAProductImporter")
struct IKEAProductImporterTests {
    private static let pageURL = URL(string: ClaudeFixtures.productPage)

    private func makeImporter(_ steps: [ClaudeFakeTransport.Step]) -> (ClaudeIKEAProductImporter, ClaudeTestSupport.Harness) {
        let harness = ClaudeTestSupport.harness(steps)
        return (ClaudeIKEAProductImporter(client: harness.client), harness)
    }

    private func linkQuery() throws -> IKEAProductQuery {
        .link(try #require(Self.pageURL))
    }

    private func tool(named name: String, in body: ClaudeJSONValue) -> ClaudeJSONValue? {
        body["tools"]?.arrayValue?.first { $0["name"]?.stringValue == name }
    }

    // MARK: Request

    @Test("the contract initialiser builds without touching the network")
    func contractInit() {
        let importer = ClaudeIKEAProductImporter(secrets: InMemorySecretStore(), settingsStore: InMemorySettingsStore())

        _ = importer as any IKEAProductImporting
    }

    @Test("a link query makes one call with web_fetch on ikea.com and the strict tool, at low effort")
    func linkRequest() async throws {
        let (importer, harness) = makeImporter([.ok(ClaudeFixtures.toolUseSuccess)])

        _ = try await importer.importProduct(.link(try #require(URL(string: ClaudeFixtures.productPage + "#reviews"))))

        #expect(harness.transport.requestCount == 1)
        let body = try harness.transport.body(at: 0)
        let tools = try #require(body["tools"]?.arrayValue)
        #expect(tools.count == 2)
        let fetch = try #require(tool(named: "web_fetch", in: body))
        #expect(fetch["type"] == .string("web_fetch_20260209"))
        #expect(fetch["allowed_domains"] == .array(["ikea.com"]))
        #expect(fetch["max_uses"] == .number(Double(ClaudeIKEAProductImporter.fetchMaxUses)))
        #expect(tool(named: "web_search", in: body) == nil)
        #expect(tools.allSatisfy { $0["type"]?.stringValue?.hasPrefix("code_execution") != true })
        let effort: ClaudeJSONValue = ["effort": "low"]
        #expect(body["output_config"] == effort)
        let userText = body["messages"]?[0]?["content"]?[0]?["text"]?.stringValue ?? ""
        #expect(userText.contains(ClaudeFixtures.productPage))
        #expect(!userText.contains("#reviews"))
        let system = body["system"]?.stringValue ?? ""
        #expect(system.contains("null"))
        #expect(system.contains("centimetres"))
        #expect(system.contains(IKEAProductTool.name))
    }

    @Test("the client tool is strict: no extra properties, every property required, category enum from FurnitureCategory")
    func toolSchema() async throws {
        let (importer, harness) = makeImporter([.ok(ClaudeFixtures.toolUseSuccess)])

        _ = try await importer.importProduct(try linkQuery())

        let recordTool = try #require(tool(named: IKEAProductTool.name, in: try harness.transport.body(at: 0)))
        #expect(recordTool["strict"] == .bool(true))
        let schema = try #require(recordTool["input_schema"])
        #expect(schema["type"] == .string("object"))
        #expect(schema["additionalProperties"] == .bool(false))
        let properties = try #require(schema["properties"]?.objectValue)
        let expectedNames: Set<String> = [
            "name", "articleNumber", "category", "widthCm", "depthCm", "heightCm", "price", "currency", "productURL",
        ]
        #expect(Set(properties.keys) == expectedNames)
        let required = Set(schema["required"]?.arrayValue?.compactMap(\.stringValue) ?? [])
        #expect(required == expectedNames)
        let categories = properties["category"]?["enum"]?.arrayValue?.compactMap(\.stringValue) ?? []
        #expect(categories == FurnitureCategory.allCases.map(\.rawValue))
        let nullable = properties["widthCm"]?["anyOf"]?.arrayValue ?? []
        #expect(nullable.contains(["type": "null"]))
    }

    @Test("an article query adds web_search on ikea.com and names the normalised number")
    func articleRequest() async throws {
        let (importer, harness) = makeImporter([.ok(ClaudeFixtures.toolUseSuccess)])

        _ = try await importer.importProduct(.article(number: "69440591", name: "  KIVIK\u{0007} sofa  "))

        let body = try harness.transport.body(at: 0)
        let search = try #require(tool(named: "web_search", in: body))
        #expect(search["type"] == .string("web_search_20260209"))
        #expect(search["allowed_domains"] == .array(["ikea.com"]))
        #expect(search["max_uses"] == .number(Double(ClaudeIKEAProductImporter.searchMaxUses)))
        #expect(tool(named: "web_fetch", in: body) != nil)
        let userText = body["messages"]?[0]?["content"]?[0]?["text"]?.stringValue ?? ""
        #expect(userText.contains("694.405.91"))
        #expect(userText.contains("KIVIK sofa"))
        #expect(!userText.contains("\u{0007}"))
    }

    // MARK: Input validation

    @Test("links outside IKEA are rejected before any request", arguments: [
        "http://www.ikea.com/pt/en/p/x/", "https://evil.example/ikea.com/p/x/", "https://ikea.com.evil.example/",
    ])
    func invalidLink(link: String) async throws {
        let (importer, harness) = makeImporter([.ok(ClaudeFixtures.toolUseSuccess)])
        let url = try #require(URL(string: link))

        await #expect(throws: IKEAImportError.invalidLink) { try await importer.importProduct(.link(url)) }
        #expect(harness.transport.requestCount == 0)
    }

    @Test("bad article numbers are rejected before any request", arguments: ["1234", "abcdefgh", ""])
    func invalidArticle(number: String) async {
        let (importer, harness) = makeImporter([.ok(ClaudeFixtures.toolUseSuccess)])

        await #expect(throws: IKEAImportError.invalidArticleNumber) {
            try await importer.importProduct(.article(number: number, name: nil))
        }
        #expect(harness.transport.requestCount == 0)
    }

    // MARK: Mapping

    @Test("a complete tool call becomes a full draft")
    func successDraft() async throws {
        let (importer, _) = makeImporter([.ok(ClaudeFixtures.toolUseSuccess)])

        let draft = try await importer.importProduct(try linkQuery())

        let expected = IKEAProductDraft(
            name: "KIVIK 3-seat sofa, Tibbleby beige/grey",
            articleNumber: "694.405.91",
            category: .sofa,
            widthCm: 228,
            depthCm: 95,
            heightCm: 83,
            price: FurniturePrice(amount: 649, currencyCode: "EUR"),
            productURL: Self.pageURL
        )
        #expect(draft == expected)
        #expect(draft.hasAllDimensions)
    }

    @Test("article numbers and currencies are normalised; a null productURL falls back to the queried link")
    func normalisedDraft() async throws {
        let (importer, _) = makeImporter([.ok(ClaudeFixtures.thinkingThenToolUse)])

        let draft = try await importer.importProduct(try linkQuery())

        #expect(draft.articleNumber == "002.638.50")
        #expect(draft.category == .bookshelf)
        #expect(draft.price == FurniturePrice(approximateAmount: 59.99, currencyCode: "EUR"))
        #expect(draft.price?.currencyCode == "EUR")
        #expect(draft.productURL == Self.pageURL)
    }

    @Test("an empty or missing name means no product was found", arguments: [#""   ""#, "null", #""\u0007""#])
    func emptyName(nameJSON: String) async throws {
        let input = #"""
        {"name": \#(nameJSON), "articleNumber": null, "category": "sofa", "widthCm": 200, "depthCm": 90,
         "heightCm": 80, "price": null, "currency": null, "productURL": null}
        """#
        let (importer, _) = makeImporter([.ok(ClaudeFixtures.toolUse(input: input))])

        await #expect(throws: IKEAImportError.productNotFound) { try await importer.importProduct(try linkQuery()) }
    }

    @Test("a fetch error without a tool call is pageUnavailable with its code")
    func fetchErrorWithoutTool() async throws {
        let (importer, _) = makeImporter([.ok(ClaudeFixtures.webFetchError)])

        await #expect(throws: IKEAImportError.pageUnavailable("url_not_accessible")) {
            try await importer.importProduct(try linkQuery())
        }
    }

    @Test("a fetch error followed by an empty tool call is pageUnavailable")
    func fetchErrorWithEmptyTool() async throws {
        let (importer, _) = makeImporter([.ok(ClaudeFixtures.webFetchErrorThenEmptyTool)])

        await #expect(throws: IKEAImportError.pageUnavailable("too_many_requests")) {
            try await importer.importProduct(try linkQuery())
        }
    }

    @Test("Claude API errors pass through unchanged")
    func claudeErrorsPassThrough() async throws {
        let (importer, harness) = makeImporter([.response(status: 401, body: ClaudeFixtures.authentication401)])

        await #expect(throws: ClaudeError.authentication) { try await importer.importProduct(try linkQuery()) }
        #expect(harness.transport.requestCount == 1, "no retries beyond the client's own")
    }

    @Test("a refusal passes through as ClaudeError")
    func refusalPassesThrough() async throws {
        let (importer, _) = makeImporter([.ok(ClaudeFixtures.refusal)])

        await #expect(throws: ClaudeError.refusal(category: "cyber")) { try await importer.importProduct(try linkQuery()) }
    }
}

@Suite("IKEAProductTool draft sanitising")
struct IKEAProductToolDraftTests {
    private static let link = URL(string: "https://www.ikea.com/pt/en/p/x-00263850/")

    private func input(
        name: String? = "BILLY",
        articleNumber: String? = nil,
        category: String? = "bookshelf",
        widthCm: Double? = 80,
        depthCm: Double? = 28,
        heightCm: Double? = 202,
        price: Double? = nil,
        currency: String? = nil,
        productURL: String? = nil
    ) -> IKEAProductToolInput {
        IKEAProductToolInput(
            name: name, articleNumber: articleNumber, category: category, widthCm: widthCm, depthCm: depthCm,
            heightCm: heightCm, price: price, currency: currency, productURL: productURL
        )
    }

    @Test("names are cleaned of control characters, collapsed and capped")
    func nameSanitised() throws {
        let long = String(repeating: "x", count: 300)

        let messy = try IKEAProductTool.draft(from: input(name: "  BILLY\n\tBookcase\u{202E} white  "), fallbackURL: nil)
        let capped = try IKEAProductTool.draft(from: input(name: long), fallbackURL: nil)

        #expect(messy.name == "BILLY Bookcase white")
        #expect(capped.name.count == FurnitureItem.maxNameLength)
    }

    @Test("dimensions outside the allowed range are dropped", arguments: [0, -3, 0.5, 1_000.5, 5_000] as [Double])
    func dimensionsOutOfRange(value: Double) throws {
        let draft = try IKEAProductTool.draft(from: input(widthCm: value, depthCm: value, heightCm: value), fallbackURL: nil)

        #expect(draft.widthCm == nil)
        #expect(draft.depthCm == nil)
        #expect(draft.heightCm == nil)
        #expect(!draft.hasAllDimensions)
    }

    @Test("non-finite dimensions are dropped; the range ends are kept")
    func dimensionEdges() throws {
        let nonFinite = try IKEAProductTool.draft(from: input(widthCm: .nan, depthCm: .infinity, heightCm: 1), fallbackURL: nil)
        let edges = try IKEAProductTool.draft(from: input(widthCm: 1, depthCm: 1_000, heightCm: 45.5), fallbackURL: nil)

        #expect(nonFinite.widthCm == nil)
        #expect(nonFinite.depthCm == nil)
        #expect(nonFinite.heightCm == 1)
        #expect(edges.widthCm == 1)
        #expect(edges.depthCm == 1_000)
        #expect(edges.heightCm == 45.5)
    }

    @Test("prices need a valid amount and currency")
    func prices() throws {
        let valid = try IKEAProductTool.draft(from: input(price: 59.99, currency: " eur "), fallbackURL: nil)
        let negative = try IKEAProductTool.draft(from: input(price: -1, currency: "EUR"), fallbackURL: nil)
        let badCurrency = try IKEAProductTool.draft(from: input(price: 10, currency: "EURO"), fallbackURL: nil)
        let noCurrency = try IKEAProductTool.draft(from: input(price: 10, currency: nil), fallbackURL: nil)
        let absurd = try IKEAProductTool.draft(from: input(price: 1e15, currency: "EUR"), fallbackURL: nil)

        #expect(valid.price == FurniturePrice(approximateAmount: 59.99, currencyCode: "EUR"))
        #expect(negative.price == nil)
        #expect(badCurrency.price == nil)
        #expect(noCurrency.price == nil)
        #expect(absurd.price == nil)
    }

    @Test("unknown categories become other; bad article numbers are dropped")
    func categoryAndArticle() throws {
        let draft = try IKEAProductTool.draft(from: input(articleNumber: "abc", category: "spaceship"), fallbackURL: nil)
        let missing = try IKEAProductTool.draft(from: input(category: nil), fallbackURL: nil)

        #expect(draft.category == .other)
        #expect(draft.articleNumber == nil)
        #expect(missing.category == .other)
    }

    @Test("the article number falls back to the queried one")
    func articleFallback() throws {
        let draft = try IKEAProductTool.draft(
            from: input(articleNumber: nil), fallbackURL: nil, fallbackArticleNumber: "002.638.50"
        )

        #expect(draft.articleNumber == "002.638.50")
    }

    @Test("productURL is kept only when it is an IKEA link; otherwise the queried link is used")
    func productURL() throws {
        let fallback = try #require(Self.link)
        let evil = try IKEAProductTool.draft(from: input(productURL: "https://evil.example/p"), fallbackURL: fallback)
        let ikea = try IKEAProductTool.draft(
            from: input(productURL: "https://www.ikea.com/pt/pt/p/billy-00263850/#x"), fallbackURL: fallback
        )
        let none = try IKEAProductTool.draft(from: input(productURL: "javascript:alert(1)"), fallbackURL: nil)

        #expect(evil.productURL == fallback)
        #expect(ikea.productURL?.absoluteString == "https://www.ikea.com/pt/pt/p/billy-00263850/")
        #expect(none.productURL == nil)
    }

    @Test("tool input decodes leniently: wrong types become nil instead of failing")
    func lenientDecoding() throws {
        let json: ClaudeJSONValue = [
            "name": "BILLY", "articleNumber": 123, "category": "bookshelf", "widthCm": "80",
            "depthCm": 28, "heightCm": .null, "price": "cheap", "currency": "EUR", "productURL": false,
        ]

        let decoded = try json.decoded(as: IKEAProductToolInput.self)

        #expect(decoded.name == "BILLY")
        #expect(decoded.articleNumber == nil)
        #expect(decoded.widthCm == nil)
        #expect(decoded.depthCm == 28)
        #expect(decoded.heightCm == nil)
        #expect(decoded.price == nil)
        #expect(decoded.productURL == nil)
    }
}
