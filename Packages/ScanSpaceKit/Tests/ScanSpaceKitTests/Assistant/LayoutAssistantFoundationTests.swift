import Foundation
import Testing
@testable import ScanSpaceKit

private typealias Support = AssistantPromptTestSupport

@Suite("Layout assistant foundation")
struct LayoutAssistantFoundationTests {
    // MARK: Refs

    @Test("refs are numbered per kind in plan order and items own-first")
    func refsOrdering() {
        let refs = Support.refs()

        #expect(refs.rooms.map(\.ref) == ["r1", "r2"])
        #expect(refs.rooms.map(\.id) == [Support.livingID, Support.bedroomID])
        #expect(refs.doors.map(\.ref) == ["d1"])
        #expect(refs.windows.map(\.ref) == ["w1"])
        #expect(refs.openings.map(\.ref) == ["o1"])
        #expect(refs.fixedObjects.map(\.id) == [Support.sinkID])
        #expect(refs.items.map(\.id) == [Support.ownSofaID, Support.ikeaBedID, Support.genericTableID])
        #expect(refs.items.map(\.ref) == ["i1", "i2", "i3"])
        #expect(refs.promptItems.map(\.id) == refs.items.map(\.id))
        #expect(!refs.isCatalogTruncated)
        #expect(refs.ref(for: Support.doorID) == "d1")
        #expect(refs.ref(for: UUID()) == nil)
    }

    @Test("lookups accept upper case, spaces and UUID strings, and refuse the rest")
    func refsLenientLookups() {
        let refs = Support.refs()

        #expect(refs.itemID(forRef: " I2 ") == Support.ikeaBedID)
        #expect(refs.itemID(forRef: Support.genericTableID.uuidString) == Support.genericTableID)
        #expect(refs.itemID(forRef: Support.genericTableID.uuidString.lowercased()) == Support.genericTableID)
        #expect(refs.itemID(forRef: "i9") == nil)
        #expect(refs.itemID(forRef: "") == nil)
        #expect(refs.itemID(forRef: UUID().uuidString) == nil)
        #expect(refs.itemID(forRef: Support.livingID.uuidString) == nil, "a room id is not an item")
        #expect(refs.roomID(forRef: "R2") == Support.bedroomID)
        #expect(refs.roomID(forRef: Support.livingID.uuidString) == Support.livingID)
        #expect(refs.roomID(forRef: "i1") == nil)
        #expect(refs.item(id: Support.ikeaBedID)?.name == "MALM bed")
    }

    @Test("a truncated catalog keeps the required items and reports it")
    func refsTruncation() {
        let extras = (0..<10).map { index in
            FurnitureItem(
                id: Support.uuid(200 + index), name: "Box \(index)", category: .other,
                widthCm: 50, depthCm: 50, heightCm: 50, source: .generic
            )
        }
        let catalog = Support.catalog(extras + [Support.ownSofa()])
        let required: Set<UUID> = [Support.uuid(209)]

        let refs = LayoutAssistantRefs(plan: Support.plan(), catalog: catalog, requiredItemIDs: required, maxItems: 3)

        #expect(refs.isCatalogTruncated)
        #expect(refs.promptItems.count == 3)
        #expect(refs.promptItems.contains { $0.id == Support.uuid(209) })
        #expect(refs.promptItems.first?.id == Support.ownSofaID)
        #expect(refs.items.map(\.ref) == ["i1", "i2", "i3"])
    }

    @Test("feature labels and placement labels are model-facing")
    func refsLabels() {
        let plan = Support.plan(roomName: "Living \"room\"")
        let refs = Support.refs(plan: plan)

        let labels = refs.featureLabels(for: plan)

        #expect(labels[Support.livingID] == "room r1 \"Living 'room'\"")
        #expect(labels[Support.doorID] == "door d1")
        #expect(labels[Support.windowID] == "window w1")
        #expect(labels[Support.openingID] == "opening o1")
        #expect(labels[Support.sinkID] == "fixed object f1 (sink)")
        #expect(refs.placementLabel(index: 2, item: Support.ikeaBed()) == "placement 3 (i2 \"MALM bed\")")
        let stranger = FurnitureItem(name: "Stray", category: .other, widthCm: 10, depthCm: 10, heightCm: 10, source: .generic)
        #expect(refs.placementLabel(index: 0, item: stranger) == "placement 1 (\"Stray\")")
    }

    // MARK: Tool input

    @Test("a well-formed tool input is read field by field")
    func toolInputWellFormed() throws {
        let text = #"{"placements":[{"itemId":"i1","x":1.5,"y":2,"rotationDegrees":90,"roomId":"r1","reason":"why"}],"summary":"done"}"#

        let input = LayoutProposalToolInput(json: try ClaudeJSONValue.parse(Data(text.utf8)))

        #expect(input.summary == "done")
        #expect(input.placements?.count == 1)
        let placement = try #require(input.placements?.first)
        #expect(placement.isObject)
        #expect(placement.itemId == "i1" && placement.roomId == "r1" && placement.reason == "why")
        #expect(placement.x == 1.5 && placement.y == 2 && placement.rotationDegrees == 90)
    }

