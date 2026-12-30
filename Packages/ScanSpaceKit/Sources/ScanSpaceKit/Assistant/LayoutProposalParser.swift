import Foundation

/// Turns the (untrusted) input of a `propose_layout` call into a proposal.
///
/// Nothing is trusted: every id is looked up in the references, every number is checked,
/// and what is wrong is reported as a boundary violation the model can fix, never thrown.
/// Entries that cannot become a placement are dropped; entries whose only problem is an
/// unknown `roomId` are kept (the app decides the room itself).
public enum LayoutProposalParser {
    public struct Result: Equatable, Sendable {
        public var proposal: LayoutProposal
        public var boundaryViolations: [LayoutViolation]
        /// The kept placements with their catalog items and model-facing labels, in the
        /// model's order, ready for the geometry validator.
        public var validationPlacements: [LayoutValidationPlacement]

        public init(
            proposal: LayoutProposal,
            boundaryViolations: [LayoutViolation],
            validationPlacements: [LayoutValidationPlacement]
        ) {
            self.proposal = proposal
            self.boundaryViolations = boundaryViolations
            self.validationPlacements = validationPlacements
        }
    }

    public static func parse(
        _ input: LayoutProposalToolInput,
        plan: FloorPlan,
        refs: LayoutAssistantRefs,
        makeID: () -> UUID = { UUID() }
    ) -> Result {
        let summary = LayoutAssistantInput.singleLine(input.summary ?? "", maxLength: LayoutAssistantLimits.maxSummaryLength)
        guard let entries = input.placements else {
            let violation = malformed(
                "The tool input has no `placements` array. Call propose_layout with `placements` and `summary`."
            )
            return Result(proposal: LayoutProposal(summary: summary), boundaryViolations: [violation], validationPlacements: [])
        }
        guard !entries.isEmpty else {
            let violation = malformed("`placements` is empty. Propose at least one placement.")
            return Result(proposal: LayoutProposal(summary: summary), boundaryViolations: [violation], validationPlacements: [])
        }

        var violations: [LayoutViolation] = []
        let limit = LayoutAssistantLimits.maxProposedPlacements
        if entries.count > limit {
            violations.append(LayoutViolation(
                kind: .tooManyPlacements,
                message: "`placements` has \(entries.count) entries; at most \(limit) are allowed, only the first \(limit) were read. Propose fewer pieces.",
                userDescription: "The proposal had too many pieces of furniture."
            ))
        }

        let context = Context(plan: plan, refs: refs, limit: coordinateLimit(for: plan))
        var placements: [FurniturePlacement] = []
        var reasons: [UUID: String] = [:]
        var validation: [LayoutValidationPlacement] = []
        for (index, entry) in entries.prefix(limit).enumerated() {
            switch resolve(entry, index: index, context: context, makeID: makeID) {
            case .dropped(let violation):
                violations.append(violation)
            case .kept(let kept, let roomViolation):
                placements.append(kept.placement)
                validation.append(kept.validation)
                if let reason = kept.reason { reasons[kept.placement.id] = reason }
                if let roomViolation { violations.append(roomViolation) }
            }
        }
        let proposal = LayoutProposal(placements: placements, reasons: reasons, summary: summary)
        return Result(proposal: proposal, boundaryViolations: violations, validationPlacements: validation)
    }

    // MARK: One entry

    private struct Context {
        let plan: FloorPlan
        let refs: LayoutAssistantRefs
        let limit: CoordinateLimit
    }

    private struct Kept {
        let placement: FurniturePlacement
        let validation: LayoutValidationPlacement
        let reason: String?
    }

    private enum Outcome {
        case dropped(LayoutViolation)
        case kept(Kept, roomViolation: LayoutViolation?)
    }

    private static func resolve(
        _ entry: LayoutProposalToolInput.Placement,
        index: Int,
        context: Context,
        makeID: () -> UUID
    ) -> Outcome {
        let name = "placements[\(index)]"
        guard entry.isObject else {
            return .dropped(malformed("\(name) is not an object. Every placement needs itemId, x, y, rotationDegrees, roomId and reason.", index: index))
        }
        guard let rawItem = entry.itemId, !rawItem.isEmpty else {
            return .dropped(unknownItem("\(name) has no itemId. Use an item reference from the catalog, such as i1.", index: index))
        }
        guard let itemID = context.refs.itemID(forRef: rawItem), let item = context.refs.item(id: itemID) else {
            let shown = LayoutValidationRules.sanitizedName(rawItem)
            return .dropped(unknownItem("\(name) uses itemId \"\(shown)\", which is not in the catalog. Use only item references from the catalog, such as i1.", index: index))
        }
        guard let x = entry.x, let y = entry.y, let rotation = entry.rotationDegrees,
              x.isFinite, y.isFinite, rotation.isFinite else {
            return .dropped(invalidNumber(name, entry: entry, index: index))
        }
        guard context.limit.contains(x: x, y: y) else {
            let message = "\(name) has x = \(describe(x)), y = \(describe(y)), which is far outside the floor plan "
                + "(\(context.limit.description)). Use coordinates in metres inside the rooms."
            return .dropped(LayoutViolation(
                kind: .coordinateOutOfRange, proposalIndex: index, message: message,
                userDescription: "A piece of furniture was placed far outside the rooms."
            ))
        }

        let position = PlanPoint(x: x, z: y)
        let placement = FurniturePlacement(
            id: makeID(),
            itemID: itemID,
            position: position,
            rotationDegrees: LayoutMath.normalizedDegrees(rotation),
            roomID: LayoutMath.roomID(containing: position, in: context.plan)
        )
        let label = context.refs.placementLabel(index: index, item: item)
        let validation = LayoutValidationPlacement(placement: placement, item: item, modelLabel: label)
        let reason = entry.reason.map { LayoutAssistantInput.singleLine($0, maxLength: LayoutAssistantLimits.maxReasonLength) }
        let kept = Kept(placement: placement, validation: validation, reason: (reason?.isEmpty ?? true) ? nil : reason)
        return .kept(kept, roomViolation: unknownRoomViolation(entry, name: name, index: index, placement: placement, context: context))
    }

