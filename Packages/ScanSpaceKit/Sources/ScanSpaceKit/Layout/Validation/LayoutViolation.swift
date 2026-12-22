import Foundation

/// What is wrong with a layout. The first six kinds come from checking the model's raw
/// tool input at the boundary (`LayoutProposalParser`); the rest are found by the
/// geometry validator (`LayoutValidating`). The declaration order is the report order.
public enum LayoutViolationKind: String, Codable, CaseIterable, Sendable {
    // MARK: Boundary (the proposal itself is unusable)

    /// The tool input is not the expected object, or it has no placements at all.
    case malformedProposal
    /// More placements than `LayoutAssistantLimits.maxProposedPlacements`.
    case tooManyPlacements
    /// `itemId` is missing or is not one of the catalog references sent to the model.
    case unknownItem
    /// `roomId` is given but is not one of the room references sent to the model.
    case unknownRoom
    /// `x`, `y` or `rotationDegrees` is missing, NaN or infinite.
    case invalidNumber
    /// A coordinate is absurdly far from the plan.
    case coordinateOutOfRange

    // MARK: Geometry

    /// (a) The footprint is not completely inside its room, or belongs to no room.
    case outsideRoom
    /// (a) The footprint cuts into a wall that is not part of its room's outline.
    case wallCollision
    /// (a) The footprint overlaps a fixed object of the scan (sink, stove, toilet, …).
    case fixedObjectCollision
    /// (a) Two footprints overlap.
    case itemOverlap
    /// (b) The footprint is inside a door's swing area.
    case doorSwingBlocked
    /// (b) The footprint blocks a doorway or an opening.
    case doorwayBlocked
    /// (c) The gap between two items is open but narrower than the walking width.
    case clearanceTooNarrow
    /// (c) A door or opening cannot be reached from the room's other entrances.
    case doorUnreachable
    /// (c) No walking path leads to the item.
    case itemUnreachable
    /// (d) A tall item stands in front of a window.
    case windowBlocked
    /// (e) A bed's long side or a sofa's front is not free.
    case accessBlocked

    /// The settings switch that turns this kind off; `nil` for boundary kinds, which
    /// are always reported.
    public var check: LayoutValidationCheck? {
        switch self {
        case .malformedProposal, .tooManyPlacements, .unknownItem, .unknownRoom, .invalidNumber,
             .coordinateOutOfRange:
            nil
        case .outsideRoom: .roomBounds
        case .wallCollision, .fixedObjectCollision: .walls
        case .itemOverlap: .overlaps
        case .doorSwingBlocked, .doorwayBlocked: .doors
        case .clearanceTooNarrow: .clearance
        case .doorUnreachable, .itemUnreachable: .reachability
        case .windowBlocked: .windows
        case .accessBlocked: .access
        }
    }

    /// `true` for the kinds found before any geometry is checked.
    public var isBoundary: Bool { check == nil }

    /// Short heading for the violation list.
    public var title: String {
        switch self {
        case .malformedProposal: "Unusable answer"
        case .tooManyPlacements: "Too many items"
        case .unknownItem: "Unknown item"
        case .unknownRoom: "Unknown room"
        case .invalidNumber: "Invalid number"
        case .coordinateOutOfRange: "Far outside the plan"
        case .outsideRoom: "Outside the room"
        case .wallCollision: "Inside a wall"
        case .fixedObjectCollision: "Overlaps a fixture"
        case .itemOverlap: "Overlapping furniture"
        case .doorSwingBlocked: "Blocks a door swing"
        case .doorwayBlocked: "Blocks a doorway"
        case .clearanceTooNarrow: "Gap too narrow"
        case .doorUnreachable: "Door cannot be reached"
        case .itemUnreachable: "Item cannot be reached"
        case .windowBlocked: "Blocks a window"
        case .accessBlocked: "Access side blocked"
        }
    }

    /// Position in the report order (the declaration order).
    public var sortIndex: Int {
        Self.allCases.firstIndex(of: self) ?? Self.allCases.count
    }
}

/// One problem found in a layout.
///
/// `message` is sent back to the model: English, precise, with the model's own
/// references and plan coordinates, and it says how to fix the problem. `userDescription`
/// is shown in the app: short, with item and room names, no references.
/// Both are built from app data only; names that come from the user or the model are
/// sanitised before they are put into either text.
public struct LayoutViolation: Identifiable, Equatable, Sendable {
    public var kind: LayoutViolationKind
    /// The placements involved, in the order the check names them (one or two).
    public var placementIDs: [UUID]
    /// The catalog items of `placementIDs`, same order.
    public var itemIDs: [UUID]
    public var roomID: UUID?
    /// The wall, door, window, opening or fixed object involved.
    public var featureID: UUID?
    /// Zero-based index into the model's `placements` array; set for boundary kinds
    /// that concern one entry.
    public var proposalIndex: Int?
    public var message: String
    public var userDescription: String
    /// Outline of the problem area in plan metres, for highlighting in the 2D preview;
    /// empty when there is nothing useful to draw.
    public var region: [PlanPoint]

