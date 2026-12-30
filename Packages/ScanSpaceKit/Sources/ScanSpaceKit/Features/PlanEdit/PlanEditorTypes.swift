import Foundation
import Observation

// Shared types of the plan editor (Phase 9, docs/adr/0006): what `PlanEditorViewModel`
// shows and what the SwiftUI views in `App/Features/PlanEdit` draw. Like the furniture
// editor, the plan editor keeps two kinds of state apart:
//
// - the **committed state** (`PlanEditorViewModel.state`), which changes once per
//   finished edit and drives saving, undo, the 3D view, the finishes and the layouts;
// - the **live preview** (`PlanEditInteractionState`), which changes on every drag tick
//   and is read only by the view that draws the moving walls.

/// The tools of the plan editor's tool bar.
public enum PlanEditTool: String, CaseIterable, Identifiable, Sendable {
    case select
    case addWall
    case addDoor
    case addWindow
    case addOpening
    case delete

    public var id: String { rawValue }

    /// The button's text.
    public var title: String {
        switch self {
        case .select: "Select"
        case .addWall: "Wall"
        case .addDoor: "Door"
        case .addWindow: "Window"
        case .addOpening: "Opening"
        case .delete: "Delete"
        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .select: "Select and move"
        case .addWall: "Add wall"
        case .addDoor: "Add door"
        case .addWindow: "Add window"
        case .addOpening: "Add opening"
        case .delete: "Delete"
        }
    }

    /// What to do with the tool, for the status line and the VoiceOver hint.
    public var hint: String {
        switch self {
        case .select: "Tap a wall, a corner, a door or a window to select it. Drag it to move it."
        case .addWall: "Tap where the wall starts, then where it ends."
        case .addDoor: "Tap a wall to add a door."
        case .addWindow: "Tap a wall to add a window."
        case .addOpening: "Tap a wall to add an opening."
        case .delete: "Tap a wall, a door, a window or an opening to delete it."
        }
    }

    /// The kind of feature the tool adds, for the three "add feature" tools.
    public var featureKind: FloorPlan.WallFeature.Kind? {
        switch self {
        case .addDoor: .door
        case .addWindow: .window
        case .addOpening: .opening
        case .select, .addWall, .delete: nil
        }
    }
}

/// What is selected in the plan editor.
public enum PlanEditSelection: Hashable, Sendable {
    case wall(UUID)
    /// The corner at one end of a wall (with everything joined there).
    case corner(wallID: UUID, end: PlanWallEnd)
    case feature(PlanFeatureRef)
}

/// Something in the plan that can be selected without touching the drawing: one entry
/// per wall, door, window and opening, for VoiceOver elements and hit testing.
public struct PlanEditElement: Identifiable, Equatable, Sendable {
    public var selection: PlanEditSelection
    /// Both ends in plan metres (for a corner both are the corner).
    public var start: PlanPoint
    public var end: PlanPoint
    /// e.g. "Wall 2 of Living room, 3.42 m, length locked".
    public var accessibilityLabel: String
    public var isLocked: Bool

    public init(
        selection: PlanEditSelection,
        start: PlanPoint,
        end: PlanPoint,
        accessibilityLabel: String,
        isLocked: Bool = false
    ) {
        self.selection = selection
        self.start = start
        self.end = end
        self.accessibilityLabel = accessibilityLabel
        self.isLocked = isLocked
    }

    public var id: PlanEditSelection { selection }

    public var midpoint: PlanPoint {
        PlanPoint(x: (start.x + end.x) / 2, z: (start.z + end.z) / 2)
    }
}

/// A length shown next to a wall or a feature while editing, in plan metres.
public struct PlanEditDimension: Hashable, Sendable {
    public var start: PlanPoint
    public var end: PlanPoint
    /// The text, in the Settings unit, e.g. "342.0 cm".
    public var text: String
    /// Drawn with the lock mark.
    public var isLocked: Bool

    public init(start: PlanPoint, end: PlanPoint, text: String, isLocked: Bool = false) {
        self.start = start
        self.end = end
        self.text = text
        self.isLocked = isLocked
    }
}

/// A line shown while something snaps, in plan metres.
public struct PlanEditGuide: Hashable, Sendable {
    public enum Kind: String, Sendable {
        /// The wall being drawn or turned is at a snapped angle.
        case angle
        /// The point snapped onto an existing corner.
        case corner
        /// The point snapped onto an existing wall or room outline, or in line with one.
        case wall
    }

    public var kind: Kind
    public var start: PlanPoint
    public var end: PlanPoint

