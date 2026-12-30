import Foundation
import Testing
@testable import ScanSpaceKit

private typealias Support = AssistantServiceTestSupport

@Suite("ClaudeLayoutAssistant proposal")
struct ClaudeLayoutAssistantProposalTests {
    @Test("a valid first proposal: one request, .valid, placements mapped with y as plan z")
    func validFirstProposal() async throws {
        let placement = AssistantServicePlacementJSON(itemId: "i1", x: 2.5, y: 1.25, rotationDegrees: 90, roomId: "r1")
        let setup = Support.setup([.ok(Support.proposal([placement]))])
        let recorder = await AssistantServiceProgressRecorder()
        let handler = await recorder.handler

        let outcome = try await setup.assistant.proposeLayout(Support.request(), progress: handler)

        #expect(setup.harness.transport.requestCount == 1)
        #expect(outcome.termination == .valid)
        #expect(outcome.isValid)
        #expect(outcome.isCatalogTruncated == false)
        #expect(outcome.rounds == [LayoutProposalRound(number: 1, placementCount: 1, violationCount: 0)])
        let mapped = try #require(outcome.proposal.placements.first)
        #expect(outcome.proposal.placements.count == 1)
        #expect(mapped.id == Support.uuid(5_001), "ids come from the injected makeID")
        #expect(mapped.itemID == Support.sofaID)
        #expect(mapped.position == PlanPoint(x: 2.5, z: 1.25))
        #expect(mapped.rotationDegrees == 90)
        #expect(mapped.roomID == Support.roomID)
        #expect(outcome.proposal.summary == "A cosy layout")
        #expect(outcome.proposal.reasons[mapped.id] == "Facing the window")
    }

