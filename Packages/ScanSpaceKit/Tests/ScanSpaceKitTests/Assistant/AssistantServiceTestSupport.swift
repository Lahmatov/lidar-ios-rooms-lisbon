import Foundation
import Synchronization
@testable import ScanSpaceKit

/// Scripted `LayoutValidating`: returns the queued reports in order (then `.valid`) and
/// records every input. Never blocks: the lock only guards the queue.
final class AssistantServiceFakeValidator: LayoutValidating {
    private struct State {
        var reports: [LayoutValidationReport]
        var inputs: [LayoutValidationInput] = []
    }

    private let state: Mutex<State>

    init(_ reports: [LayoutValidationReport] = []) {
        state = Mutex(State(reports: reports))
    }

    var inputs: [LayoutValidationInput] { state.withLock { $0.inputs } }
    var callCount: Int { state.withLock { $0.inputs.count } }

    func validate(_ input: LayoutValidationInput) -> LayoutValidationReport {
        state.withLock { state in
            state.inputs.append(input)
            return state.reports.isEmpty ? .valid : state.reports.removeFirst()
        }
    }
}

/// Collects the progress values the service reports (on the main actor).
@MainActor
final class AssistantServiceProgressRecorder {
    private(set) var values: [LayoutAssistantProgress] = []

    var handler: LayoutAssistantProgressHandler {
        { value in self.values.append(value) }
    }
}

/// Counter-based, deterministic placement ids.
final class AssistantServiceIDSequence: Sendable {
    private let counter = Mutex(0)

    var makeID: @Sendable () -> UUID {
        { [self] in
            let number: Int = counter.withLock { value in
                value += 1
                return value
            }
            return AssistantServiceTestSupport.uuid(5_000 + number)
        }
    }
}

/// One placement as the model writes it in `propose_layout`.
struct AssistantServicePlacementJSON {
    var itemId: String = "i1"
    var x: Double = 2
    var y: Double = 1.5
    var rotationDegrees: Double = 0
    var roomId: String? = "r1"
    var reason: String = "Facing the window"

    var json: String {
        let room = roomId.map { "\"\($0)\"" } ?? "null"
        return #"{"itemId": "\#(itemId)", "x": \#(x), "y": \#(y), "rotationDegrees": \#(rotationDegrees), "roomId": \#(room), "reason": "\#(reason)"}"#
    }
}

enum AssistantServiceTestSupport {
    static func uuid(_ number: Int) -> UUID {
        let digits = String(number)
        let padded = String(repeating: "0", count: Swift.max(0, 12 - digits.count)) + digits
        return UUID(uuidString: "00000000-0000-0000-0000-" + padded) ?? UUID()
    }

    static let roomID = uuid(1)
    /// Own furniture comes first in the prompt, so the sofa is `i1` and the table `i2`.
    static let sofaID = uuid(100)
    static let tableID = uuid(101)

    // MARK: Plan and catalog

    /// One living room x 0...5, z 0...4.
    static func plan() -> FloorPlan {
        FloorPlan(rooms: [
            FloorPlan.Room(
                id: roomID, name: "Living room",
                polygon: [
                    PlanPoint(x: 0, z: 0), PlanPoint(x: 5, z: 0),
                    PlanPoint(x: 5, z: 4), PlanPoint(x: 0, z: 4),
                ]
            ),
        ])
    }

    static func sofa() -> FurnitureItem {
        FurnitureItem(
            id: sofaID, name: "My sofa", category: .sofa, widthCm: 200, depthCm: 90, heightCm: 80,
            front: .positiveZ, source: .scanned
        )
    }

    static func table() -> FurnitureItem {
        FurnitureItem(
            id: tableID, name: "Table", category: .table, widthCm: 120, depthCm: 80, heightCm: 75,
            front: .positiveX, source: .generic
        )
    }

    static func catalog() -> FurnitureCatalog {
        FurnitureCatalog(userItems: [table(), sofa()], builtInItems: [])
    }

    static func request(
        _ text: String = "Arrange the living room",
        plan: FloorPlan? = nil,
        catalog: FurnitureCatalog? = nil
    ) -> LayoutProposalRequest {
        LayoutProposalRequest(plan: plan ?? Self.plan(), catalog: catalog ?? Self.catalog(), userRequest: text)
    }

    static func layout(_ placements: [FurniturePlacement]) -> FurnitureLayout {
        FurnitureLayout(name: "Main", placements: placements)
    }

    static func critiqueRequest(
        layout: FurnitureLayout? = nil,
        language: LayoutAssistantLanguage = .russian,
        plan: FloorPlan? = nil
    ) -> LayoutCritiqueRequest {
        let placement = FurniturePlacement(id: uuid(900), itemID: sofaID, position: PlanPoint(x: 2, z: 1), roomID: roomID)
        return LayoutCritiqueRequest(
            plan: plan ?? Self.plan(), catalog: catalog(), layout: layout ?? Self.layout([placement]),
            language: language
        )
    }

    // MARK: Service

    struct Setup {
        let harness: ClaudeTestSupport.Harness
        let validator: AssistantServiceFakeValidator
        let assistant: ClaudeLayoutAssistant
    }

    static func setup(
        _ steps: [ClaudeFakeTransport.Step],
        reports: [LayoutValidationReport] = []
    ) -> Setup {
        let harness = ClaudeTestSupport.harness(steps)
        let validator = AssistantServiceFakeValidator(reports)
        let ids = AssistantServiceIDSequence()
        let assistant = ClaudeLayoutAssistant(client: harness.client, validator: validator, makeID: ids.makeID)
        return Setup(harness: harness, validator: validator, assistant: assistant)
    }

