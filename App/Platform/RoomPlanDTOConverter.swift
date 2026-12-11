// RoomPlan only works on a device with LiDAR, and the Simulator SDK cannot run it, so
// the whole file only compiles for a real device (like `LiveRoomCaptureController`).
#if canImport(RoomPlan) && !targetEnvironment(simulator)
import Foundation
import RoomPlan
import simd
import ScanSpaceKit

/// Copies RoomPlan's results into the plain DTOs of ScanSpaceKit, so the mapping to
/// `FloorPlan` (`FloorPlanMapper`) stays pure and unit-tested. Values are copied as
/// RoomPlan reports them (metres, +Y up, world transforms of the AR session).
///
/// Ids are RoomPlan's `identifier`s, so they stay stable across exports of the same
/// structure. Everything `FloorPlanMapper` needs is passed through: door open state,
/// `parentIdentifier`, `polygonCorners` and floors. Object attributes and confidence
/// are not copied: nothing in ScanSpaceKit reads them yet.
///
/// Called from `BlockingWork` (off the main actor) during the export, and for summaries
/// from the session delegate; it only reads its arguments.
enum RoomPlanDTOConverter {
    /// `false` keeps surfaces and objects that RoomPlan reports with `.low` confidence.
    /// NOTE: Kept on purpose. A low-confidence wall is usually still a real wall (e.g.
    /// behind glass or in poor light), and dropping it would open the room outline.
    /// Try `true` on a device only if phantom surfaces turn out to be common.
    static let skipsLowConfidence = false

    /// - Parameter rooms: the rooms of a merged `CapturedStructure` (or single rooms),
    ///   which share one coordinate system.
    ///
    /// NOTE: Verify on a device how a wall or door shared by two adjacent rooms appears
    /// in `CapturedStructure.rooms`. If it is listed in both rooms with the same
    /// identifier, only the first copy is kept (ids must be unique in a `FloorPlan`).
    static func structureDTO(from rooms: [CapturedRoom]) -> CapturedStructureDTO {
        CapturedStructureDTO(
            rooms: rooms.map(roomDTO(of:)),
            surfaces: uniqueByID(rooms.flatMap(surfaceDTOs(of:)), id: \.id),
            objects: uniqueByID(rooms.flatMap(objectDTOs(of:)), id: \.id)
        )
    }

    /// What one processed room contains, for the "room captured" prompt.
    static func summary(of room: CapturedRoom) -> RoomCaptureSummary {
        RoomCaptureSummary(
            wallCount: room.walls.count,
            doorCount: room.doors.count,
            windowCount: room.windows.count,
            openingCount: room.openings.count,
            objectCount: room.objects.count
        )
    }

    // MARK: Rooms

    private static func roomDTO(of room: CapturedRoom) -> CapturedRoomDTO {
        CapturedRoomDTO(id: room.identifier, name: suggestedName(of: room))
    }

    /// The first section label RoomPlan recognised (e.g. "Kitchen"); `nil` lets the
    /// mapper number the rooms.
    ///
    /// NOTE: `CapturedRoom.sections` and `Section.label` are iOS 17+. The label is read
    /// through `String(describing:)` so this compiles whatever the exact label type is;
    /// verify on a device that it prints the case names below (e.g. "livingRoom").
    private static func suggestedName(of room: CapturedRoom) -> String? {
        room.sections.lazy
            .compactMap { sectionNames[String(describing: $0.label)] }
            .first
    }

    private static let sectionNames: [String: String] = [
        "livingRoom": "Living room",
        "bedroom": "Bedroom",
        "bathroom": "Bathroom",
        "kitchen": "Kitchen",
        "diningRoom": "Dining room",
        "dining": "Dining room",
    ]

    // MARK: Surfaces

    private static func surfaceDTOs(of room: CapturedRoom) -> [CapturedSurfaceDTO] {
        // NOTE: `floors` is iOS 17+ (deployment target is 18).
        let groups: [[CapturedRoom.Surface]] = [room.walls, room.doors, room.windows, room.openings, room.floors]
        return groups.joined().compactMap { surfaceDTO(of: $0, roomID: room.identifier) }
    }

    private static func surfaceDTO(of surface: CapturedRoom.Surface, roomID: UUID) -> CapturedSurfaceDTO? {
        guard !shouldSkip(surface.confidence), let category = category(of: surface) else { return nil }
        return CapturedSurfaceDTO(
            id: surface.identifier,
            category: category,
            dimensions: surface.dimensions,
            transform: surface.transform,
            // NOTE: `parentIdentifier` and `polygonCorners` are iOS 17+.
            parentID: surface.parentIdentifier,
            roomID: roomID,
            polygonCorners: surface.polygonCorners
        )
    }

    private static func category(of surface: CapturedRoom.Surface) -> CapturedSurfaceDTO.Category? {
        switch surface.category {
        case .wall: .wall
        case .opening: .opening
        case .window: .window
        case .door(let isOpen): .door(isOpen: isOpen)
        case .floor: .floor
        // A surface kind from a newer RoomPlan is skipped rather than guessed.
        @unknown default: nil
        }
    }

    // MARK: Objects

    private static func objectDTOs(of room: CapturedRoom) -> [CapturedObjectDTO] {
        room.objects.filter { !shouldSkip($0.confidence) }.map { object in
            CapturedObjectDTO(
                id: object.identifier,
                category: category(of: object.category),
                dimensions: object.dimensions,
                transform: object.transform,
                roomID: room.identifier
            )
        }
    }

    private static func category(of category: CapturedRoom.Object.Category) -> String {
        switch category {
        case .storage: PlanObjectCategory.storage
        case .refrigerator: PlanObjectCategory.refrigerator
        case .stove: PlanObjectCategory.stove
        case .bed: PlanObjectCategory.bed
        case .sink: PlanObjectCategory.sink
        case .washerDryer: PlanObjectCategory.washerDryer
        case .toilet: PlanObjectCategory.toilet
        case .bathtub: PlanObjectCategory.bathtub
        case .oven: PlanObjectCategory.oven
        case .dishwasher: PlanObjectCategory.dishwasher
        case .table: PlanObjectCategory.table
        case .sofa: PlanObjectCategory.sofa
        case .chair: PlanObjectCategory.chair
        case .fireplace: PlanObjectCategory.fireplace
        case .television: PlanObjectCategory.television
        case .stairs: PlanObjectCategory.stairs
        @unknown default: PlanObjectCategory.unknown
        }
    }

    // MARK: Helpers

    /// `true` when `skipsLowConfidence` is on and RoomPlan is unsure about the item.
    ///
    /// NOTE: `confidence` (`CapturedRoom.Confidence`: high / medium / low) is iOS 16+. It
    /// is read through `String(describing:)`, like the section labels, so this compiles
    /// whatever the exact type is; verify on a device that it prints "low".
    private static func shouldSkip<Confidence>(_ confidence: Confidence) -> Bool {
        guard skipsLowConfidence else { return false }
        return String(describing: confidence) == "low"
    }

    /// Keeps the first element for each id, in order.
    private static func uniqueByID<Element>(_ elements: [Element], id: (Element) -> UUID) -> [Element] {
        var seen = Set<UUID>()
        return elements.filter { seen.insert(id($0)).inserted }
    }
}
#endif
