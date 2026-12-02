import Foundation

/// Checks a `FloorPlan` for values the drawing and 3D code cannot sensibly show.
/// It only reports: it never throws and never changes the plan. Used by tests of the
/// sample apartment and the mapper, and available to the UI for a "check plan" hint.
public enum FloorPlanValidator {
    public struct Issue: Equatable, Sendable {
        /// The element the issue is about; `nil` for plan-wide issues.
        public var elementID: UUID?
        public var message: String

        public init(elementID: UUID?, message: String) {
            self.elementID = elementID
            self.message = message
        }
    }

    /// - Parameter tolerance: how far (in metres) a door, window or opening may be
    ///   from its wall's line, and how far its top may exceed the wall's height.
    /// - Returns: all issues found, empty for a sound plan.
    public static func issues(in plan: FloorPlan, tolerance: Double = 0.02) -> [Issue] {
        duplicateIDIssues(in: plan)
            + sizeIssues(in: plan)
            + roomIssues(in: plan)
            + referenceIssues(in: plan)
            + featurePlacementIssues(in: plan, tolerance: tolerance)
    }

    // MARK: Identity

    private static func duplicateIDIssues(in plan: FloorPlan) -> [Issue] {
        let ids: [UUID] = plan.rooms.map(\.id)
            + plan.walls.map(\.id)
            + plan.wallFeatures.map(\.id)
            + plan.objects.map(\.id)
        var seen = Set<UUID>()
        var issues: [Issue] = []
        for id in ids where !seen.insert(id).inserted {
            issues.append(Issue(elementID: id, message: "The id is used by more than one element."))
        }
        return issues
    }

    // MARK: Sizes

    private static func isPositive(_ value: Double) -> Bool {
        value.isFinite && value > 0
    }

    private static func isNonNegative(_ value: Double) -> Bool {
        value.isFinite && value >= 0
    }

    private static func sizeIssues(in plan: FloorPlan) -> [Issue] {
        var issues: [Issue] = []
        for wall in plan.walls {
            if !isPositive(wall.length) {
                issues.append(Issue(elementID: wall.id, message: "The wall has no valid length."))
            }
            if !isPositive(wall.height) {
                issues.append(Issue(elementID: wall.id, message: "The wall has no valid height."))
            }
            if !isPositive(wall.thickness) {
                issues.append(Issue(elementID: wall.id, message: "The wall has no valid thickness."))
            }
        }
        for feature in plan.wallFeatures {
            let name = feature.kind.rawValue
            if !isPositive(feature.length) {
                issues.append(Issue(elementID: feature.id, message: "The \(name) has no valid width."))
            }
            if !isPositive(feature.height) {
                issues.append(Issue(elementID: feature.id, message: "The \(name) has no valid height."))
            }
            if !isNonNegative(feature.sillHeight) {
                issues.append(Issue(elementID: feature.id, message: "The \(name) has an invalid sill height."))
            }
        }
        return issues + objectSizeIssues(in: plan)
    }

    private static func objectSizeIssues(in plan: FloorPlan) -> [Issue] {
        var issues: [Issue] = []
        for object in plan.objects {
            let sizes = [object.width, object.depth, object.height]
            if !sizes.allSatisfy(isPositive) {
                issues.append(Issue(elementID: object.id, message: "The object has an invalid size."))
            }
            if !isNonNegative(object.elevation) {
                issues.append(Issue(elementID: object.id, message: "The object has an invalid elevation."))
            }
        }
        return issues
    }

    // MARK: Rooms

    private static func roomIssues(in plan: FloorPlan) -> [Issue] {
        var issues: [Issue] = []
        for room in plan.rooms {
            if room.polygon.count < 3 {
                issues.append(Issue(elementID: room.id, message: "The room outline has fewer than three corners."))
            } else if !(room.area.isFinite && room.area > 1e-9) {
                issues.append(Issue(elementID: room.id, message: "The room outline has no area."))
            }
        }
        return issues
    }

    // MARK: References

    private static func referenceIssues(in plan: FloorPlan) -> [Issue] {
        var issues: [Issue] = []
        for wall in plan.walls {
            if let roomID = wall.roomID, plan.room(id: roomID) == nil {
                issues.append(Issue(elementID: wall.id, message: "The wall refers to a room that does not exist."))
            }
        }
        for object in plan.objects {
            if let roomID = object.roomID, plan.room(id: roomID) == nil {
                issues.append(Issue(elementID: object.id, message: "The object refers to a room that does not exist."))
            }
        }
        for feature in plan.wallFeatures {
            if let wallID = feature.wallID, plan.wall(id: wallID) == nil {
                issues.append(Issue(
                    elementID: feature.id,
                    message: "The \(feature.kind.rawValue) refers to a wall that does not exist."
                ))
            }
        }
        return issues
    }

    // MARK: Placement in walls

    private static func featurePlacementIssues(in plan: FloorPlan, tolerance: Double) -> [Issue] {
        var issues: [Issue] = []
        for feature in plan.wallFeatures {
            guard let wallID = feature.wallID, let wall = plan.wall(id: wallID) else { continue }
            let name = feature.kind.rawValue
            let endpoints = [feature.start, feature.end]
            let isOnWall = endpoints.allSatisfy {
                PlanGeometry.closestPoint(to: $0, onSegmentFrom: wall.start, to: wall.end).distance <= tolerance
            }
            if !isOnWall {
                issues.append(Issue(elementID: feature.id, message: "The \(name) is not on its wall."))
            }
            if feature.sillHeight + feature.height > wall.height + tolerance {
                issues.append(Issue(elementID: feature.id, message: "The \(name) is taller than its wall."))
            }
        }
        return issues
    }
}