    public init(
        kind: LayoutViolationKind,
        placementIDs: [UUID] = [],
        itemIDs: [UUID] = [],
        roomID: UUID? = nil,
        featureID: UUID? = nil,
        proposalIndex: Int? = nil,
        message: String,
        userDescription: String,
        region: [PlanPoint] = []
    ) {
        self.kind = kind
        self.placementIDs = placementIDs
        self.itemIDs = itemIDs
        self.roomID = roomID
        self.featureID = featureID
        self.proposalIndex = proposalIndex
        self.message = message
        self.userDescription = userDescription
        self.region = region
    }

    /// Built from the kind and the elements involved, so the same problem has the same
    /// id on every run. `LayoutValidationReport` keeps one violation per id.
    public var id: String {
        let placements = placementIDs.map(\.uuidString).joined(separator: "+")
        let feature = featureID?.uuidString ?? "-"
        let room = roomID?.uuidString ?? "-"
        let index = proposalIndex.map { String($0) } ?? "-"
        return [kind.rawValue, placements, feature, room, index].joined(separator: "|")
    }
}

/// The result of validating a layout: every violation, in a fixed order.
///
/// Order: by kind (`LayoutViolationKind.sortIndex`), then by the proposal index, then by
/// the position of the first and the second placement in `placementOrder`, then by id.
/// The same input therefore always gives the same report, which keeps the feedback sent
/// to the model and the list shown to the user stable.
public struct LayoutValidationReport: Equatable, Sendable {
    public let violations: [LayoutViolation]

    /// - Parameter placementOrder: the layout's placement ids in their order; placements
    ///   not listed sort after the listed ones.
    public init(violations: [LayoutViolation] = [], placementOrder: [UUID] = []) {
        self.violations = Self.ordered(violations, placementOrder: placementOrder)
    }

    /// A report without violations.
    public static let valid = LayoutValidationReport()

    public var isValid: Bool { violations.isEmpty }

    public var count: Int { violations.count }

    /// Every placement named by at least one violation.
    public var violatingPlacementIDs: Set<UUID> {
        var ids = Set<UUID>()
        for violation in violations {
            ids.formUnion(violation.placementIDs)
        }
        return ids
    }

    public func violations(forPlacement id: UUID) -> [LayoutViolation] {
        violations.filter { $0.placementIDs.contains(id) }
    }

    public func violations(of kind: LayoutViolationKind) -> [LayoutViolation] {
        violations.filter { $0.kind == kind }
    }

    /// Both reports in one, ordered again.
    public func merging(_ other: LayoutValidationReport, placementOrder: [UUID] = []) -> LayoutValidationReport {
        LayoutValidationReport(violations: violations + other.violations, placementOrder: placementOrder)
    }

    // MARK: Ordering

    /// Kind, proposal index, rank of the first placement, rank of the second, id.
    private typealias SortKey = (Int, Int, Int, Int, String)

    static func ordered(_ violations: [LayoutViolation], placementOrder: [UUID]) -> [LayoutViolation] {
        var ranks: [UUID: Int] = [:]
        for (rank, id) in placementOrder.enumerated() where ranks[id] == nil {
            ranks[id] = rank
        }
        var seen = Set<String>()
        var unique: [LayoutViolation] = []
        for violation in violations {
            let isNew = seen.insert(violation.id).inserted
            if isNew {
                unique.append(violation)
            }
        }
        return unique.sorted { lhs, rhs in
            let left: SortKey = sortKey(for: lhs, ranks: ranks)
            let right: SortKey = sortKey(for: rhs, ranks: ranks)
            return left < right
        }
    }

    private static func sortKey(for violation: LayoutViolation, ranks: [UUID: Int]) -> SortKey {
        let unranked = Int.max
        let first: Int = violation.placementIDs.first.flatMap { ranks[$0] } ?? unranked
        let second: Int = violation.placementIDs.dropFirst().first.flatMap { ranks[$0] } ?? unranked
        let index: Int = violation.proposalIndex ?? unranked
        return (violation.kind.sortIndex, index, first, second, violation.id)
    }
}
