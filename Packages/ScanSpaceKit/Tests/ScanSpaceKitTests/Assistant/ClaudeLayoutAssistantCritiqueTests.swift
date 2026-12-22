import Foundation
import Testing
@testable import ScanSpaceKit

private typealias Support = AssistantServiceTestSupport

@Suite("ClaudeLayoutAssistant critique")
struct ClaudeLayoutAssistantCritiqueTests {
    @Test("the end_turn text is returned without control characters, with the report and the language")
    func returnsText() async throws {
        let setup = Support.setup(
            [.ok(Support.endTurn("## Overview\\r\\n- The sofa\\u0007 faces the TV.\\n\\tGood light.  "))],
            reports: [Support.report(violations: 1)]
        )
        let recorder = await AssistantServiceProgressRecorder()
        let handler = await recorder.handler

        let critique = try await setup.assistant.critiqueLayout(Support.critiqueRequest(), progress: handler)

        #expect(critique.text == "## Overview\n- The sofa faces the TV.\n\tGood light.")
        #expect(critique.language == .russian)
        #expect(critique.report.count == 1)
        #expect(setup.harness.transport.requestCount == 1)
        #expect(await recorder.values == [.critiquing])
    }

    @Test("the request has the critique system prompt, no tools, effort medium and names the language")
    func requestShape() async throws {
        let setup = Support.setup([.ok(Support.endTurn("Fine."))])

        _ = try await setup.assistant.critiqueLayout(Support.critiqueRequest(language: .russian), progress: { _ in })

        let body = try setup.harness.transport.body(at: 0)
        #expect(body["system"] == .string(LayoutAssistantPromptBuilder.critiqueSystemPrompt))
        #expect(body["tools"] == nil)
        #expect(body["tool_choice"] == nil)
        let mediumEffort: ClaudeJSONValue = ["effort": "medium"]
        #expect(body["output_config"] == mediumEffort)
        for forbidden in ["temperature", "top_p", "top_k", "thinking"] {
            #expect(body[forbidden] == nil)
        }
        let blocks = try #require(try Support.messages(setup.harness, at: 0).first?["content"]?.arrayValue)
        let ephemeral: ClaudeJSONValue = ["type": "ephemeral"]
        #expect(blocks.first?["cache_control"] == ephemeral)
        let volatile = blocks.last?["text"]?.stringValue ?? ""
        #expect(volatile.contains("Russian"))
        #expect(!Support.bodies(setup.harness).contains { $0.contains(ClaudeFixtures.apiKey) })
    }

    @Test("the validator findings are in the prompt and the placements are labelled with layout numbers")
    func findingsInPrompt() async throws {
        let setup = Support.setup([.ok(Support.endTurn("Fine."))], reports: [Support.report(violations: 2, tag: "door swing")])
        let missing = FurniturePlacement(id: Support.uuid(901), itemID: Support.uuid(999), position: PlanPoint(x: 1, z: 1))
        let sofa = FurniturePlacement(id: Support.uuid(902), itemID: Support.sofaID, position: PlanPoint(x: 2, z: 2))
        let request = Support.critiqueRequest(layout: Support.layout([missing, sofa]))

        _ = try await setup.assistant.critiqueLayout(request, progress: { _ in })

        let blocks = try #require(try Support.messages(setup.harness, at: 0).first?["content"]?.arrayValue)
        let volatile = blocks.last?["text"]?.stringValue ?? ""
        #expect(volatile.contains("door swing 0"))
        #expect(volatile.contains("door swing 1"))
        let input = try #require(setup.validator.inputs.first)
        #expect(input.placements.map(\.id) == [Support.uuid(902)], "the missing item is not validated")
        #expect(input.placements.first?.modelLabel == "placement 2 (i1 \"My sofa\")", "numbered like the layout JSON")
        #expect(input.featureLabels[Support.roomID] == "room r1 \"Living room\"")
    }

    @Test("a long answer is capped at maxCritiqueLength")
    func capped() async throws {
        let long = String(repeating: "a", count: LayoutAssistantLimits.maxCritiqueLength + 500)
        let setup = Support.setup([.ok(Support.endTurn(long))])

        let critique = try await setup.assistant.critiqueLayout(Support.critiqueRequest(), progress: { _ in })

        #expect(critique.text.count == LayoutAssistantLimits.maxCritiqueLength)
    }

    @Test("an empty answer throws emptyAnswer")
    func emptyAnswer() async {
        let setup = Support.setup([.ok(Support.endTurn(" \\n\\t "))])

        await #expect(throws: LayoutAssistantError.emptyAnswer) {
            try await setup.assistant.critiqueLayout(Support.critiqueRequest(), progress: { _ in })
        }
    }

    @Test("a layout without known placements throws emptyLayout before any request")
    func emptyLayout() async {
        let unknown = FurniturePlacement(itemID: Support.uuid(999), position: PlanPoint(x: 1, z: 1))
        for layout in [Support.layout([]), Support.layout([unknown])] {
            let setup = Support.setup([.ok(Support.endTurn("Fine."))])
            await #expect(throws: LayoutAssistantError.emptyLayout) {
                try await setup.assistant.critiqueLayout(Support.critiqueRequest(layout: layout), progress: { _ in })
            }
            #expect(setup.harness.transport.requestCount == 0)
            #expect(setup.validator.callCount == 0)
        }
    }

    @Test("a plan without rooms throws noRooms before any request")
    func noRooms() async {
        let setup = Support.setup([.ok(Support.endTurn("Fine."))])

        await #expect(throws: LayoutAssistantError.noRooms) {
            try await setup.assistant.critiqueLayout(Support.critiqueRequest(plan: FloorPlan()), progress: { _ in })
        }
        #expect(setup.harness.transport.requestCount == 0)
    }

    @Test("a tool call the model makes anyway is ignored and the text is used")
    func strayToolIgnored() async throws {
        let setup = Support.setup([.ok(Support.textThenStrayTool("Move the sofa closer to the window."))])

        let critique = try await setup.assistant.critiqueLayout(Support.critiqueRequest(), progress: { _ in })

        #expect(critique.text == "Move the sofa closer to the window.")
        #expect(setup.harness.transport.requestCount == 1)
    }

    @Test("Claude errors are thrown unchanged")
    func claudeError() async {
        let setup = Support.setup([.ok(ClaudeFixtures.refusal)])

        await #expect(throws: ClaudeError.refusal(category: "cyber")) {
            try await setup.assistant.critiqueLayout(Support.critiqueRequest(), progress: { _ in })
        }
    }

    @Test("critique text cleaning keeps newlines and tabs and drops other control characters")
    func textCleaning() {
        let raw = "\u{0000}  Title\r\nLine\u{001B}[31m two\tend \u{007F}\n"
        #expect(ClaudeLayoutAssistant.critiqueText(from: raw) == "Title\nLine[31m two\tend")
    }
}
