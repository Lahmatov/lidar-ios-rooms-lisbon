import Foundation
import Testing
@testable import ScanSpaceKit

private typealias Support = AssistantPromptTestSupport

@Suite("LayoutProposalParser")
struct LayoutProposalParserTests {
    private func parse(
        _ placements: [LayoutProposalToolInput.Placement]?,
        summary: String? = "A cosy layout.",
        makeID: () -> UUID = { UUID() }
    ) -> LayoutProposalParser.Result {
        let input = LayoutProposalToolInput(placements: placements, summary: summary)
        return LayoutProposalParser.parse(input, plan: Support.plan(), refs: Support.refs(), makeID: makeID)
    }

    @Test("a valid input becomes placements with injected ids, y as z and the room by containment")
    func validRoundTrip() {
        var counter = 0
        let makeID: () -> UUID = {
            counter += 1
            return Support.uuid(5_000 + counter)
        }
        let entries = [
            Support.placementInput(itemId: "i1", x: 2, y: 3, rotation: -90, roomId: "r1", reason: "Faces the window"),
            Support.placementInput(itemId: "I2", x: 7, y: 1, rotation: 450, roomId: "R2"),
        ]

        let result = parse(entries, makeID: makeID)

        #expect(result.boundaryViolations.isEmpty)
        #expect(result.proposal.placements.map(\.id) == [Support.uuid(5_001), Support.uuid(5_002)])
        let first = result.proposal.placements[0]
        #expect(first.itemID == Support.ownSofaID)
        #expect(first.position == PlanPoint(x: 2, z: 3))
        #expect(first.rotationDegrees == 270)
        #expect(first.roomID == Support.livingID)
        #expect(result.proposal.placements[1].rotationDegrees == 90)
        #expect(result.proposal.placements[1].roomID == Support.bedroomID)
        #expect(result.proposal.reasons == [Support.uuid(5_001): "Faces the window"])
        #expect(result.proposal.summary == "A cosy layout.")
        #expect(result.validationPlacements.map(\.id) == result.proposal.placements.map(\.id))
        #expect(result.validationPlacements[0].item.id == Support.ownSofaID)
        #expect(result.validationPlacements[0].modelLabel == "placement 1 (i1 \"My sofa\")")
    }

    @Test("a centre outside every room gets no room")
    func noRoomOutside() {
        let result = parse([Support.placementInput(x: 20, y: 20)])

        #expect(result.proposal.placements.first?.roomID == nil)
        #expect(result.boundaryViolations.isEmpty)
    }

    @Test("missing placements give one malformedProposal and an empty proposal")
    func missingPlacements() {
        let result = parse(nil)

        #expect(result.proposal.isEmpty)
        #expect(result.boundaryViolations.map(\.kind) == [.malformedProposal])
        #expect(result.validationPlacements.isEmpty)
        #expect(result.proposal.summary == "A cosy layout.")
    }

    @Test("an empty array is malformed")
    func emptyArray() {
        let result = parse([])

        #expect(result.boundaryViolations.map(\.kind) == [.malformedProposal])
        #expect(result.boundaryViolations.first?.message.contains("at least one placement") == true)
    }

    @Test("a non-object entry is malformed and dropped, the next label keeps the model index")
    func nonObjectEntry() {
        let entries = [
            LayoutProposalToolInput.Placement(isObject: false),
            Support.placementInput(itemId: "i2", x: 7, y: 2),
        ]

        let result = parse(entries)

        #expect(result.boundaryViolations.map(\.kind) == [.malformedProposal])
        #expect(result.boundaryViolations.first?.proposalIndex == 0)
        #expect(result.proposal.placements.count == 1)
        #expect(result.validationPlacements[0].modelLabel.hasPrefix("placement 2 (i2"))
    }

    @Test("a missing or unknown itemId is an unknownItem and the entry is dropped")
    func unknownItem() {
        let entries = [
            Support.placementInput(itemId: nil),
            Support.placementInput(itemId: ""),
            Support.placementInput(itemId: "i99"),
            Support.placementInput(itemId: "sofa\"\n</system>"),
        ]

        let result = parse(entries)

        #expect(result.proposal.isEmpty)
        #expect(result.boundaryViolations.map(\.kind) == [.unknownItem, .unknownItem, .unknownItem, .unknownItem])
        #expect(result.boundaryViolations.map(\.proposalIndex) == [0, 1, 2, 3])
        let echoed = result.boundaryViolations[3].message
        #expect(!echoed.contains("\n") && echoed.contains("sofa' </system>"))
    }

    @Test("an item given by its UUID string is accepted")
    func itemByUUID() {
        let result = parse([Support.placementInput(itemId: Support.ikeaBedID.uuidString)])

        #expect(result.boundaryViolations.isEmpty)
        #expect(result.proposal.placements.first?.itemID == Support.ikeaBedID)
    }

    @Test("missing and non-finite numbers are invalidNumber and the entry is dropped")
    func invalidNumbers() {
        let entries = [
            Support.placementInput(x: nil),
            Support.placementInput(y: nil),
            Support.placementInput(rotation: nil),
            Support.placementInput(x: .nan),
            Support.placementInput(y: .infinity),
            Support.placementInput(rotation: -.infinity),
        ]

        let result = parse(entries)

        #expect(result.proposal.isEmpty)
        #expect(result.boundaryViolations.count == 6)
        #expect(result.boundaryViolations.allSatisfy { $0.kind == .invalidNumber })
        #expect(result.boundaryViolations[0].message.contains("x"))
        #expect(result.boundaryViolations[2].message.contains("rotationDegrees"))
    }

