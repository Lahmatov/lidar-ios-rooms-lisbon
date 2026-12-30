import Foundation

// The layered 3D scene of a plan (Phase 6, docs/adr/0002, decision 5).
//
// The scene has one root node per layer and, inside it, one node per plan element id.
// When the plan changes, the view diffs each layer by id (`Scene3DLayerDiff`) and
// rebuilds only the elements that changed, so the camera never jumps and Phase 7 can
// rebuild a single edited wall.

/// The root nodes of the 3D scene, in drawing order.
public enum Scene3DLayer: String, CaseIterable, Sendable {
    /// One node per `FloorPlan.Room.id`.
    case floors = "plan.floors"
    /// One parent node per `FloorPlan.Wall.id`, holding the wall's pieces.
    case walls = "plan.walls"
    /// Door leaves and window panes, one node per door or window id.
    case openings = "plan.openings"
    /// Scanned furniture and fixtures, one node per `FloorPlan.ExistingObject.id`.
    case objects = "plan.objects"
    /// Placed catalog items, one node per `FurniturePlacement.id`.
    case furniture = "layout.furniture"

    /// `SCNNode.name` of the layer's root.
    public var nodeName: String { rawValue }
}

/// A `PlanShell` grouped by layer and element id. Equal values draw the same, so an
/// unchanged entry keeps its node.
public struct Scene3DPlanLayers: Equatable, Sendable {
    /// By room id.
    public var floors: [UUID: PlanFloor]
    /// By wall id: every piece of the wall (it is cut around doors and windows, so moving
    /// a door changes its wall's entry too).
    public var walls: [UUID: [PlanSolid]]
    /// By door or window id (`.door` or `.window` solids).
    public var openings: [UUID: PlanSolid]
    /// By object id.
    public var objects: [UUID: PlanSolid]

    public init(
        floors: [UUID: PlanFloor] = [:],
        walls: [UUID: [PlanSolid]] = [:],
        openings: [UUID: PlanSolid] = [:],
        objects: [UUID: PlanSolid] = [:]
    ) {
        self.floors = floors
        self.walls = walls
        self.openings = openings
        self.objects = objects
    }

    /// Splits `shell` by layer. When ids repeat (a broken plan), the first floor, opening
    /// or object wins; wall pieces with the same id are kept together.
    public init(shell: PlanShell) {
        var floors: [UUID: PlanFloor] = [:]
        for floor in shell.floors where floors[floor.roomID] == nil {
            floors[floor.roomID] = floor
        }
        var walls: [UUID: [PlanSolid]] = [:]
        var openings: [UUID: PlanSolid] = [:]
        var objects: [UUID: PlanSolid] = [:]
        for solid in shell.solids {
            switch solid.kind {
            case .wall:
                walls[solid.elementID, default: []].append(solid)
            case .door, .window:
                if openings[solid.elementID] == nil { openings[solid.elementID] = solid }
            case .object:
                if objects[solid.elementID] == nil { objects[solid.elementID] = solid }
            }
        }
        self.init(floors: floors, walls: walls, openings: openings, objects: objects)
    }
}

/// What changed in one layer between two versions, by element id.
public struct Scene3DLayerDiff: Equatable, Sendable {
    public var added: Set<UUID>
    public var removed: Set<UUID>
    /// In both versions, with a different value.
    public var changed: Set<UUID>

    public init<Value: Equatable>(old: [UUID: Value], new: [UUID: Value]) {
        var added = Set<UUID>()
        var changed = Set<UUID>()
        for (id, value) in new {
            if let previous = old[id] {
                if previous != value { changed.insert(id) }
            } else {
                added.insert(id)
            }
        }
        self.added = added
        self.changed = changed
        self.removed = Set(old.keys).subtracting(new.keys)
    }

    /// Nothing to do.
    public var isEmpty: Bool { added.isEmpty && removed.isEmpty && changed.isEmpty }

    /// Ids whose node must be (re)built.
    public var needsBuilding: Set<UUID> { added.union(changed) }
}
