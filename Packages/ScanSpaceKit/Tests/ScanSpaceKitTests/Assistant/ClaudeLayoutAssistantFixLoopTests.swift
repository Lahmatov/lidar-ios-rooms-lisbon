import Foundation
import Testing
@testable import ScanSpaceKit

private typealias Support = AssistantServiceTestSupport

@Suite("ClaudeLayoutAssistant fix loop")
struct ClaudeLayoutAssistantFixLoopTests {
    /// A proposal whose single placement sits at `x`, so rounds can be told apart.
    private func proposal(x: Double, id: String) -> ClaudeFakeTransport.Step {
        .ok(Support.proposal([AssistantServicePlacementJSON(x: x)], toolUseID: id))
    }

    @Test("violations go back append-only: earlier messages, the assistant content unchanged, one tool_result")
    func correctionIsAppendOnly() async throws {
        let firstResponse = Support.proposal(toolUseID: "toolu_01A", signature: "EqQBsig-round-one==")
        let setup = Support.setup(
            [.ok(firstResponse), proposal(x: 3, id: "toolu_02B")],
            reports: [Support.report(violations: 2, tag: "blocked door")]
        )

        let outcome = try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })

        #expect(outcome.termination == .valid)
        #expect(outcome.rounds.map(\.violationCount) == [2, 0])
        #expect(setup.harness.transport.requestCount == 2)
        let first = try Support.messages(setup.harness, at: 0)
        let second = try Support.messages(setup.harness, at: 1)
        #expect(second.count == first.count + 2)
        #expect(Array(second.prefix(first.count)) == first)
        #expect(try first[0].jsonData() == second[0].jsonData(), "the cached first message is byte-identical")

        #expect(second[1]["role"] == .string("assistant"))
        let assistantContent = try Support.content(of: firstResponse)
        #expect(second[1]["content"] == assistantContent)
        #expect(second[1]["content"]?[0]?["signature"] == .string("EqQBsig-round-one=="))

        #expect(second[2]["role"] == .string("user"))
        let results = try #require(second[2]["content"]?.arrayValue)
        #expect(results.count == 1)
        let result = try #require(results.first)
        #expect(result["type"] == .string("tool_result"))
        #expect(result["tool_use_id"] == .string("toolu_01A"))
        #expect(result["is_error"] == .bool(true))
        let text = result["content"]?.stringValue ?? ""
        #expect(text.contains("blocked door 0"))
        #expect(text.contains("blocked door 1"))
        #expect(text.contains("2 corrections"), "two of three corrections are left after this one")
    }

    @Test("the request body keeps system, tools and effort in every round")
    func laterRoundsKeepPrefix() async throws {
        let setup = Support.setup(
            [proposal(x: 2, id: "toolu_1"), proposal(x: 3, id: "toolu_2"), proposal(x: 4, id: "toolu_3")],
            reports: [Support.report(violations: 1), Support.report(violations: 1)]
        )

        _ = try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })

        let bodies = try (0..<3).map { try setup.harness.transport.body(at: $0) }
        for body in bodies.dropFirst() {
            #expect(body["system"] == bodies[0]["system"])
            #expect(body["tools"] == bodies[0]["tools"])
            #expect(body["output_config"] == bodies[0]["output_config"])
            #expect(try body["messages"]?[0]?.jsonData() == bodies[0]["messages"]?[0]?.jsonData())
        }
        let third = try Support.messages(setup.harness, at: 2)
        let second = try Support.messages(setup.harness, at: 1)
        #expect(third.count == 5)
        #expect(Array(third.prefix(3)) == second, "round 3 extends round 2's history")
    }

    @Test("two tool calls in one turn: two tool_results in one message, the first gets the findings")
    func twoToolCalls() async throws {
        let setup = Support.setup(
            [.ok(Support.twoProposals(firstID: "toolu_A", secondID: "toolu_B")), proposal(x: 3, id: "toolu_C")],
            reports: [Support.report(violations: 1, tag: "too narrow")]
        )

        _ = try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })

        let firstInput = try #require(setup.validator.inputs.first)
        #expect(firstInput.placements.map(\.item.id) == [Support.sofaID], "only the first call is the proposal")
        let second = try Support.messages(setup.harness, at: 1)
        let results = try #require(second.last?["content"]?.arrayValue)
        #expect(second.last?["role"] == .string("user"))
        #expect(results.count == 2)
        #expect(results[0]["tool_use_id"] == .string("toolu_A"))
        #expect(results[0]["content"]?.stringValue?.contains("too narrow") == true)
        #expect(results[1]["tool_use_id"] == .string("toolu_B"))
        #expect(results[1]["content"] == .string(LayoutAssistantPromptBuilder.ignoredToolCallText))
        #expect(results.allSatisfy { $0["is_error"] == .bool(true) })
    }

    @Test("stops after four proposals with roundLimitReached and the best proposal (later wins ties)")
    func roundLimitLaterWinsTie() async throws {
        let setup = Support.setup(
            [proposal(x: 1, id: "t1"), proposal(x: 2, id: "t2"), proposal(x: 3, id: "t3"), proposal(x: 4, id: "t4")],
            reports: [
                Support.report(violations: 3), Support.report(violations: 1),
                Support.report(violations: 2), Support.report(violations: 1),
            ]
        )

        let outcome = try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })

        #expect(setup.harness.transport.requestCount == LayoutAssistantLimits.maxProposals)
        #expect(outcome.termination == .roundLimitReached)
        #expect(outcome.rounds.map(\.number) == [1, 2, 3, 4])
        #expect(outcome.rounds.map(\.violationCount) == [3, 1, 2, 1])
        #expect(outcome.proposal.placements.first?.position.x == 4)
        #expect(outcome.report.count == 1)
    }

    @Test("the proposal with the fewest violations is kept when a later one is worse")
    func roundLimitFewestWins() async throws {
        let setup = Support.setup(
            [proposal(x: 1, id: "t1"), proposal(x: 2, id: "t2"), proposal(x: 3, id: "t3"), proposal(x: 4, id: "t4")],
            reports: [
                Support.report(violations: 3), Support.report(violations: 1),
                Support.report(violations: 2), Support.report(violations: 2),
            ]
        )

        let outcome = try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })

        #expect(outcome.termination == .roundLimitReached)
        #expect(outcome.proposal.placements.first?.position.x == 2)
        #expect(outcome.report.count == 1)
    }

    @Test("boundary violations (unknown itemId) are fed back like geometry ones")
    func boundaryViolationsFedBack() async throws {
        let placements = [
            AssistantServicePlacementJSON(itemId: "i1", x: 2, y: 1),
            AssistantServicePlacementJSON(itemId: "i99", x: 3, y: 3),
        ]
        let setup = Support.setup([.ok(Support.proposal(placements, toolUseID: "toolu_U")), proposal(x: 2, id: "toolu_V")])

        let outcome = try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })

        #expect(outcome.termination == .valid)
        #expect(outcome.rounds.first?.violationCount == 1)
        #expect(outcome.rounds.first?.placementCount == 1)
        let second = try Support.messages(setup.harness, at: 1)
        let result = try #require(second.last?["content"]?[0])
        #expect(result["tool_use_id"] == .string("toolu_U"))
        #expect(result["content"]?.stringValue?.contains("i99") == true)
    }

    @Test("a transient error in round 2 after a usable round 1 returns that proposal as interrupted")
    func transientErrorInLaterRound() async throws {
        let cases: [(ClaudeFakeTransport.Step, ClaudeError)] = [
            (Support.errorStep(status: 429, body: ClaudeFixtures.rateLimit429, headers: ["retry-after": "1"]),
             .rateLimited(retryAfter: 1)),
            (Support.errorStep(status: 529, body: ClaudeFixtures.overloaded529), .overloaded),
        ]
        for (failure, expected) in cases {
            // The client retries twice before it gives up.
            let setup = Support.setup(
                [proposal(x: 2, id: "t1"), failure, failure, failure],
                reports: [Support.report(violations: 2)]
            )

            let outcome = try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })

            #expect(outcome.termination == .interrupted(expected))
            #expect(outcome.proposal.placements.first?.position.x == 2)
            #expect(outcome.report.count == 2)
            #expect(outcome.rounds.count == 1)
            #expect(setup.harness.transport.requestCount == 4)
        }
    }

    @Test("no tool call in a correction round, also after the reminder: interrupted with missingToolUse")
    func missingToolInLaterRound() async throws {
        let setup = Support.setup(
            [proposal(x: 2, id: "t1"), .ok(Support.endTurn("Done.")), .ok(Support.endTurn("Done again."))],
            reports: [Support.report(violations: 1)]
        )

        let outcome = try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })

        #expect(outcome.termination == .interrupted(.missingToolUse))
        #expect(outcome.proposal.placements.count == 1)
        #expect(setup.harness.transport.requestCount == 3)
    }

    @Test("every proposal empty: noUsableProposal")
    func allEmpty() async {
        let steps: [ClaudeFakeTransport.Step] = Array(repeating: .ok(Support.emptyProposal), count: 4)
        let setup = Support.setup(steps)

        await #expect(throws: LayoutAssistantError.noUsableProposal) {
            try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })
        }
        #expect(setup.harness.transport.requestCount == 4)
    }

    @Test("an empty proposal never beats one with placements")
    func emptyNeverBeatsPlacements() async throws {
        let empty = ClaudeFakeTransport.Step.ok(Support.emptyProposal)
        let setup = Support.setup(
            [proposal(x: 2, id: "t1"), empty, empty, empty],
            reports: [Support.report(violations: 3)]
        )

        let outcome = try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })

        #expect(outcome.termination == .roundLimitReached)
        #expect(outcome.proposal.placements.first?.position.x == 2)
        #expect(outcome.report.count == 3)
    }

    @Test("an empty proposal followed by an error is not returned: the error is thrown")
    func errorAfterOnlyEmptyProposals() async {
        let failure = Support.errorStep(status: 529, body: ClaudeFixtures.overloaded529)
        let setup = Support.setup([.ok(Support.emptyProposal), failure, failure, failure])

        await #expect(throws: ClaudeError.overloaded) {
            try await setup.assistant.proposeLayout(Support.request(), progress: { _ in })
        }
    }

    @Test("cancellation between rounds throws CancellationError and sends no further request")
    func cancelledBetweenRounds() async {
        let setup = Support.setup(
            [proposal(x: 2, id: "t1"), proposal(x: 3, id: "t2")],
            reports: [Support.report(violations: 1)]
        )
        let assistant = setup.assistant
        // The handler runs inside the calling task, so it can cancel that task.
        let cancelOnCorrection: LayoutAssistantProgressHandler = { value in
            if case .correcting = value {
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }

        let task = Task {
            try await assistant.proposeLayout(Support.request(), progress: cancelOnCorrection)
        }

        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        #expect(setup.harness.transport.requestCount == 1)
    }
}
