import Foundation
import simd

/// Every text of the AR try-on screen. Pure, so the wording and the counting are tested.
///
/// Distances measured in the room are always worded with "about" and rounded to a
/// centimetre: they come from two marks on a tracked floor.
public enum ARTryOnTexts {
    // MARK: Entry and frame

    public static let entryTitle = "Try in AR…"
    public static let entryAccessibilityLabel = "Try in AR"
    public static let entryHint = "See this layout in the real room"
    public static let screenTitle = "Try in AR"
    public static let modesTitle = "What to show"
    public static let starting = "Starting the camera…"

    public static let cameraDeniedMessage =
        "Seeing furniture in the room needs the camera. Open Settings and turn on Camera for ScanSpace, then open this again."
    public static let failedTitle = "The AR view stopped"

    // MARK: Coaching

    public static let findFloor = "Point the phone at the floor and move it slowly from side to side."
    public static let floorFound = "Floor found."
    /// Shown while interrupted; then `.limited(.relocalizing)` takes over.
    public static let interrupted =
        "The camera is paused. When it is back, point the phone at where you were before, so the room is found again."
    public static let noFloorAtCenter =
        "There is no floor in the middle of the screen. Aim the cross at the floor and try again."

    // MARK: Heat and occlusion

    public static let thermalNote = "The phone is warm, so some effects are off until it cools down."
    public static let occlusionTitle = "Hide furniture behind real objects"
    public static let occlusionNeedsLiDAR = "This needs a device with a LiDAR scanner."
    public static let occlusionOffHeat = "Off until the phone cools down."

    // MARK: Place an item

    public static let chooseButton = "Choose item…"
    public static let chooseFromLayout = "In this layout"
    public static let chooseFromCatalog = "From the catalog…"
    /// VoiceOver hint of a row in the catalog picker opened from the try-on.
    public static let catalogPickHint = "Chooses it to place on the floor"
    public static let chooseItem = "Choose an item to put on the floor."
    public static let placeButton = "Place here"
    public static let placeAgainButton = "Place again"
    public static let itemNotPlaceable = "This item can't be shown. Check its size in the catalog."
    public static let unnamedItem = "Item"

    public static func placeText(itemName: String?, isPlacing: Bool) -> String {
        guard let itemName else { return chooseItem }
        if isPlacing {
            return "Aim the cross at the floor and tap Place here, or tap the floor, to put down \(itemName)."
        }
        return "\(itemName) is shown in its real size. Drag it with one finger, turn it with two, or use the buttons."
    }

    // MARK: Whole layout

    public static let emptyLayout =
        "The open layout has no furniture yet. Add some in the plan, or place a single item here."
    public static let alignButton = "Align the plan"
    public static let markAgainButton = "Mark again"
    public static let noUsableCorners =
        "This plan has no wall long enough to align it with the room. You can still place a single item."
    public static let wallDirectionTitle = "Use one corner and a wall"
    public static let wallDirectionHint = "For when a second corner is hidden behind furniture."
    public static let roomPickerTitle = "Room"
    public static let allRooms = "All rooms"
    public static let mismatchAdvice =
        "This does not fit well. Mark the corners again, exactly where the walls meet the floor."
    public static let heightAdvice =
        "The two marks are at different heights. Mark again, with both marks on the floor."

    public static func stepText(
        _ step: ARTryOnViewModel.AlignmentStep,
        usesWallDirection: Bool,
        unit: LengthUnit,
        locale: Locale = .current
    ) -> String {
        switch step {
        case .notStarted:
            return "To lay the plan over the room, mark two of its corners on the real floor."
        case .markFirst:
            return "Point the phone at corner 1, where the two walls meet the floor, then tap Mark corner 1."
        case .markSecond:
            guard usesWallDirection else {
                return "Now point at corner 2, where the two walls meet the floor, then tap Mark corner 2."
            }
            let distance = approximateLength(PlanAlignmentSolver.minimumBaselineMeters, unit: unit, locale: locale)
            return "Now point at the foot of the highlighted wall, at least \(distance) from corner 1, then tap Mark wall."
        case .aligned(let solution):
            let parts = [
                "The plan is aligned.",
                mismatchLine(solution, unit: unit, locale: locale),
                markAgainAdvice(solution),
            ]
            return parts.compactMap { $0 }.joined(separator: " ")
        case .failed(let failure):
            return "\(failure.message) Tap Mark again."
        }
    }

    /// The button that marks the current step; `nil` when nothing is being marked.
    public static func markButton(
        _ step: ARTryOnViewModel.AlignmentStep, usesWallDirection: Bool
    ) -> String? {
        switch step {
        case .markFirst: "Mark corner 1"
        case .markSecond: usesWallDirection ? "Mark wall" : "Mark corner 2"
        case .notStarted, .aligned, .failed: nil
        }
    }

