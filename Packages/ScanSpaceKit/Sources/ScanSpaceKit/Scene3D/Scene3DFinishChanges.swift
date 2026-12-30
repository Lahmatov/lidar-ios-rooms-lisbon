import Foundation

/// What differs between two versions of the scene's finishes (Phase 8), so the scene
/// swaps materials only on the walls, floors and ceilings that changed.
public struct Scene3DFinishChanges: Equatable, Sendable {
    /// Walls with at least one side whose look was added, removed or changed.
    public var wallIDs: Set<UUID>
    /// Rooms whose floor look was added, removed or changed.
    public var floorRoomIDs: Set<UUID>
    /// Rooms that get a ceiling.
    public var addedCeilings: Set<UUID>
    /// Rooms that lose their ceiling.
    public var removedCeilings: Set<UUID>
    /// Rooms whose ceiling has another height or look.
    public var changedCeilings: Set<UUID>

    public init(from old: Scene3DFinishes, to new: Scene3DFinishes) {
        var wallIDs = Set<UUID>()
        for (key, look) in new.wallFaces where old.wallFaces[key] != look {
            wallIDs.insert(key.wallID)
        }
        for key in old.wallFaces.keys where new.wallFaces[key] == nil {
            wallIDs.insert(key.wallID)
        }
        self.wallIDs = wallIDs

        let floors = Scene3DLayerDiff(old: old.floors, new: new.floors)
        floorRoomIDs = floors.needsBuilding.union(floors.removed)

        let ceilings = Scene3DLayerDiff(old: old.ceilings, new: new.ceilings)
        addedCeilings = ceilings.added
        removedCeilings = ceilings.removed
        changedCeilings = ceilings.changed
    }

    public var hasCeilingChanges: Bool {
        !(addedCeilings.isEmpty && removedCeilings.isEmpty && changedCeilings.isEmpty)
    }

    /// Nothing to do.
    public var isEmpty: Bool { wallIDs.isEmpty && floorRoomIDs.isEmpty && !hasCeilingChanges }
}
