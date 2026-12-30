import Foundation

// The finishes of the 3D scene as data (Phase 8, docs/adr/0005).
//
// `Scene3DAppearance` keeps the standard look; a change of it rebuilds every plan
// element. `Scene3DFinishes` is separate on purpose: the scene applies it by swapping
// cached materials on the nodes it already has, so changing a finish never rebuilds
// geometry and never moves the camera.

/// A simple procedural pattern drawn on a surface. Sizes are in metres.
public enum Scene3DSurfacePattern: Hashable, Sendable {
    /// One colour.
    case plain
    /// Rectangular pieces with thin joints; `isStaggered` shifts every other row by half
    /// a piece (brick bond), `isDiagonal` turns the grid by 45 degrees.
    case tiles(width: Double, length: Double, isStaggered: Bool, isDiagonal: Bool)
    /// Long boards in staggered rows; `isDiagonal` turns them by 45 degrees.
    case planks(width: Double, length: Double, isDiagonal: Bool)
}

/// How one surface looks: a base colour, a pattern and how matt it is.
public struct Scene3DSurfaceLook: Hashable, Sendable {
    public var color: FurnitureColor
    public var pattern: Scene3DSurfacePattern
    /// 0 is a mirror, 1 fully matt (as `SurfaceFinish.roughness`).
    public var roughness: Double

    public init(color: FurnitureColor, pattern: Scene3DSurfacePattern = .plain, roughness: Double = 0.9) {
        self.color = color
        self.pattern = pattern
        self.roughness = roughness
    }
}

/// One side of a wall in the scene.
public struct Scene3DWallFaceKey: Hashable, Sendable {
    public var wallID: UUID
    public var side: WallSide

    public init(wallID: UUID, side: WallSide) {
        self.wallID = wallID
        self.side = side
    }
}

/// The ceiling of a room: where it is and how it looks.
public struct Scene3DCeiling: Hashable, Sendable {
    /// Metres above the floor.
    public var height: Double
    public var look: Scene3DSurfaceLook

    public init(height: Double, look: Scene3DSurfaceLook) {
        self.height = height
        self.look = look
    }
}

/// The chosen finishes as the 3D scene shows them. Surfaces without an entry keep the
/// look of `Scene3DAppearance`. A value type: the view compares it and applies only
/// what changed.
public struct Scene3DFinishes: Equatable, Sendable {
    /// By wall and side, so the two sides of a partition can differ.
    public var wallFaces: [Scene3DWallFaceKey: Scene3DSurfaceLook]
    /// By room id.
    public var floors: [UUID: Scene3DSurfaceLook]
    /// By room id. A room without an entry has no ceiling in the scene.
    public var ceilings: [UUID: Scene3DCeiling]

    public init(
        wallFaces: [Scene3DWallFaceKey: Scene3DSurfaceLook] = [:],
        floors: [UUID: Scene3DSurfaceLook] = [:],
        ceilings: [UUID: Scene3DCeiling] = [:]
    ) {
        self.wallFaces = wallFaces
        self.floors = floors
        self.ceilings = ceilings
    }

    /// No finishes: the scene looks as it did before Phase 8.
    public static let none = Scene3DFinishes()

    public var isEmpty: Bool { wallFaces.isEmpty && floors.isEmpty && ceilings.isEmpty }
}
