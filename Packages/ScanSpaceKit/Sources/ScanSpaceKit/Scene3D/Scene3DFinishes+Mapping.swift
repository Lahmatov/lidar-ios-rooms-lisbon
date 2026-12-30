import Foundation

extension Scene3DFinishes {
    /// Size of the boards drawn for plank flooring, in metres. For display only: the
    /// product stores the area per pack, not the size of a board.
    public static let plankDisplayWidth: Double = 0.19
    public static let plankDisplayLength: Double = 1.2

    /// How matt each kind looks (0 is a mirror, 1 fully matt). For display only.
    static let paintRoughness: Double = 0.9
    static let wallpaperRoughness: Double = 0.9
    static let tileRoughness: Double = 0.4
    static let plankRoughness: Double = 0.6

    /// The looks of the 3D scene for the chosen finishes. Skirting and the edges of rooms
    /// without walls have no node in the scene and are left out.
    ///
    /// A wall side has one material in the scene. A side that runs past several rooms shows
    /// the finish of the room beside its longest part (`PlanSurfaceReport.mainRoomBySide`),
    /// also when that room has none; the estimate uses the finish of each room.
    ///
    /// - Parameters:
    ///   - document: the finishes; entries for rooms or faces that are not in `report`
    ///     are ignored.
    ///   - report: `SurfaceAreaEngine.measure` of the plan shown in the scene. It says
    ///     which wall face looks into which room and how high each room is.
    public static func make(document: FinishesDocument, report: PlanSurfaceReport) -> Scene3DFinishes {
        var result = Scene3DFinishes()
        let mainRooms = report.mainRoomBySide
        for room in report.rooms {
            guard let roomID = room.roomID, let finishes = document.room(id: roomID) else { continue }
            for face in room.faces {
                guard case .wall(let wallID, let side) = face.face, mainRooms[face.face] == roomID,
                      let look = surfaceLook(for: finishes.effectiveWallFinish(for: face.face))
                else { continue }
                result.wallFaces[Scene3DWallFaceKey(wallID: wallID, side: side)] = look
            }
            if let look = surfaceLook(for: finishes.floor) {
                result.floors[roomID] = look
            }
            if let look = surfaceLook(for: finishes.ceiling) {
                let height = room.ceilingHeight ?? document.assumedWallHeight
                result.ceilings[roomID] = Scene3DCeiling(height: height, look: look)
            }
        }
        return result
    }

    /// `nil` when nothing is chosen, for a deliberate "no finish" and for skirting.
    private static func surfaceLook(for finish: FinishSpec?) -> Scene3DSurfaceLook? {
        guard let finish else { return nil }
        switch finish.product {
        case .noFinish, .skirting:
            return nil
        case .paint:
            return Scene3DSurfaceLook(color: finish.color, pattern: .plain, roughness: paintRoughness)
        case .wallpaper:
            return Scene3DSurfaceLook(color: finish.color, pattern: .plain, roughness: wallpaperRoughness)
        case .tile(let parameters):
            return Scene3DSurfaceLook(color: finish.color, pattern: tilePattern(for: parameters), roughness: tileRoughness)
        case .plank(let parameters):
            // Herringbone is drawn as straight boards: a simplification of the preview,
            // the estimate uses the real pattern.
            let pattern = Scene3DSurfacePattern.planks(
                width: plankDisplayWidth, length: plankDisplayLength, isDiagonal: parameters.pattern == .diagonal
            )
            return Scene3DSurfaceLook(color: finish.color, pattern: pattern, roughness: plankRoughness)
        }
    }

    /// Herringbone is drawn as a brick bond (a simplification of the preview).
    private static func tilePattern(for tile: TileParameters) -> Scene3DSurfacePattern {
        .tiles(
            width: tile.pieceWidth,
            length: tile.pieceLength,
            isStaggered: tile.pattern == .brick || tile.pattern == .herringbone,
            isDiagonal: tile.pattern == .diagonal
        )
    }
}