    @Test("numbers given as strings are read, other types become nil")
    func toolInputLenientNumbers() throws {
        let text = #"{"placements":[{"itemId":"i1","x":" 2.5 ","y":"abc","rotationDegrees":true}]}"#

        let input = LayoutProposalToolInput(json: try ClaudeJSONValue.parse(Data(text.utf8)))

        let placement = try #require(input.placements?.first)
        #expect(placement.x == 2.5)
        #expect(placement.y == nil)
        #expect(placement.rotationDegrees == nil)
        #expect(placement.roomId == nil && placement.reason == nil)
        #expect(input.summary == nil)
    }

    @Test("non-object roots and entries never fail")
    func toolInputMalformed() throws {
        #expect(LayoutProposalToolInput(json: .string("x")).placements == nil)
        #expect(LayoutProposalToolInput(json: .null).placements == nil)
        #expect(LayoutProposalToolInput(json: ["placements": "nope"]).placements == nil)
        #expect(LayoutProposalToolInput(json: ["placements": []]).placements == [])

        let mixed = LayoutProposalToolInput(json: ["placements": [1, "a", ["itemId": "i1"], .null]])

        #expect(mixed.placements?.map(\.isObject) == [false, false, true, false])
        #expect(mixed.placements?[2].itemId == "i1")
    }

    @Test("it decodes through ClaudeJSONValue.decoded(as:)")
    func toolInputDecoded() throws {
        let value: ClaudeJSONValue = ["placements": [["itemId": "i3", "x": 1, "y": 2, "rotationDegrees": 0]], "summary": "s"]

        let input = try value.decoded(as: LayoutProposalToolInput.self)

        #expect(input.placements?.first?.itemId == "i3")
        #expect(input.summary == "s")
    }

    // MARK: Language

    @Test("language detection by letters, then by locale")
    func languageDetection() {
        let russian = Locale(identifier: "ru_RU")
        let english = Locale(identifier: "en_US")

        #expect(LayoutAssistantLanguage.detect(text: "Расставь мебель в гостиной", locale: english) == .russian)
        #expect(LayoutAssistantLanguage.detect(text: "Arrange the living room", locale: russian) == .english)
        #expect(LayoutAssistantLanguage.detect(text: "Поставь IKEA диван", locale: english) == .russian)
        #expect(LayoutAssistantLanguage.detect(text: "Put the диван here", locale: english) == .english)
        #expect(LayoutAssistantLanguage.detect(text: "", locale: russian) == .russian)
        #expect(LayoutAssistantLanguage.detect(text: "  123 !? ", locale: english) == .english)
        #expect(LayoutAssistantLanguage.detect(text: "", locale: english) == .english)
        #expect(LayoutAssistantLanguage.russian.promptName == "Russian")
    }

    // MARK: Input

    @Test("request normalisation rejects empty and long text and flattens control characters")
    func requestInput() throws {
        #expect(throws: LayoutAssistantError.emptyRequest) { try LayoutAssistantInput.normalizedRequest("  \n\t ") }
        let tooLong = String(repeating: "a", count: LayoutAssistantLimits.maxRequestLength + 1)
        #expect(throws: LayoutAssistantError.requestTooLong(maxLength: LayoutAssistantLimits.maxRequestLength)) {
            try LayoutAssistantInput.normalizedRequest(tooLong)
        }
        let atLimit = String(repeating: "a", count: LayoutAssistantLimits.maxRequestLength)
        #expect(try LayoutAssistantInput.normalizedRequest(atLimit).count == LayoutAssistantLimits.maxRequestLength)

        let cleaned = try LayoutAssistantInput.normalizedRequest("  a\u{0007}b\n\nc\t d  ")

        #expect(cleaned == "a b c d")
        #expect(LayoutAssistantInput.singleLine("abcdef", maxLength: 3) == "abc")
        #expect(LayoutAssistantInput.singleLine("ab  \u{0000}", maxLength: 3) == "ab")
    }

    // MARK: Cache control

    @Test("cachedText has the documented JSON shape and exactly one breakpoint")
    func cachedTextShape() throws {
        let block = ClaudeContentBlock.cachedText("stable")

        let data = try block.jsonValueForTest()

        #expect(data["type"] == .string("text"))
        #expect(data["text"] == .string("stable"))
        #expect(data["cache_control"] == .object(["type": .string("ephemeral")]))
        #expect(block.hasCacheBreakpoint)
        #expect(!ClaudeContentBlock.text("x").hasCacheBreakpoint)
        #expect(block.textValue == "stable")
        #expect(block.type == "text")
    }

    @Test("a cached block survives a Codable round trip")
    func cachedTextRoundTrip() throws {
        let message = ClaudeMessage(role: .user, content: [.cachedText("stable"), .text("volatile")])

        let encoded = try JSONEncoder().encode(message)
        let decoded = try JSONDecoder().decode(ClaudeMessage.self, from: encoded)

        #expect(decoded == message)
        #expect(decoded.content.filter(\.hasCacheBreakpoint).count == 1)
        #expect(decoded.content[0].textValue == "stable")
    }
}

private extension ClaudeContentBlock {
    /// The block as JSON, through its Codable form.
    func jsonValueForTest() throws -> ClaudeJSONValue {
        try ClaudeJSONValue(encoding: self)
    }
}
