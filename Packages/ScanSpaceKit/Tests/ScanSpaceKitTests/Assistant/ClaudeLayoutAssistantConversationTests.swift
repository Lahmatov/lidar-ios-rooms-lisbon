import Foundation
import Testing
@testable import ScanSpaceKit

private typealias Support = AssistantServiceTestSupport

/// The API answers 400 when `system`, `tools` or an earlier message changes while thinking
/// blocks are replayed. These tests fail on any such edit inside the fix loop.
@Suite("ClaudeLayoutAssistant conversation")
struct ClaudeLayoutAssistantConversationTests {
    /// One proposal at `x` whose thinking blocks, fallback block and text must all survive.
    private static func richProposal(x: Double, id: String) -> String {
        let input = Support.toolInput([AssistantServicePlacementJSON(x: x)])
        return #"""
        {
          "id": "msg_\#(id)", "type": "message", "role": "assistant", "model": "claude-sonnet-5-5",
          "content": [
            {"type": "thinking", "thinking": "", "signature": "sig-empty-\#(id)=="},
            {"type": "fallback", "from": {"model": "claude-sonnet-5-6"}, "to": {"model": "claude-sonnet-5-5"}},
            {"type": "thinking", "thinking": "Windows/doors first.", "signature": "sig-full-\#(id)=="},
            {"type": "text", "text": "Here is a layout."},
            {"type": "tool_use", "id": "\#(id)", "name": "propose_layout", "input": \#(input)}
          ],
          "stop_reason": "tool_use",
          "usage": {"input_tokens": 3200, "output_tokens": 410}
        }
        """#
    }

    @Test("every request extends the one before: system and tools are identical, messages are only appended")
    func everyRequestIsAPrefixOfTheNext() async throws {
        let setup = Support.setup(
            [
                .ok(ClaudeFixtures.pauseTurn),
                .ok(Self.richProposal(x: 1, id: "toolu_1")),
                .ok(Support.endTurn("Let me think.")),
                .ok(Self.richProposal(x: 2, id: "toolu_2")),
                .ok(Self.richProposal(x: 3, id: "toolu_3")),
            ],
            reports: [Support.report(violations: 2), Support.report(violations: 1)]
        )

        let outcome = try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })

        #expect(outcome.termination == .valid)
        let count = setup.harness.transport.requestCount
        try #require(count == 5)
        for index in 1..<count {
            let earlier = try setup.harness.transport.body(at: index - 1)
            let later = try setup.harness.transport.body(at: index)
            for field in ["system", "tools", "model", "output_config", "max_tokens"] {
                #expect(try later[field]?.jsonData() == earlier[field]?.jsonData(), "\(field) changed in request \(index)")
            }
            let sent = try Support.messages(setup.harness, at: index - 1).map { try $0.jsonData() }
            let next = try Support.messages(setup.harness, at: index).map { try $0.jsonData() }
            #expect(next.count > sent.count)
            #expect(Array(next.prefix(sent.count)) == sent, "request \(index) edits an earlier message")
        }
        let last = try Support.messages(setup.harness, at: count - 1)
        let replayed = last.compactMap { $0["content"] }
        let rich = try #require(try Support.content(of: Self.richProposal(x: 1, id: "toolu_1")))
        #expect(replayed.contains(rich), "empty thinking and fallback blocks come back unchanged and in place")
    }

    @Test("a model edited in Settings while a proposal runs does not reach the later rounds")
    func modelStaysForTheWholeProposal() async throws {
        let setup = Support.setup(
            [.ok(Self.richProposal(x: 1, id: "toolu_1")), .ok(Self.richProposal(x: 2, id: "toolu_2"))],
            reports: [Support.report(violations: 1)]
        )
        let settings = setup.harness.settings
        let editModel: LayoutAssistantProgressHandler = { value in
            if case .correcting = value { settings.save(AppSettings(claudeModel: "claude-op")) }
        }

        _ = try await setup.assistant.proposeLayout(Support.request(), progress: editModel)

        #expect(try setup.harness.transport.body(at: 1)["model"] == .string(AppSettings.defaultClaudeModel))
    }

    @Test("schema_enforcement_failed in the first round never reaches the validator")
    func schemaFailureInTheFirstRound() async {
        let failure = ClaudeConversationTests.fixture(Support.proposal(), stopReason: "schema_enforcement_failed")
        let setup = Support.setup([.ok(failure), .ok(failure)])

        await #expect(throws: ClaudeError.schemaEnforcementFailed) {
            try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })
        }
        #expect(setup.validator.callCount == 0)
        #expect(setup.harness.transport.requestCount == 2)
    }

    @Test("schema_enforcement_failed in a correction round keeps the best proposal so far")
    func schemaFailureInALaterRound() async throws {
        let failure = ClaudeConversationTests.fixture(Support.proposal(), stopReason: "schema_enforcement_failed")
        let setup = Support.setup(
            [.ok(Self.richProposal(x: 1, id: "toolu_1")), .ok(failure), .ok(failure)],
            reports: [Support.report(violations: 1)]
        )

        let outcome = try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })

        #expect(outcome.termination == .interrupted(.schemaEnforcementFailed))
        #expect(outcome.proposal.placements.first?.position.x == 1)
        #expect(setup.validator.callCount == 1)
    }

    @Test("a critique cut off by the context window is an error, not a finished answer")
    func truncatedCritique() async {
        let cutOff = ClaudeConversationTests.fixture(
            Support.endTurn("The sofa"), stopReason: "model_context_window_exceeded"
        )
        let setup = Support.setup([.ok(cutOff)])

        let error = await #expect(throws: ClaudeError.self) {
            try await setup.assistant.critiqueLayout(Support.critiqueRequest(), progress: { _ in })
        }
        #expect(error?.claudeTestIsInvalidResponse == true)
    }
}