    /// "About 342 cm measured, 350 cm in the plan."; `nil` without a second corner.
    public static func mismatchLine(
        _ solution: PlanAlignmentSolution, unit: LengthUnit, locale: Locale = .current
    ) -> String? {
        guard let measured = solution.measuredDistance, let planned = solution.planDistance else { return nil }
        let measuredText = approximateLength(measured, unit: unit, locale: locale)
        let plannedText = approximateLength(planned, unit: unit, locale: locale)
        return "About \(measuredText) measured, \(plannedText) in the plan."
    }

    /// Why the user should mark again; `nil` when the marks fit.
    public static func markAgainAdvice(_ solution: PlanAlignmentSolution) -> String? {
        guard solution.needsWarning else { return nil }
        let isUneven = solution.heightDifference > PlanAlignmentSolver.heightWarningMeters
        return isUneven ? heightAdvice : mismatchAdvice
    }

    /// `meters` rounded to a centimetre, without a decimal: "342 cm", "3420 mm".
    static func approximateLength(_ meters: Double, unit: LengthUnit, locale: Locale) -> String {
        let rounded = (meters * 100).rounded() / 100
        let number = unit.fromMeters(rounded).formatted(
            .number.precision(.fractionLength(0)).grouping(.never).locale(locale)
        )
        return "\(number) \(unit.symbol)"
    }

    // MARK: Small plan

    public static let miniPlanLabel = "Small plan of the room corners"

    /// "Corner 3 of Living room"; `index` counts from 0.
    public static func cornerLabel(index: Int, roomName: String?) -> String {
        guard let roomName else { return "Corner \(index + 1)" }
        return "Corner \(index + 1) of \(roomName)"
    }

    public static func cornerValue(isFirst: Bool, isSecond: Bool) -> String {
        if isFirst { return "Used as corner 1" }
        return isSecond ? "Used as corner 2" : ""
    }

    public static func cornerHint(_ slot: ARTryOnViewModel.CornerSlot) -> String {
        "Uses it as corner \(slot.rawValue)."
    }

    public static func changeCornerButton(_ slot: ARTryOnViewModel.CornerSlot) -> String {
        "Change corner \(slot.rawValue)"
    }

    // MARK: Items

    public static let selectionTitle = "Selected item"
    public static let noSelection = "None"
    public static let realSizeNote = "Real size"
    public static let lockedNote = "This item is locked in the layout."
    public static let adjustTitle = "Adjust the whole plan"

    /// "200.0 cm × 90.0 cm × 80.0 cm": width, depth, height of an `ARTryOnItem.size`.
    public static func sizeText(_ size: SIMD3<Double>, unit: LengthUnit, locale: Locale = .current) -> String {
        [size.x, size.z, size.y].map { unit.format(meters: $0, locale: locale) }.joined(separator: " × ")
    }

    public static func spokenSize(_ size: SIMD3<Double>, unit: LengthUnit, locale: Locale = .current) -> String {
        let width = unit.format(meters: size.x, locale: locale)
        let depth = unit.format(meters: size.z, locale: locale)
        let height = unit.format(meters: size.y, locale: locale)
        return "Width \(width), depth \(depth), height \(height)"
    }

    // MARK: Camera view for VoiceOver

    public static let cameraLabel = "Camera view"

    /// "Sofa selected, 2 of 5 items moved".
    public static func cameraValue(
        mode: ARTryOnMode, selectedName: String?, movedCount: Int, itemCount: Int
    ) -> String {
        guard itemCount > 0 else { return "No furniture shown" }
        let selection = selectedName.map { "\($0) selected" } ?? "Nothing selected"
        guard mode == .wholeLayout else { return selection }
        return "\(selection), \(movedCount) of \(itemCount) items moved"
    }

    // MARK: Applying

    public static let applyButton = "Apply to layout"
    public static let applyTitle = "Apply to layout?"
    public static let applyConfirm = "Move"
    public static let applyCancel = "Cancel"

    public static func applyQuestion(count: Int) -> String {
        "Move \(itemCount(count)) in the layout? You can undo this in the plan."
    }

    public static func applyResult(count: Int) -> String {
        count > 0 ? "Moved \(itemCount(count)) in the layout." : "Nothing was changed in the layout."
    }

    private static func itemCount(_ count: Int) -> String {
        count == 1 ? "1 item" : "\(count) items"
    }

    // MARK: Photo

    public static let photoButton = "Photo"
    public static let photoAccessibilityLabel = "Take a photo"
    public static let photoTitle = "Photo"
    public static let photoPreviewName = "Furniture in the room"
    public static let photoNote = "The photo is not saved. Share it to keep it."
    public static let photoUnreadable = "The photo can't be shown. Discard it and take another one."
    public static let sharePhotoButton = "Share photo"
    public static let discardPhotoButton = "Discard"
}