    public init(kind: Kind, start: PlanPoint, end: PlanPoint) {
        self.kind = kind
        self.start = start
        self.end = end
    }
}

/// What the editor shows during one gesture tick: the plan as it would be if the gesture
/// ended now, and what to draw around it.
public struct PlanEditPreview: Equatable, Sendable {
    /// The plan if the gesture ended now. The committed plan when the move is refused.
    public var plan: FloorPlan
    /// What differs from the committed plan; only these are drawn by the live layer.
    public var changedWallIDs: Set<UUID>
    public var changedRoomIDs: Set<UUID>
    public var changedFeatureIDs: Set<UUID>
    public var dimensions: [PlanEditDimension]
    public var guides: [PlanEditGuide]
    /// The wall being drawn with the add-wall tool (start to the finger).
    public var draftWall: PlanEditGuide?
    /// Why the gesture cannot end here (a locked wall, an outline that would cross
    /// itself); `nil` when it can. Shown in the status line, not as an alert.
    public var refusal: String?

    public init(
        plan: FloorPlan,
        changedWallIDs: Set<UUID> = [],
        changedRoomIDs: Set<UUID> = [],
        changedFeatureIDs: Set<UUID> = [],
        dimensions: [PlanEditDimension] = [],
        guides: [PlanEditGuide] = [],
        draftWall: PlanEditGuide? = nil,
        refusal: String? = nil
    ) {
        self.plan = plan
        self.changedWallIDs = changedWallIDs
        self.changedRoomIDs = changedRoomIDs
        self.changedFeatureIDs = changedFeatureIDs
        self.dimensions = dimensions
        self.guides = guides
        self.draftWall = draftWall
        self.refusal = refusal
    }
}

/// The live part of the plan editor. Written by `PlanEditorViewModel` on every drag
/// tick; only the live layer of the 2D plan reads it, so a drag never re-evaluates the
/// tool bar, the property panel, the static plan or the 3D scene.
@MainActor
@Observable
public final class PlanEditInteractionState {
    /// `nil` while nothing is being dragged or drawn.
    public internal(set) var preview: PlanEditPreview?
    /// A drag is running. Changes only when a gesture starts or ends (never on a tick),
    /// so a view that must know *that* something moves, but not where it is, reads this
    /// instead of `preview` and is not re-evaluated on every tick.
    public internal(set) var isGestureActive = false

    public init() {}

    /// Starts a gesture with its first preview.
    func begin(_ preview: PlanEditPreview) {
        self.preview = preview
        if !isGestureActive { isGestureActive = true }
    }

    /// A gesture tick. An unchanged preview is not assigned, so nothing is redrawn.
    func update(_ preview: PlanEditPreview) {
        if self.preview != preview { self.preview = preview }
    }

    /// The gesture ended or was cancelled.
    func end() {
        if preview != nil { preview = nil }
        if isGestureActive { isGestureActive = false }
    }
}

/// A number field of the property panel.
public enum PlanEditField: String, CaseIterable, Sendable {
    case wallLength
    case wallHeight
    case wallThickness
    case featureWidth
    case featureHeight
    case featureSillHeight
    /// Distance from the wall's start to the nearer end of the feature.
    case featureOffset

    public var title: String {
        switch self {
        case .wallLength: "Length"
        case .wallHeight: "Height"
        case .wallThickness: "Thickness"
        case .featureWidth: "Width"
        case .featureHeight: "Height"
        case .featureSillHeight: "Sill height"
        case .featureOffset: "From wall start"
        }
    }
}

/// One number field of the property panel with its current text.
public struct PlanEditPropertyRow: Identifiable, Equatable, Sendable {
    public var field: PlanEditField
    /// The value in the Settings unit, formatted for the locale, without the unit:
    /// "342.0" or "342,0".
    public var text: String
    /// "cm" or "mm".
    public var unitSymbol: String
    /// e.g. "Length, 342.0 centimetres, locked".
    public var accessibilityLabel: String

    public init(field: PlanEditField, text: String, unitSymbol: String, accessibilityLabel: String) {
        self.field = field
        self.text = text
        self.unitSymbol = unitSymbol
        self.accessibilityLabel = accessibilityLabel
    }

    public var id: String { field.rawValue }
    public var title: String { field.title }
}

/// What the property panel shows for the selection.
public struct PlanEditProperties: Equatable, Sendable {
    /// e.g. "Wall 2 of Living room", "Door in Wall 2 of Living room".
    public var title: String
    public var rows: [PlanEditPropertyRow]
    /// The selection is a wall whose length can be locked.
    public var canLock: Bool
    public var isLocked: Bool
    /// The selection is a wall: a typed length moves this end (the other one stays).
    public var movingEnd: PlanWallEnd?
    /// The selection is a door.
    public var canFlipSwing: Bool
    /// The selection is a wall: features can be added to it without tapping the plan.
    public var canAddFeatures: Bool
    public var canDelete: Bool

