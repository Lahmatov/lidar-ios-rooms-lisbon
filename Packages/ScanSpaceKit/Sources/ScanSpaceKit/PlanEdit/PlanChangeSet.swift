import Foundation

/// What differs between the scanned plan and the edited plan, for the before/after
/// switch in the 2D view, the marks on the PDF plan sheet and the list of wall works.
///
/// The rule (docs/adr/0006): a wall is the same wall as long as it keeps its id.
/// - A scanned wall that is no longer in the edited plan is **demolished**.
/// - A wall of the edited plan that the scan does not have is **new**.
/// - A wall in both plans that was moved, turned or resized was **corrected**: the scan
///   was wrong, nothing is built. To plan moving a wall, delete it and add a new one.
public struct PlanChangeSet: Equatable, Sendable {
    /// Scanned walls that are gone, in the scan's order, as they were scanned.
    public var demolishedWalls: [FloorPlan.Wall]
    /// Added walls, in the edited plan's order.
    public var newWalls: [FloorPlan.Wall]
    /// Walls in both plans whose line, height or thickness differs.
    public var correctedWallIDs: Set<UUID>
    /// Doors, windows and openings of the scan that are gone (also those of demolished
    /// walls), in the scan's order.
    public var removedFeatures: [FloorPlan.WallFeature]
    /// Added doors, windows and openings (also those in new walls).
    public var newFeatures: [FloorPlan.WallFeature]

    public init(
        demolishedWalls: [FloorPlan.Wall] = [],
        newWalls: [FloorPlan.Wall] = [],
        correctedWallIDs: Set<UUID> = [],
        removedFeatures: [FloorPlan.WallFeature] = [],
        newFeatures: [FloorPlan.WallFeature] = []
    ) {
        self.demolishedWalls = demolishedWalls
        self.newWalls = newWalls
        self.correctedWallIDs = correctedWallIDs
        self.removedFeatures = removedFeatures
        self.newFeatures = newFeatures
    }

    /// Nothing differs (also what an unedited room has).
    public static let none = PlanChangeSet()

    /// No wall was demolished or built. Corrections and changed doors do not count.
    public var hasNoWallWorks: Bool { demolishedWalls.isEmpty && newWalls.isEmpty }

    public var isEmpty: Bool {
        hasNoWallWorks && correctedWallIDs.isEmpty && removedFeatures.isEmpty && newFeatures.isEmpty
    }

    public var demolishedWallIDs: Set<UUID> { Set(demolishedWalls.map(\.id)) }
    public var newWallIDs: Set<UUID> { Set(newWalls.map(\.id)) }

    /// Compares the two plans by element id.
    public static func make(scanned: FloorPlan, edited: FloorPlan) -> PlanChangeSet {
        guard scanned != edited else { return .none }
        let editedWalls = Dictionary(edited.walls.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let scannedWallIDs = Set(scanned.walls.map(\.id))
        var corrected = Set<UUID>()
        var demolished: [FloorPlan.Wall] = []
        for wall in scanned.walls {
            guard let current = editedWalls[wall.id] else {
                demolished.append(wall)
                continue
            }
            let isSame = current.start == wall.start && current.end == wall.end
                && current.height == wall.height && current.thickness == wall.thickness
            if !isSame { corrected.insert(wall.id) }
        }
        let added = edited.walls.filter { !scannedWallIDs.contains($0.id) }

        let scannedFeatureIDs = Set(scanned.wallFeatures.map(\.id))
        let editedFeatureIDs = Set(edited.wallFeatures.map(\.id))
        return PlanChangeSet(
            demolishedWalls: demolished,
            newWalls: added,
            correctedWallIDs: corrected,
            removedFeatures: scanned.wallFeatures.filter { !editedFeatureIDs.contains($0.id) },
            newFeatures: edited.wallFeatures.filter { !scannedFeatureIDs.contains($0.id) }
        )
    }
}

/// Texts of plan editing that more than one screen or export shows, so they are worded
/// once.
public enum PlanEditText {
    /// Shown in the plan editor, next to the wall works in the estimate and on the PDF
    /// plan sheet of an edited plan.
    public static let safetyNote = "Before you remove or cut into a wall, ask a structural engineer or a qualified builder whether it is load-bearing, and check whether you need a permit. ScanSpace cannot tell."
    /// Explains what counts as wall works.
    public static let correctionNote = "A scanned wall you moved or resized counts as a correction of the scan, not as building work. To plan moving a wall, delete it and add a new one."
    public static let changedFromScan = "Changed from scan"
    public static let demolishedLabel = "Demolished"
    public static let newLabel = "New"
    public static let scannedPlanLabel = "Scanned"
    public static let editedPlanLabel = "Edited"
}