    private static func unknownRoomViolation(
        _ entry: LayoutProposalToolInput.Placement,
        name: String,
        index: Int,
        placement: FurniturePlacement,
        context: Context
    ) -> LayoutViolation? {
        guard let rawRoom = entry.roomId, !rawRoom.isEmpty, context.refs.roomID(forRef: rawRoom) == nil else { return nil }
        let shown = LayoutValidationRules.sanitizedName(rawRoom)
        let known = context.refs.rooms.map(\.ref).joined(separator: ", ")
        let options = known.isEmpty ? "the plan has no rooms" : "the rooms are \(known)"
        return LayoutViolation(
            kind: .unknownRoom,
            placementIDs: [placement.id],
            itemIDs: [placement.itemID],
            proposalIndex: index,
            message: "\(name) uses roomId \"\(shown)\", which is not a room (\(options)). Use a room reference.",
            userDescription: "A piece of furniture named a room that does not exist."
        )
    }

    // MARK: Violations

    private static func malformed(_ message: String, index: Int? = nil) -> LayoutViolation {
        LayoutViolation(
            kind: .malformedProposal,
            proposalIndex: index,
            message: message,
            userDescription: "The proposal was not in the expected format."
        )
    }

    private static func unknownItem(_ message: String, index: Int) -> LayoutViolation {
        LayoutViolation(
            kind: .unknownItem,
            proposalIndex: index,
            message: message,
            userDescription: "The proposal used furniture that is not in the catalog."
        )
    }

    private static func invalidNumber(_ name: String, entry: LayoutProposalToolInput.Placement, index: Int) -> LayoutViolation {
        let fields: [(String, Double?)] = [("x", entry.x), ("y", entry.y), ("rotationDegrees", entry.rotationDegrees)]
        let bad = fields.filter { $0.1 == nil || !($0.1?.isFinite ?? false) }.map { $0.0 }
        let list = bad.joined(separator: ", ")
        return LayoutViolation(
            kind: .invalidNumber,
            proposalIndex: index,
            message: "\(name) has a missing or non-finite number in: \(list). x, y and rotationDegrees must be finite numbers.",
            userDescription: "A piece of furniture had an invalid position."
        )
    }

    private static func describe(_ value: Double) -> String {
        guard let rounded = PromptNumber.rounded(value) else { return "?" }
        return String(rounded)
    }

    // MARK: Coordinate range

    private struct CoordinateLimit {
        let minX: Double
        let maxX: Double
        let minZ: Double
        let maxZ: Double
        let hasBounds: Bool

        func contains(x: Double, y: Double) -> Bool {
            x >= minX && x <= maxX && y >= minZ && y <= maxZ
        }

        var description: String {
            hasBounds ? "the plan spans x \(trim(minX)) to \(trim(maxX)), y \(trim(minZ)) to \(trim(maxZ))" : "no plan outline is known"
        }

        private func trim(_ value: Double) -> String {
            String(PromptNumber.rounded(value) ?? 0)
        }
    }

    /// The plan's bounds grown by `coordinateMarginMeters`; ±`maxCoordinateMeters` when
    /// the plan has no geometry.
    private static func coordinateLimit(for plan: FloorPlan) -> CoordinateLimit {
        var points: [PlanPoint] = []
        for room in plan.rooms { points.append(contentsOf: room.polygon) }
        for wall in plan.walls { points.append(contentsOf: [wall.start, wall.end]) }
        for door in plan.doors { points.append(contentsOf: [door.start, door.end]) }
        for window in plan.windows { points.append(contentsOf: [window.start, window.end]) }
        for opening in plan.openings { points.append(contentsOf: [opening.start, opening.end]) }
        for object in plan.objects { points.append(contentsOf: object.footprint) }
        let finite = points.filter { $0.x.isFinite && $0.z.isFinite }
        guard let bounds = PlanBounds(points: finite) else {
            let limit = LayoutAssistantLimits.maxCoordinateMeters
            return CoordinateLimit(minX: -limit, maxX: limit, minZ: -limit, maxZ: limit, hasBounds: false)
        }
        let margin = LayoutAssistantLimits.coordinateMarginMeters
        return CoordinateLimit(
            minX: bounds.minX - margin, maxX: bounds.maxX + margin,
            minZ: bounds.minZ - margin, maxZ: bounds.maxZ + margin,
            hasBounds: true
        )
    }
}
