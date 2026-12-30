import Foundation
import Observation

// Shared types of the Phase 6 layout editor. The editor keeps two kinds of state apart:
//
// - the **committed layout** (`LayoutEditorViewModel.layout`), which changes once per
//   finished edit and drives the lists, the price total, saving and undo;
// - the **live interaction** (`LayoutInteractionState`), which changes on every drag or
//   rotation tick and is read only by the views that draw the moving item.
//
// A drag therefore never rebuilds the form, the static 2D plan or the 3D scene.

/// Where the item being dragged or rotated is right now. Not part of the layout until
/// the gesture ends.
public struct LivePlacementPose: Equatable, Sendable {
    public var placementID: UUID
    public var position: PlanPoint
    public var rotationDegrees: Double

    public init(placementID: UUID, position: PlanPoint, rotationDegrees: Double) {
        self.placementID = placementID
        self.position = position
        self.rotationDegrees = rotationDegrees
    }

    public var rotationRadians: Double { rotationDegrees * .pi / 180 }

    /// `placement` at this pose; unchanged when it is another placement.
    public func applied(to placement: FurniturePlacement) -> FurniturePlacement {
        guard placement.id == placementID else { return placement }
        var moved = placement
        moved.position = position
        moved.rotationDegrees = rotationDegrees
        return moved
    }
}

/// A line shown while an item snaps, in plan metres.
public struct SnapGuide: Hashable, Sendable {
    public enum Kind: String, Sendable {
        /// The item's edge lies flush against a wall (or a room outline edge).
        case wall
        /// An edge is in line with an edge of another item.
        case itemEdge
        /// The centre is in line with the centre of another item.
        case itemCenter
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

/// The free distance from one side of the moving item to the nearest wall, in plan
/// metres. Drawn as a thin line with the distance in the Settings unit.
public struct PlanDimensionLabel: Hashable, Sendable {
    /// On the item's edge.
    public var start: PlanPoint
    /// On the wall.
    public var end: PlanPoint
    public var distanceMeters: Double

    public init(start: PlanPoint, end: PlanPoint, distanceMeters: Double) {
        self.start = start
        self.end = end
        self.distanceMeters = distanceMeters
    }
}

/// What the editor shows around the moving item during one gesture tick.
public struct LayoutDragFeedback: Equatable, Sendable {
    public var guides: [SnapGuide]
    public var dimensions: [PlanDimensionLabel]
    /// Placements that overlap right now: the moving item when it sticks out of its room
    /// or through a wall, and every item it overlaps (then both ids are in the set).
    public var collidingPlacementIDs: Set<UUID>

    public init(
        guides: [SnapGuide] = [],
        dimensions: [PlanDimensionLabel] = [],
        collidingPlacementIDs: Set<UUID> = []
    ) {
        self.guides = guides
        self.dimensions = dimensions
        self.collidingPlacementIDs = collidingPlacementIDs
    }

    /// Nothing to draw.
    public static let empty = LayoutDragFeedback()
}

/// The editor's snapping switches. Rotation snapping stays `RotationSnap`.
public struct LayoutSnapSettings: Equatable, Codable, Sendable {
    public static let thresholdRangeMeters: ClosedRange<Double> = 0.01...0.5

    /// Edges snap flush to walls and room outlines.
    public var snapsToWalls: Bool
    /// Edges and centres snap in line with other items.
    public var snapsToItems: Bool
    /// How close (metres) an edge must be before it snaps.
    public var thresholdMeters: Double
    /// Show the distances to the nearest walls while dragging.
    public var showsDimensions: Bool

    public init(
        snapsToWalls: Bool = true,
        snapsToItems: Bool = true,
        thresholdMeters: Double = 0.1,
        showsDimensions: Bool = true
    ) {
        self.snapsToWalls = snapsToWalls
        self.snapsToItems = snapsToItems
        self.thresholdMeters = thresholdMeters
        self.showsDimensions = showsDimensions
    }

    public static let `default` = LayoutSnapSettings()
    /// No snapping and no dimension labels (free movement).
    public static let off = LayoutSnapSettings(snapsToWalls: false, snapsToItems: false, showsDimensions: false)

    public var isSnappingEnabled: Bool { snapsToWalls || snapsToItems }

    /// A copy with the threshold inside `thresholdRangeMeters` (the default for a
    /// non-finite value).
    public func normalized() -> LayoutSnapSettings {
        var copy = self
        let range = Self.thresholdRangeMeters
        if thresholdMeters.isFinite {
            copy.thresholdMeters = Swift.min(Swift.max(thresholdMeters, range.lowerBound), range.upperBound)
        } else {
            copy.thresholdMeters = LayoutSnapSettings.default.thresholdMeters
        }
        return copy
    }
}

/// The per-gesture state of the layout editor: the pose of the item under the finger and
/// what to draw around it. A separate observable object, so a drag tick invalidates only
/// the views that read it (the 2D overlay of the moving item and the 3D view), not the
/// screen that shows the layout's lists.
///
/// Written by `LayoutEditorViewModel`; views only read it.
@MainActor
@Observable
public final class LayoutInteractionState {
    /// `nil` when no drag or rotation gesture is running.
    public private(set) var livePose: LivePlacementPose?
    public private(set) var feedback = LayoutDragFeedback.empty
    /// The placement being dragged or rotated; `nil` between gestures. Changes only when a
    /// gesture starts or ends (never on a tick), so a view that must know *which* item
    /// moves, but not where it is, reads this instead of `livePose` and is not
    /// re-evaluated on every tick (Phase 7.1: the static 2D layer).
    public private(set) var activePlacementID: UUID?

    public init() {}

    /// `true` while a drag or rotation gesture is running.
    public var isActive: Bool { livePose != nil }

    /// Sets the pose and feedback of the running gesture. Equal values are not written
    /// again, so observers are not woken for nothing.
    public func update(pose: LivePlacementPose, feedback: LayoutDragFeedback = .empty) {
        if activePlacementID != pose.placementID { activePlacementID = pose.placementID }
        if livePose != pose { livePose = pose }
        if self.feedback != feedback { self.feedback = feedback }
    }

    /// Ends the gesture: no live pose, no guides.
    public func clear() {
        if activePlacementID != nil { activePlacementID = nil }
        if livePose != nil { livePose = nil }
        if feedback != LayoutDragFeedback.empty { feedback = LayoutDragFeedback.empty }
    }
}