    /// A report with `count` geometry violations, each with a distinct message.
    static func report(violations count: Int, tag: String = "overlap") -> LayoutValidationReport {
        var violations: [LayoutViolation] = []
        for index in 0..<count {
            violations.append(LayoutViolation(
                kind: .itemOverlap,
                featureID: uuid(700 + index),
                message: "\(tag) \(index): placement 1 overlaps placement 2 at x = 2, y = 1.5. Move one apart.",
                userDescription: "Two pieces overlap."
            ))
        }
        return LayoutValidationReport(violations: violations)
    }

    // MARK: Responses (recorded shape of ClaudeFixtures)

    static func toolInput(_ placements: [AssistantServicePlacementJSON], summary: String = "A cosy layout") -> String {
        let list = placements.map(\.json).joined(separator: ", ")
        return #"{"placements": [\#(list)], "summary": "\#(summary)"}"#
    }

    /// `stop_reason: tool_use`: a thinking block, then one `propose_layout` call.
    static func proposal(
        _ placements: [AssistantServicePlacementJSON] = [AssistantServicePlacementJSON()],
        toolUseID: String = "toolu_01Propose",
        signature: String = "EqQBCkYIBxgCKkBlayout-signature=="
    ) -> String {
        #"""
        {
          "id": "msg_01Layout",
          "type": "message",
          "role": "assistant",
          "model": "claude-sonnet-5-5",
          "content": [
            {"type": "thinking", "thinking": "", "signature": "\#(signature)"},
            {"type": "tool_use", "id": "\#(toolUseID)", "name": "propose_layout", "input": \#(toolInput(placements))}
          ],
          "stop_reason": "tool_use",
          "stop_sequence": null,
          "usage": {"input_tokens": 3200, "output_tokens": 410, "cache_creation_input_tokens": 2900, "cache_read_input_tokens": 0}
        }
        """#
    }

    /// Two `propose_layout` calls in one message (parallel tool use).
    static func twoProposals(firstID: String = "toolu_01First", secondID: String = "toolu_01Second") -> String {
        let first = toolInput([AssistantServicePlacementJSON()])
        let second = toolInput([AssistantServicePlacementJSON(itemId: "i2", x: 4, y: 3)])
        return #"""
        {
          "id": "msg_02Two",
          "type": "message",
          "role": "assistant",
          "model": "claude-sonnet-5-5",
          "content": [
            {"type": "thinking", "thinking": "", "signature": "EqQBCkYIBxgCKkBtwo=="},
            {"type": "text", "text": "Here are two options."},
            {"type": "tool_use", "id": "\#(firstID)", "name": "propose_layout", "input": \#(first)},
            {"type": "tool_use", "id": "\#(secondID)", "name": "propose_layout", "input": \#(second)}
          ],
          "stop_reason": "tool_use",
          "stop_sequence": null,
          "usage": {"input_tokens": 3200, "output_tokens": 600}
        }
        """#
    }

    /// A `propose_layout` call with an empty placements array.
    static let emptyProposal = #"""
    {
      "id": "msg_03Empty",
      "type": "message",
      "role": "assistant",
      "model": "claude-sonnet-5-5",
      "content": [
        {"type": "tool_use", "id": "toolu_03Empty", "name": "propose_layout", "input": {"placements": [], "summary": ""}}
      ],
      "stop_reason": "tool_use",
      "stop_sequence": null,
      "usage": {"input_tokens": 3200, "output_tokens": 20}
    }
    """#

    /// `end_turn` with text only (no tool call). Escape `text` for JSON yourself.
    static func endTurn(_ text: String) -> String {
        #"""
        {
          "id": "msg_04Text",
          "type": "message",
          "role": "assistant",
          "model": "claude-sonnet-5-5",
          "content": [
            {"type": "thinking", "thinking": "", "signature": "EqQBCkYIBxgCKkBtext=="},
            {"type": "text", "text": "\#(text)"}
          ],
          "stop_reason": "end_turn",
          "stop_sequence": null,
          "usage": {"input_tokens": 3000, "output_tokens": 300}
        }
        """#
    }

    /// Text, then a tool call nobody asked for (critique requests have no tools).
    static func textThenStrayTool(_ text: String) -> String {
        #"""
        {
          "id": "msg_05Stray",
          "type": "message",
          "role": "assistant",
          "model": "claude-sonnet-5-5",
          "content": [
            {"type": "text", "text": "\#(text)"},
            {"type": "tool_use", "id": "toolu_05Stray", "name": "propose_layout", "input": {"placements": [], "summary": ""}}
          ],
          "stop_reason": "tool_use",
          "stop_sequence": null,
          "usage": {"input_tokens": 3000, "output_tokens": 300}
        }
        """#
    }

    static func errorStep(status: Int, body: String, headers: [String: String] = [:]) -> ClaudeFakeTransport.Step {
        .response(status: status, body: body, headers: headers)
    }

    // MARK: Request inspection

    /// The `messages` array of recorded request `index`.
    static func messages(_ harness: ClaudeTestSupport.Harness, at index: Int) throws -> [ClaudeJSONValue] {
        try harness.transport.body(at: index)["messages"]?.arrayValue ?? []
    }

    /// The `content` array of a fixture response.
    static func content(of fixture: String) throws -> ClaudeJSONValue? {
        try ClaudeJSONValue.parse(Data(fixture.utf8))["content"]
    }

    /// Every recorded request body as text.
    static func bodies(_ harness: ClaudeTestSupport.Harness) -> [String] {
        harness.transport.requests.map { request in
            String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        }
    }
}
