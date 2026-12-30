import Foundation

/// One row of the editor's surface list.
public struct FinishSurfaceRow: Identifiable, Equatable, Sendable {
    public var surface: RoomSurface
    public var title: String
    /// A wall face's length and whether it has its own finish.
    public var detail: String?
    /// The finish the surface is shown with.
    public var finishText: String
    /// `nil` when no finish is applied.
    public var color: FurnitureColor?
    public var isOverride: Bool

    public var id: RoomSurface { surface }
}

/// Builds the surface list of a room: all walls, each wall face, floor, ceiling, skirting.
public enum FinishSurfaceRows {
    public static func rows(
        room: RoomSurfaceMeasurement,
        finishes: RoomFinishes,
        locale: Locale = .current
    ) -> [FinishSurfaceRow] {
        var result = [row(.wallDefault, title: "All walls", finish: finishes.wallDefault)]
        for (index, face) in room.faces.enumerated() {
            let isOverride = finishes.finish(for: .wallFace(face.face)) != nil
            let length = FinishNumberFormat.quantity(face.length, unit: .meter, locale: locale)
            var wall = row(.wallFace(face.face), title: "Wall \(index + 1)", finish: finishes.effectiveWallFinish(for: face.face))
            wall.detail = "\(length) long, \(isOverride ? "own finish" : "same as all walls")"
            wall.isOverride = isOverride
            result.append(wall)
        }
        result.append(row(.floor, title: "Floor", finish: finishes.floor))
        result.append(row(.ceiling, title: "Ceiling", finish: finishes.ceiling))
        result.append(row(.skirting, title: "Skirting", finish: finishes.skirting))
        return result
    }

    /// "Not chosen", "None", "Paint" or "Paint: Matt white".
    public static func summary(of finish: FinishSpec?) -> String {
        guard let finish else { return "Not chosen" }
        let kind = finish.kind.displayName
        if finish.kind == .noFinish || finish.name == kind { return kind }
        return "\(kind): \(finish.name)"
    }

    private static func row(_ surface: RoomSurface, title: String, finish: FinishSpec?) -> FinishSurfaceRow {
        let isApplied = finish != nil && finish?.kind != .noFinish
        return FinishSurfaceRow(
            surface: surface,
            title: title,
            detail: nil,
            finishText: summary(of: finish),
            color: isApplied ? finish?.color : nil,
            isOverride: false
        )
    }
}
