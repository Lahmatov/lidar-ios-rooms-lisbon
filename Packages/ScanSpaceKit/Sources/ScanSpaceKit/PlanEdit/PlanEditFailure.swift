import Foundation

/// A number the plan editor accepts, for range checks and messages.
public enum PlanEditQuantity: String, CaseIterable, Sendable {
    case wallLength
    case wallHeight
    case wallThickness
    case featureWidth
    case featureHeight
    case sillHeight
    /// A position in the plan (a corner, a wall end, an offset along a wall).
    case position

    /// For messages, e.g. "The wall height must be between …".
    public var displayName: String {
        switch self {
        case .wallLength: "wall length"
        case .wallHeight: "wall height"
        case .wallThickness: "wall thickness"
        case .featureWidth: "width"
        case .featureHeight: "height"
        case .sillHeight: "sill height"
        case .position: "position"
        }
    }

    /// The values the editor accepts, in metres.
    public var allowedRange: ClosedRange<Double> {
        switch self {
        case .wallLength: PlanEditLimits.wallLengthRange
        case .wallHeight: PlanEditLimits.wallHeightRange
        case .wallThickness: PlanEditLimits.wallThicknessRange
        case .featureWidth: PlanEditLimits.featureWidthRange
        case .featureHeight: PlanEditLimits.featureHeightRange
        case .sillHeight: PlanEditLimits.sillHeightRange
        case .position: -PlanEditLimits.maximumCoordinate...PlanEditLimits.maximumCoordinate
        }
    }
}

/// Limits and tolerances of plan editing, in metres.
public enum PlanEditLimits {
    /// A wall shorter than the lower bound counts as a zero-length wall.
    public static let wallLengthRange: ClosedRange<Double> = 0.05...100
    public static let wallHeightRange: ClosedRange<Double> = 0.3...10
    public static let wallThicknessRange: ClosedRange<Double> = 0.02...1
    public static let featureWidthRange: ClosedRange<Double> = 0.2...20
    public static let featureHeightRange: ClosedRange<Double> = 0.2...10
    public static let sillHeightRange: ClosedRange<Double> = 0...9.8
    /// No coordinate of an edited plan may be further from the origin.
    public static let maximumCoordinate: Double = 10_000
    /// A locked wall may differ from its locked length by at most this (half a millimetre:
    /// below what the editor shows, above floating-point noise).
    public static let lockTolerance: Double = 0.0005
    /// Wall ends and room corners at most this far apart are one corner; an end at most
    /// this far from another wall or a room outline is attached to it. The scan clean-up
    /// joins ends closer than 5 cm exactly, so 2 cm never joins what the scan kept apart.
    public static let joinTolerance: Double = 0.02
    /// A room of an edited plan needs at least this area in square metres.
    public static let minimumRoomArea: Double = 0.01
    /// Most locks in one edit file.
    public static let maxLocks = 2_000
}

/// Why an edit was refused. Every case has a message the UI can show as it is; cases
/// about a wall also carry its id, so the editor can point at it.
public enum PlanEditFailure: Error, Equatable, Sendable, LocalizedError {
    case wallNotFound
    case featureNotFound
    /// The value is NaN or infinite.
    case valueNotFinite(PlanEditQuantity)
    case valueOutOfRange(PlanEditQuantity)
    /// The edit would leave the wall without a usable length.
    case wallTooShort(wallID: UUID, wallName: String)
    /// The edit would change the length of a wall whose length is locked (or remove it).
    case lockedLength(wallID: UUID, wallName: String)
    /// The outline of the room would cross itself or lose its area.
    case roomOutlineInvalid(roomName: String)
    /// The door, window or opening does not fit into its wall (too wide, too tall, or
    /// beyond an end).
    case featureDoesNotFit(featureName: String, wallID: UUID, wallName: String)
    /// The door, window or opening would overlap another one in the same wall.
    case featuresOverlap(wallID: UUID, wallName: String)
    /// Deleting an outer wall needs the user's confirmation first.
    case outerWallNeedsConfirmation(wallID: UUID, wallName: String)
    /// The plan would have more elements than `FloorPlanCodec` reads.
    case tooManyElements
    /// The edit is understood but this situation is not supported; the text says why.
    case notSupported(String)
    /// The result failed `FloorPlanValidator`; the text is the validator's message.
    case invalidResult(String)

    public var errorDescription: String? {
        switch self {
        case .wallNotFound:
            return "This wall is no longer in the plan."
        case .featureNotFound:
            return "This door, window or opening is no longer in the plan."
        case .valueNotFinite(let quantity):
            return "The \(quantity.displayName) is not a number."
        case .valueOutOfRange(let quantity):
            return PlanEditFailure.rangeMessage(for: quantity)
        case .wallTooShort(_, let wallName):
            return "\(wallName) would become too short. Delete the wall instead."
        case .lockedLength(_, let wallName):
            return "\(wallName) has a locked length, and this change would alter it. Unlock \(wallName) first, or change something else."
        case .roomOutlineInvalid(let roomName):
            return "The outline of \(roomName) would cross itself or collapse."
        case .featureDoesNotFit(let featureName, _, let wallName):
            return "The \(featureName) would not fit into \(wallName)."
        case .featuresOverlap(_, let wallName):
            return "It would overlap another door, window or opening in \(wallName)."
        case .outerWallNeedsConfirmation(_, let wallName):
            return "\(wallName) is an outer wall. Confirm to delete it."
        case .tooManyElements:
            return "The plan has too many elements."
        case .notSupported(let reason):
            return reason
        case .invalidResult(let reason):
            return "This change would damage the plan. \(reason)"
        }
    }

    /// The message to show; the same text as `errorDescription`.
    public var message: String {
        errorDescription ?? "This change is not possible."
    }

    /// The wall the failure is about, when it is about one (the editor points at it).
    public var wallID: UUID? {
        switch self {
        case .wallTooShort(let id, _), .lockedLength(let id, _), .featuresOverlap(let id, _),
             .outerWallNeedsConfirmation(let id, _):
            return id
        case .featureDoesNotFit(_, let id, _):
            return id
        case .wallNotFound, .featureNotFound, .valueNotFinite, .valueOutOfRange, .roomOutlineInvalid,
             .tooManyElements, .notSupported, .invalidResult:
            return nil
        }
    }

    /// e.g. "The wall height must be between 0.3 m and 10 m."
    static func rangeMessage(for quantity: PlanEditQuantity) -> String {
        guard quantity != .position else { return "The position is too far from the plan." }
        let range = quantity.allowedRange
        // The messages are English, so the numbers are too (a fixed locale also keeps the
        // text the same on every device).
        let style = FloatingPointFormatStyle<Double>.number
            .precision(.fractionLength(0...2))
            .grouping(.never)
            .locale(Locale(identifier: "en_US_POSIX"))
        let lower = range.lowerBound.formatted(style)
        let upper = range.upperBound.formatted(style)
        return "The \(quantity.displayName) must be between \(lower) m and \(upper) m."
    }
}
