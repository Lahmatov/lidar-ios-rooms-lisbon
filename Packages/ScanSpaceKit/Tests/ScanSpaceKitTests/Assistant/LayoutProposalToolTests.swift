import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("LayoutProposalTool")
struct LayoutProposalToolTests {
    private static let unsupportedKeywords: Set<String> = [
        "minimum", "maximum", "exclusiveMinimum", "exclusiveMaximum", "minLength", "maxLength",
        "minItems", "maxItems", "multipleOf", "pattern", "format",
    ]

    /// Walks the schema; returns a problem description per violation of strict mode.
    private func problems(in schema: ClaudeJSONValue, path: String = "$") -> [String] {
        var found: [String] = []
        guard let fields = schema.objectValue else { return found }
        for key in fields.keys.sorted() where Self.unsupportedKeywords.contains(key) {
            found.append("\(path) uses \(key)")
        }
        if fields["type"]?.stringValue == "object" {
            let properties = fields["properties"]?.objectValue ?? [:]
            if fields["additionalProperties"] != .bool(false) { found.append("\(path) lacks additionalProperties: false") }
            let required = Set((fields["required"]?.arrayValue ?? []).compactMap(\.stringValue))
            if required != Set(properties.keys) { found.append("\(path) required != properties") }
            for key in properties.keys.sorted() {
                found += problems(in: properties[key] ?? .null, path: path + ".properties." + key)
            }
        }
        if let items = fields["items"] { found += problems(in: items, path: path + ".items") }
        return found
    }

    @Test("the schema is strict-compatible everywhere")
    func schemaIsStrictCompatible() {
        let schema = LayoutProposalTool.inputSchema

        #expect(problems(in: schema).isEmpty, "\(problems(in: schema))")
        #expect(schema["properties"]?["placements"]?["type"] == .string("array"))
        #expect(schema["properties"]?["placements"]?["items"]?["required"]?.arrayValue?.count == 6)
    }

    @Test("placement properties are the ones LayoutProposalToolInput reads")
    func propertiesMatchInput() {
        let item = LayoutProposalTool.inputSchema["properties"]?["placements"]?["items"]
        let names = Set(item?["properties"]?.objectValue?.keys.map { $0 } ?? [])

        #expect(names == ["itemId", "x", "y", "rotationDegrees", "roomId", "reason"])
        #expect(item?["properties"]?["x"]?["type"] == .string("number"))
        #expect(item?["properties"]?["itemId"]?["type"] == .string("string"))
    }

    @Test("the tool is a strict client tool named propose_layout")
    func toolDefinition() {
        guard case .client(let tool) = LayoutProposalTool.tool else {
            Issue.record("expected a client tool")
            return
        }

        #expect(tool.name == "propose_layout")
        #expect(tool.strict)
        #expect(tool.description.contains("COMPLETE"))
        #expect(tool.description.contains("counter-clockwise"))
        #expect(LayoutProposalTool.tool.name == LayoutProposalTool.name)
    }

    @Test("the request body has the tool, tool_choice auto and no sampling or thinking keys")
    func bodyShape() {
        let request = AssistantPromptTestSupport.request()
        let refs = AssistantPromptTestSupport.refs()
        let built = LayoutAssistantPromptBuilder.proposalRequest(request, normalizedRequest: "Arrange", refs: refs)

        let body = built.body(model: "claude-test", includeFallbacks: false)

        #expect(body["tools"]?[0]?["name"] == .string("propose_layout"))
        #expect(body["tools"]?[0]?["strict"] == .bool(true))
        #expect(body["tool_choice"] == .object(["type": .string("auto")]))
        for key in ["temperature", "top_p", "top_k", "thinking"] {
            #expect(body[key] == nil, "\(key) must not be sent")
        }
        #expect(body["output_config"]?["effort"] == .string("medium"))
    }
}