    public init(
        title: String,
        rows: [PlanEditPropertyRow] = [],
        canLock: Bool = false,
        isLocked: Bool = false,
        movingEnd: PlanWallEnd? = nil,
        canFlipSwing: Bool = false,
        canAddFeatures: Bool = false,
        canDelete: Bool = true
    ) {
        self.title = title
        self.rows = rows
        self.canLock = canLock
        self.isLocked = isLocked
        self.movingEnd = movingEnd
        self.canFlipSwing = canFlipSwing
        self.canAddFeatures = canAddFeatures
        self.canDelete = canDelete
    }
}

/// A question the editor needs answered before it goes on.
public enum PlanEditConfirmation: Equatable, Identifiable, Sendable {
    /// Deleting a wall with a room on one side only.
    case deleteOuterWall(wallID: UUID, wallName: String)
    /// "Reset to scan": every edit and lock is discarded.
    case resetToScan
    /// The edit file cannot be read; set it aside and start again from the scan.
    case setAsideUnreadableEdit

    public var id: String {
        switch self {
        case .deleteOuterWall(let wallID, _): "deleteOuterWall-\(wallID.uuidString)"
        case .resetToScan: "resetToScan"
        case .setAsideUnreadableEdit: "setAsideUnreadableEdit"
        }
    }

    public var title: String {
        switch self {
        case .deleteOuterWall: "Delete outer wall?"
        case .resetToScan: "Reset to scan?"
        case .setAsideUnreadableEdit: "Set the damaged file aside?"
        }
    }

    public var message: String {
        switch self {
        case .deleteOuterWall(_, let wallName):
            "\(wallName) is an outer wall. The room stays as it is, without this wall. \(PlanEditText.safetyNote)"
        case .resetToScan:
            "All changes to the plan and all locked lengths are discarded. The scanned plan is shown again. Furniture and finishes stay."
        case .setAsideUnreadableEdit:
            "The file is kept in the room's folder as \(RoomScanLayout.planEditBackupFileName). Editing then starts again from the scanned plan."
        }
    }

    /// The text of the button that goes ahead.
    public var confirmTitle: String {
        switch self {
        case .deleteOuterWall: "Delete Wall"
        case .resetToScan: "Reset"
        case .setAsideUnreadableEdit: "Set Aside"
        }
    }
}

/// How many placed furniture items no longer fit after the plan changed, taken from the
/// layout validator's report. The plan editor never moves furniture; it only says this.
public struct PlanEditFurnitureImpact: Equatable, Sendable {
    /// Items that now overlap a wall.
    public var collidingCount: Int
    /// Items that are no longer completely inside a room.
    public var outsideCount: Int

    public init(collidingCount: Int = 0, outsideCount: Int = 0) {
        self.collidingCount = collidingCount
        self.outsideCount = outsideCount
    }

    public static let none = PlanEditFurnitureImpact()

    /// Counts the placements with a wall collision and those outside their room. An item
    /// with both problems is counted as colliding only.
    public static func make(from report: LayoutValidationReport?) -> PlanEditFurnitureImpact {
        guard let report else { return .none }
        var colliding = Set<UUID>()
        var outside = Set<UUID>()
        for violation in report.violations {
            switch violation.kind {
            case .wallCollision:
                colliding.formUnion(violation.placementIDs)
            case .outsideRoom:
                outside.formUnion(violation.placementIDs)
            default:
                break
            }
        }
        outside.subtract(colliding)
        return PlanEditFurnitureImpact(collidingCount: colliding.count, outsideCount: outside.count)
    }

    public var isEmpty: Bool { collidingCount == 0 && outsideCount == 0 }

    /// e.g. "2 furniture items now overlap a wall. 1 furniture item is now outside a room."; `nil` when
    /// every item still fits.
    public var text: String? {
        guard !isEmpty else { return nil }
        var sentences: [String] = []
        if collidingCount > 0 {
            let noun = collidingCount == 1 ? "furniture item now overlaps" : "furniture items now overlap"
            sentences.append("\(collidingCount) \(noun) a wall.")
        }
        if outsideCount > 0 {
            let noun = outsideCount == 1 ? "furniture item is" : "furniture items are"
            sentences.append("\(outsideCount) \(noun) now outside a room.")
        }
        return sentences.joined(separator: " ")
    }
}