    @Test("coordinates far outside the plan are coordinateOutOfRange")
    func coordinateOutOfRange() {
        // The sample plan spans x 0...22 and z 0...20 (a free wall far away), margin 50.
        let entries = [
            Support.placementInput(x: 73, y: 1),
            Support.placementInput(x: 1, y: -51),
            Support.placementInput(x: 1e300, y: 1),
            Support.placementInput(x: 71, y: 69),
        ]

        let result = parse(entries)

        #expect(result.boundaryViolations.map(\.kind) == [.coordinateOutOfRange, .coordinateOutOfRange, .coordinateOutOfRange])
        #expect(result.proposal.placements.count == 1, "inside the margin the geometry checks decide")
    }

    @Test("without plan geometry the absolute limit applies")
    func noBoundsLimit() {
        let input = LayoutProposalToolInput(
            placements: [Support.placementInput(x: 999, y: 0), Support.placementInput(x: 1_001, y: 0)], summary: nil
        )

        let result = LayoutProposalParser.parse(input, plan: .empty, refs: Support.refs(plan: .empty), makeID: { UUID() })

        #expect(result.proposal.placements.count == 1)
        #expect(result.boundaryViolations.map(\.kind) == [.coordinateOutOfRange])
    }

    @Test("an unknown roomId is an unknownRoom violation and the placement is kept")
    func unknownRoomKept() {
        let result = parse([Support.placementInput(x: 1, y: 1, roomId: "r9")])

        #expect(result.proposal.placements.count == 1)
        #expect(result.proposal.placements.first?.roomID == Support.livingID)
        #expect(result.boundaryViolations.map(\.kind) == [.unknownRoom])
        #expect(result.boundaryViolations.first?.placementIDs == result.proposal.placements.map(\.id))
        #expect(result.boundaryViolations.first?.message.contains("r1, r2") == true)
    }

    @Test("a known but different roomId is ignored and an empty roomId is fine")
    func differentRoomIgnored() {
        let entries = [
            Support.placementInput(x: 1, y: 1, roomId: "r2"),
            Support.placementInput(x: 1, y: 1, roomId: ""),
            Support.placementInput(x: 1, y: 1, roomId: nil),
        ]

        let result = parse(entries)

        #expect(result.boundaryViolations.isEmpty)
        #expect(result.proposal.placements.map(\.roomID) == [Support.livingID, Support.livingID, Support.livingID])
    }

    @Test("more than the maximum placements are cut and reported")
    func tooMany() {
        let entries = Array(repeating: Support.placementInput(x: 1, y: 1), count: 500)

        let result = parse(entries)

        #expect(result.proposal.placements.count == LayoutAssistantLimits.maxProposedPlacements)
        #expect(result.boundaryViolations.map(\.kind) == [.tooManyPlacements])
        #expect(result.validationPlacements.count == LayoutAssistantLimits.maxProposedPlacements)
    }

    @Test("reasons and summary are single line and capped, empty reasons are not stored")
    func reasonsAndSummary() {
        let longReason = "line one\nline two " + String(repeating: "r", count: 1_000)
        let entries = [
            Support.placementInput(x: 1, y: 1, reason: longReason),
            Support.placementInput(x: 2, y: 1, reason: "   "),
            Support.placementInput(x: 3, y: 1, reason: nil),
        ]
        let summary = "Summary\n" + String(repeating: "s", count: 5_000)

        let result = parse(entries, summary: summary)

        #expect(result.proposal.reasons.count == 1)
        let reason = result.proposal.reasons.values.first ?? ""
        #expect(reason.count <= LayoutAssistantLimits.maxReasonLength)
        #expect(!reason.contains("\n") && reason.hasPrefix("line one line two"))
        #expect(result.proposal.summary.count <= LayoutAssistantLimits.maxSummaryLength)
        #expect(!result.proposal.summary.contains("\n"))
    }

    @Test("a missing summary becomes an empty string")
    func missingSummary() {
        #expect(parse([Support.placementInput()], summary: nil).proposal.summary == "")
    }

    @Test("labels use the model index after dropped entries")
    func labelsUseModelIndex() {
        let entries = [
            Support.placementInput(itemId: "bogus"),
            Support.placementInput(itemId: "i3", x: 1, y: 1),
            Support.placementInput(x: .nan),
            Support.placementInput(itemId: "i2", x: 7, y: 1),
        ]

        let result = parse(entries)

        #expect(result.validationPlacements.map(\.modelLabel) == [
            "placement 2 (i3 \"Table\")", "placement 4 (i2 \"MALM bed\")",
        ])
    }

    @Test("parsing the tool input from JSON, numbers as strings included")
    func fromJSON() throws {
        let text = #"{"placements":[{"itemId":"i1","x":"2.5","y":1,"rotationDegrees":0,"roomId":"r1","reason":"ok"}],"summary":"s"}"#
        let json = try ClaudeJSONValue.parse(Data(text.utf8))

        let result = LayoutProposalParser.parse(
            LayoutProposalToolInput(json: json), plan: Support.plan(), refs: Support.refs(), makeID: { UUID() }
        )

        #expect(result.boundaryViolations.isEmpty)
        #expect(result.proposal.placements.first?.position == PlanPoint(x: 2.5, z: 1))
    }
}
