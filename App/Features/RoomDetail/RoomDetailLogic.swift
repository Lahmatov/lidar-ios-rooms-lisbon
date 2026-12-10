import Foundation
import ScanSpaceKit

// The small pure parts of the room detail screen (Phase 7): texts and the value models its
// rows are drawn from. Kept out of the views so a `body` only reads prepared values, and
// so they can be tested without a view.

/// Texts of the room detail screen.
enum RoomDetailText {
    /// The accessibility value of the 2D and 3D views: every room with its area.
    static func roomsDescription(_ rooms: [RoomDetailViewModel.RoomSummary]) -> String {
        guard !rooms.isEmpty else { return "No rooms" }
        return rooms.map { "\($0.name), \($0.areaText)" }.joined(separator: "; ")
    }

    /// The problems line: the first problem, prefixed with the count when there are more.
    static func problemsText(count: Int, first: String) -> String {
        count == 1 ? first : "\(count) problems. \(first)"
    }

    // MARK: Draft restore (Phase 7.1)

    static let restoreDraftTitle = "Restore unsaved AI proposal?"
    static let restoreDraftRestoreTitle = "Restore"
    static let restoreDraftDiscardTitle = "Discard"

    /// "ScanSpace kept a proposal with 12 items that was not saved." A negative count
    /// (a damaged file) reads as 0.
    static func restoreDraftMessage(itemCount: Int) -> String {
        "ScanSpace kept a proposal with \(itemCountText(itemCount)) that was not saved."
    }

    /// What VoiceOver hears after the user answered Restore.
    static func restoreDraftAnnouncement(restored: Bool, itemCount: Int) -> String {
        guard restored else { return "The proposal could not be restored." }
        return "AI proposal restored with \(itemCountText(itemCount)). Save it or discard it."
    }

    private static func itemCountText(_ count: Int) -> String {
        let shown = Swift.max(count, 0)
        return shown == 1 ? "1 item" : "\(shown) items"
    }

    /// The second line of a detected-furniture row: size and room.
    static func detectedSubtitle(sizeText: String, roomName: String?) -> String {
        [sizeText, roomName].compactMap { $0 }.joined(separator: " · ")
    }
}

/// The problems cell of the status bar, made from the last full validation.
struct RoomProblemsSummary: Equatable, Sendable {
    let text: String
    /// The item the first problem names; tapping the cell selects it.
    let placementID: UUID?

    /// `nil` before the first validation and when the layout has no problem.
    init?(report: LayoutValidationReport?) {
        guard let report, let first = report.violations.first else { return nil }
        text = RoomDetailText.problemsText(count: report.count, first: first.userDescription)
        placementID = first.placementIDs.first
    }

    var hint: String {
        placementID == nil ? "" : "Selects the item on the plan."
    }
}

/// One row of the "Placed furniture" list, with everything its view shows.
struct PlacedFurnitureRowModel: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    let detail: String
    let isMissing: Bool
    let isLocked: Bool
    let isSelected: Bool
    /// Already ends in ", locked" for a locked placement.
    let accessibilityLabel: String

    /// The editor's rows with lock and selection state; a repeated placement id (a
    /// hand-edited file) keeps only its first row, so `ForEach` ids stay unique.
    static func rows(
        from items: [LayoutEditorViewModel.PlacedItemRow],
        lockedIDs: Set<UUID>,
        selectedID: UUID?
    ) -> [PlacedFurnitureRowModel] {
        unique(items.map { item in
            PlacedFurnitureRowModel(
                id: item.id,
                name: item.name,
                detail: item.detail,
                isMissing: item.isMissing,
                isLocked: lockedIDs.contains(item.id),
                isSelected: item.id == selectedID,
                accessibilityLabel: item.accessibilityLabel
            )
        })
    }

    /// The first row of every id, in order.
    static func unique(_ rows: [PlacedFurnitureRowModel]) -> [PlacedFurnitureRowModel] {
        var seen = Set<UUID>()
        return rows.filter { seen.insert($0.id).inserted }
    }

    /// The ids of the locked placements of `layout`.
    static func lockedIDs(in layout: FurnitureLayout?) -> Set<UUID> {
        guard let layout else { return [] }
        var ids = Set<UUID>()
        for placement in layout.placements where placement.isLocked {
            ids.insert(placement.id)
        }
        return ids
    }
}

/// One row of the layout manager's list.
struct LayoutManagerRow: Identifiable, Equatable, Sendable {
    let name: String
    let isCurrent: Bool

    var id: String { name }

    /// One row per distinct name (exact match), in order; the open layout is marked as
    /// current, matched without regard to case like the files.
    static func rows(names: [String], currentName: String?) -> [LayoutManagerRow] {
        var seen = Set<String>()
        var rows: [LayoutManagerRow] = []
        for name in names where seen.insert(name).inserted {
            let isCurrent = currentName.map { $0.caseInsensitiveCompare(name) == .orderedSame } ?? false
            rows.append(LayoutManagerRow(name: name, isCurrent: isCurrent))
        }
        return rows
    }
}

/// Texts of the layout controls.
enum LayoutControlsText {
    /// What VoiceOver reads for a rotation snap button (the button shows `snap.title`).
    static func spokenTitle(of snap: RotationSnap) -> String {
        switch snap {
        case .off: "Free rotation"
        case .fine: "Snap to 15 degrees"
        case .rightAngle: "Snap to 90 degrees"
        }
    }
}
