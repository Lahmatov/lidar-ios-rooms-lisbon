import Foundation
import ScanSpaceKit

/// Texts of the Edit Plan mode that only the screens show. What the exports show too is
/// worded once in the package (`PlanEditText`).
enum PlanEditScreenText {
    static let editPlan = "Edit Plan"
    static let editingTitle = "Editing Plan"
    static let done = "Done"
    static let reset = "Reset"
    static let resetSpoken = "Reset to scan"
    static let valueRefused = "This value can't be used."
    static let nothingSelected = "Nothing is selected. Tap a wall, a door, a window or an opening on the plan."
    static let comparingHint = "This is the scanned plan. Choose Edited to go on editing."
    static let comparisonTitle = "Plan shown"
    static let noWallWorks = "No wall was demolished or added."
    static let movingEndTitle = "A new length moves this end"
    static let lockLength = "Lock length"
    static let lockHint = "A locked length stays the same until you unlock it."
    static let appliesToRoom = "Apply height and thickness to all walls of this room"
    static let nudgeTitle = "Move"
    static let addToWallTitle = "Add to this wall"
    static let addPartition = "Add Partition from Here"
    static let addPartitionHint = "Adds a wall from the middle of this wall straight across the room."

    static func title(of end: PlanWallEnd) -> String {
        switch end {
        case .start: "Start"
        case .end: "End"
        }
    }

    static func cornerTitle(_ end: PlanWallEnd) -> String {
        "\(title(of: end)) Corner"
    }

    static func title(of flip: DoorSwingFlip) -> String {
        switch flip {
        case .side: "Flip Side"
        case .hinge: "Flip Hinge"
        }
    }

    static func hint(of flip: DoorSwingFlip) -> String {
        switch flip {
        case .side: "The door opens to the other side of the wall."
        case .hinge: "The hinges move to the other end of the door."
        }
    }

    static func title(of kind: FloorPlan.WallFeature.Kind) -> String {
        switch kind {
        case .door: "Door"
        case .window: "Window"
        case .opening: "Opening"
        }
    }

    static func addSpoken(_ kind: FloorPlan.WallFeature.Kind) -> String {
        switch kind {
        case .door: "Add door to this wall"
        case .window: "Add window to this wall"
        case .opening: "Add opening to this wall"
        }
    }

    /// VoiceOver label of the 2D drawing, so the mode and the shown plan are clear.
    static func planLabel(scanName: String, isEditing: Bool, showsScan: Bool) -> String {
        if showsScan { return "Scanned 2D plan of \(scanName)" }
        return isEditing ? "2D plan of \(scanName), editing" : "2D plan of \(scanName)"
    }

    /// The hint under the plan: the active tool's, or why nothing can be edited now.
    static func hint(toolHint: String, showsScan: Bool) -> String {
        showsScan ? comparingHint : toolHint
    }

    static func modeStarted(toolHint: String) -> String {
        "Edit Plan is on. \(toolHint)"
    }

    /// e.g. "Moves the selection by 5.0 cm."
    static func nudgeHint(step: String) -> String {
        "Moves the selection by \(step)."
    }
}