    @Test("the request has the system prompt, the strict tool, tool_choice auto, effort medium and a cache breakpoint")
    func requestBody() async throws {
        let setup = Support.setup([.ok(Support.proposal())])

        _ = try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })

        let body = try setup.harness.transport.body(at: 0)
        #expect(body["system"] == .string(LayoutAssistantPromptBuilder.proposalSystemPrompt))
        let tools = try #require(body["tools"]?.arrayValue)
        #expect(tools.count == 1)
        #expect(tools.first?["name"] == .string("propose_layout"))
        #expect(tools.first?["strict"] == .bool(true))
        let autoChoice: ClaudeJSONValue = ["type": "auto"]
        let mediumEffort: ClaudeJSONValue = ["effort": "medium"]
        #expect(body["tool_choice"] == autoChoice)
        #expect(body["output_config"] == mediumEffort)
        for forbidden in ["temperature", "top_p", "top_k", "thinking"] {
            #expect(body[forbidden] == nil, "\(forbidden) must never be sent")
        }
        let messages = try Support.messages(setup.harness, at: 0)
        #expect(messages.count == 1)
        let blocks = try #require(messages.first?["content"]?.arrayValue)
        #expect(blocks.count == 2)
        let ephemeral: ClaudeJSONValue = ["type": "ephemeral"]
        #expect(blocks.first?["cache_control"] == ephemeral, "the stable context ends the cached prefix")
        #expect(blocks.last?["cache_control"] == nil)
        let volatile = blocks.last?["text"]?.stringValue ?? ""
        #expect(volatile.contains("Arrange the living room"))
    }

    @Test("the validator gets the parsed placements, the settings and the feature labels")
    func validatorInput() async throws {
        let placements = [
            AssistantServicePlacementJSON(itemId: "i1", x: 2, y: 1),
            AssistantServicePlacementJSON(itemId: "i2", x: 3, y: 3),
        ]
        let setup = Support.setup([.ok(Support.proposal(placements))])
        var request = Support.request()
        request.settings.minClearanceMeters = 0.9

        _ = try await setup.assistant.proposeLayout(request, progress: { _ in })

        let input = try #require(setup.validator.inputs.first)
        #expect(setup.validator.callCount == 1)
        #expect(input.placements.map(\.item.id) == [Support.sofaID, Support.tableID])
        #expect(input.placements.first?.modelLabel == "placement 1 (i1 \"My sofa\")")
        #expect(input.settings.minClearanceMeters == 0.9)
        #expect(input.featureLabels[Support.roomID] == "room r1 \"Living room\"")
    }

    @Test("no tool call: one reminder appended to the history, then the proposal is used")
    func reminderThenSuccess() async throws {
        let setup = Support.setup([.ok(Support.endTurn("Here is my idea.")), .ok(Support.proposal())])

        let outcome = try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })

        #expect(outcome.termination == .valid)
        #expect(setup.harness.transport.requestCount == 2)
        let first = try Support.messages(setup.harness, at: 0)
        let second = try Support.messages(setup.harness, at: 1)
        #expect(second.count == 3)
        #expect(Array(second.prefix(1)) == first)
        let assistantContent = try Support.content(of: Support.endTurn("Here is my idea."))
        #expect(second[1]["content"] == assistantContent)
        #expect(second[2]["role"] == .string("user"))
        #expect(second[2]["content"]?[0]?["text"] == .string(LayoutAssistantPromptBuilder.missingToolReminder))
    }

    @Test("no tool call after the reminder either: ClaudeError.missingToolUse")
    func missingToolTwice() async {
        let setup = Support.setup([.ok(Support.endTurn("No.")), .ok(Support.endTurn("Still no."))])

        await #expect(throws: ClaudeError.missingToolUse) {
            try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })
        }
        #expect(setup.harness.transport.requestCount == 2)
        #expect(setup.validator.callCount == 0)
    }

    @Test("a Claude error in round 1 is thrown unchanged")
    func errorInFirstRound() async {
        let setup = Support.setup([Support.errorStep(status: 401, body: ClaudeFixtures.authentication401)])

        await #expect(throws: ClaudeError.authentication) {
            try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })
        }
        #expect(setup.harness.transport.requestCount == 1)
    }

    @Test("refusal and max_tokens map to the existing ClaudeError cases")
    func refusalAndMaxTokens() async {
        let refused = Support.setup([.ok(ClaudeFixtures.refusal)])
        await #expect(throws: ClaudeError.refusal(category: "cyber")) {
            try await refused.assistant.proposeLayout(Support.request(), progress: { _ in })
        }

        let truncated = Support.setup([.ok(ClaudeFixtures.maxTokens)])
        await #expect(throws: ClaudeError.maxTokens) {
            try await truncated.assistant.proposeLayout(Support.request(), progress: { _ in })
        }
        #expect(truncated.validator.callCount == 0, "a cut-off tool input is never parsed")
    }

    @Test("an empty or too long request fails before any request is sent")
    func invalidRequestText() async {
        let empty = Support.setup([.ok(Support.proposal())])
        await #expect(throws: LayoutAssistantError.emptyRequest) {
            try await empty.assistant.proposeLayout(Support.request("  \n\t "), progress: { _ in })
        }
        #expect(empty.harness.transport.requestCount == 0)

        let long = Support.setup([.ok(Support.proposal())])
        let text = String(repeating: "a", count: LayoutAssistantLimits.maxRequestLength + 1)
        await #expect(throws: LayoutAssistantError.requestTooLong(maxLength: LayoutAssistantLimits.maxRequestLength)) {
            try await long.assistant.proposeLayout(Support.request(text), progress: { _ in })
        }
        #expect(long.harness.transport.requestCount == 0)
    }

    @Test("a plan without a usable room fails with noRooms before any request")
    func noRooms() async {
        let degenerate = FloorPlan(rooms: [
            FloorPlan.Room(name: "Line", polygon: [PlanPoint(x: 0, z: 0), PlanPoint(x: 1, z: 0)]),
        ])
        for plan in [FloorPlan(), degenerate] {
            let setup = Support.setup([.ok(Support.proposal())])
            await #expect(throws: LayoutAssistantError.noRooms) {
                try await setup.assistant.proposeLayout(Support.request(plan: plan), progress: { _ in })
            }
            #expect(setup.harness.transport.requestCount == 0)
        }
    }

    @Test("an empty catalog fails with emptyCatalog before any request")
    func emptyCatalog() async {
        let setup = Support.setup([.ok(Support.proposal())])

        await #expect(throws: LayoutAssistantError.emptyCatalog) {
            try await setup.assistant.proposeLayout(Support.request(catalog: .empty), progress: { _ in })
        }
        #expect(setup.harness.transport.requestCount == 0)
    }

    @Test("a task cancelled before it starts throws CancellationError without a request")
    func cancelledBeforeStart() async {
        let setup = Support.setup([.ok(Support.proposal())])
        let assistant = setup.assistant

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await assistant.proposeLayout(Support.request(), progress: { _ in })
        }

        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        #expect(setup.harness.transport.requestCount == 0)
    }

    @Test("progress: preparing, waiting, validating, correcting, then the next round")
    func progressSequence() async throws {
        let setup = Support.setup(
            [.ok(Support.proposal()), .ok(Support.proposal(toolUseID: "toolu_02"))],
            reports: [Support.report(violations: 2)]
        )
        let recorder = await AssistantServiceProgressRecorder()
        let handler = await recorder.handler

        _ = try await setup.assistant.proposeLayout(Support.request(), progress: handler)

        let values = await recorder.values
        #expect(values == [
            .preparing,
            .waitingForModel(round: 1, maxRounds: 4),
            .validating(round: 1),
            .correcting(round: 1, violationCount: 2),
            .waitingForModel(round: 2, maxRounds: 4),
            .validating(round: 2),
        ])
    }

    @Test("the API key never appears in a request body or a log line")
    func keyNeverLeaks() async throws {
        let setup = Support.setup(
            [.ok(Support.proposal()), .ok(Support.proposal(toolUseID: "toolu_02"))],
            reports: [Support.report(violations: 1)]
        )

        _ = try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })

        #expect(setup.harness.transport.requestCount == 2)
        for body in Support.bodies(setup.harness) {
            #expect(!body.contains(ClaudeFixtures.apiKey))
        }
        for line in setup.harness.logs.captured {
            #expect(!line.contains(ClaudeFixtures.apiKey))
        }
    }

    @Test("a catalog larger than the prompt cap is reported as truncated")
    func catalogTruncated() async throws {
        var items = [Support.sofa()]
        for index in 0..<LayoutAssistantLimits.maxCatalogItems {
            items.append(FurnitureItem(
                id: Support.uuid(10_000 + index), name: "Chair \(index)", category: .chair,
                widthCm: 45, depthCm: 50, heightCm: 90, source: .generic
            ))
        }
        let catalog = FurnitureCatalog(userItems: items, builtInItems: [])
        let setup = Support.setup([.ok(Support.proposal())])

        let outcome = try await setup.assistant.proposeLayout(Support.request(catalog: catalog), progress: { _ in })

        #expect(outcome.isCatalogTruncated)
    }
}
