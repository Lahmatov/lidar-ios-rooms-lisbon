import Foundation
import simd

// AR furniture try-on (Phase 10, docs/adr/0008): how the saved plan is laid over the
// real room.
//
// Two frames, both in metres with +Y up:
// - the PLAN frame of `FloorPlan` (`PlanPoint(x, z)`, floor at `y == 0`);
// - the AR WORLD frame of a gravity-aligned ARKit session: its origin and its heading
//   are wherever the phone was when the session started, and the floor is at some `y`.
//
// The two differ by a turn about the vertical axis, a shift on the floor and the floor's
// height: three numbers and a height, never a scale, because real size is the point.
//
// Angle convention, the same as `FloorPlan` and `FurniturePlacement`: right-handed about
// +Y. A turn by `a` takes the direction `(x, z)` to `(x cos a + z sin a, −x sin a + z cos a)`,
// so +X goes to `(cos a, −sin a)`. The heading of a direction is
// `PlanGeometry.rotationRadians(forWidthAxis:)`, i.e. `atan2(−z, x)`; headings add under
// turns.

/// The rigid transform from the plan frame to the AR world frame.
public struct PlanAlignment: Equatable, Sendable {
    /// Turn about +Y that takes plan directions to world directions, in radians.
    public var rotationRadians: Double
    /// World `(x, z)` of the plan's origin.
    public var translation: SIMD2<Double>
    /// World `y` of the plan's floor.
    public var floorY: Double

    public init(rotationRadians: Double, translation: SIMD2<Double>, floorY: Double) {
        self.rotationRadians = rotationRadians
        self.translation = translation
        self.floorY = floorY
    }

    /// Plan and world coincide.
    public static let identity = PlanAlignment(rotationRadians: 0, translation: .zero, floorY: 0)

    public var isFinite: Bool {
        rotationRadians.isFinite && translation.x.isFinite && translation.y.isFinite && floorY.isFinite
    }

    // MARK: Mapping

    /// The direction `(x, z)` turned by `radians` about +Y (see the convention above).
    public static func turned(_ vector: SIMD2<Double>, byRadians radians: Double) -> SIMD2<Double> {
        let cosine = cos(radians)
        let sine = sin(radians)
        return SIMD2<Double>(vector.x * cosine + vector.y * sine, -vector.x * sine + vector.y * cosine)
    }

    /// `radians` wrapped into `(−π, π]`; 0 for a non-finite value.
    public static func wrappedRadians(_ radians: Double) -> Double {
        guard radians.isFinite else { return 0 }
        let fullTurn = 2 * Double.pi
        var wrapped = radians.truncatingRemainder(dividingBy: fullTurn)
        if wrapped > Double.pi { wrapped -= fullTurn }
        if wrapped <= -Double.pi { wrapped += fullTurn }
        return wrapped
    }

    /// The world position of a plan point `elevation` metres above the floor.
    public func worldPoint(of point: PlanPoint, elevation: Double = 0) -> SIMD3<Double> {
        let rotated = PlanAlignment.turned(SIMD2<Double>(point.x, point.z), byRadians: rotationRadians)
        return SIMD3<Double>(rotated.x + translation.x, floorY + elevation, rotated.y + translation.y)
    }

    /// The plan point under (or over) a world position: the inverse of `worldPoint`.
    public func planPoint(ofWorld position: SIMD3<Double>) -> PlanPoint {
        let shifted = SIMD2<Double>(position.x - translation.x, position.z - translation.y)
        let rotated = PlanAlignment.turned(shifted, byRadians: -rotationRadians)
        return PlanPoint(x: rotated.x, z: rotated.y)
    }

    /// Height of a world position above the plan's floor.
    public func elevation(ofWorld position: SIMD3<Double>) -> Double {
        position.y - floorY
    }

    /// The world yaw of something whose rotation in the plan is `radians`.
    public func worldYaw(ofPlanRotation radians: Double) -> Double {
        radians + rotationRadians
    }

    /// The plan rotation of something whose world yaw is `radians`.
    public func planRotation(ofWorldYaw radians: Double) -> Double {
        radians - rotationRadians
    }

    // MARK: Fine adjustment

    /// The alignment shifted on the floor as the user sees it: `right` and `forward`
    /// metres relative to the camera, whose yaw (right-handed about +Y, as ARKit's
    /// `ARCamera.eulerAngles.y`) is `cameraYawRadians`. A camera with yaw 0 looks along
    /// world −Z, with +X to its right.
    public func nudged(right: Double, forward: Double, cameraYawRadians: Double) -> PlanAlignment {
        guard right.isFinite, forward.isFinite, cameraYawRadians.isFinite else { return self }
        // Camera space: +X right, −Z forward.
        let offset = PlanAlignment.turned(SIMD2<Double>(right, -forward), byRadians: cameraYawRadians)
        var copy = self
        copy.translation += offset
        return copy
    }

    /// The alignment turned by `radians` about the vertical line through the world
    /// floor point `pivot` (`(x, z)`): what stands on the pivot stays where it is.
    public func turned(byRadians radians: Double, aroundWorld pivot: SIMD2<Double>) -> PlanAlignment {
        guard radians.isFinite, pivot.x.isFinite, pivot.y.isFinite else { return self }
        var copy = self
        copy.rotationRadians = PlanAlignment.wrappedRadians(rotationRadians + radians)
        copy.translation = pivot + PlanAlignment.turned(translation - pivot, byRadians: radians)
        return copy
    }

    /// The alignment with its floor `meters` higher.
    public func raised(by meters: Double) -> PlanAlignment {
        guard meters.isFinite else { return self }
        var copy = self
        copy.floorY += meters
        return copy
    }
}

/// A point of the plan and where the user marked it in the real room.
public struct PlanAlignmentMark: Equatable, Sendable {
    public var plan: PlanPoint
    /// AR world position of the mark (a raycast hit on the floor).
    public var world: SIMD3<Double>

    public init(plan: PlanPoint, world: SIMD3<Double>) {
        self.plan = plan
        self.world = world
    }
}

/// Why no alignment could be worked out.
public enum PlanAlignmentFailure: Error, Equatable, Sendable {
    /// A coordinate is NaN or infinite, or so large that the maths overflows.
    case nonFiniteInput
    /// The two plan points (or the wall direction) are closer than
    /// `PlanAlignmentSolver.minimumBaselineMeters`: the direction between them is too
    /// uncertain.
    case planPointsTooClose
    /// The two marks in the room are closer than `minimumBaselineMeters`.
    case marksTooClose

    /// One sentence for the screen.
    public var message: String {
        switch self {
        case .nonFiniteInput:
            "The position couldn't be measured. Mark the corner again."
        case .planPointsTooClose:
            "These two corners are too close together. Pick corners further apart."
        case .marksTooClose:
            "The two marks are too close together. Mark the second corner where it really is."
        }
    }
}

/// A solved alignment and how well the marks fit the plan.
public struct PlanAlignmentSolution: Equatable, Sendable {
    public var alignment: PlanAlignment
    /// Distance between the two corners in the plan; `nil` when a wall direction was
    /// used instead of a second corner.
    public var planDistance: Double?
    /// Distance between the two marks on the floor (height ignored); `nil` likewise.
    /// Approximate: it comes from two taps on a tracked floor.
    public var measuredDistance: Double?
    /// How far apart in height the two marks are. Large values mean a mark did not land
    /// on the floor.
    public var heightDifference: Double

    public init(
        alignment: PlanAlignment,
        planDistance: Double? = nil,
        measuredDistance: Double? = nil,
        heightDifference: Double = 0
    ) {
        self.alignment = alignment
        self.planDistance = planDistance
        self.measuredDistance = measuredDistance
        self.heightDifference = heightDifference
    }

    /// Measured minus plan distance, in metres; `nil` without a second corner.
    public var mismatch: Double? {
        guard let planDistance, let measuredDistance else { return nil }
        return measuredDistance - planDistance
    }

    /// `true` when the marks disagree with the plan by more than
    /// `PlanAlignmentSolver.mismatchWarningMeters`, or lie at heights further apart than
    /// `PlanAlignmentSolver.heightWarningMeters`: the screen then asks to mark again.
    public var needsWarning: Bool {
        if heightDifference > PlanAlignmentSolver.heightWarningMeters { return true }
        guard let mismatch else { return false }
        return abs(mismatch) > PlanAlignmentSolver.mismatchWarningMeters
    }
}

/// Works out `PlanAlignment` from marks. Pure.
public enum PlanAlignmentSolver {
    /// Shortest usable distance between two corners, in the plan and between the marks.
    public static let minimumBaselineMeters: Double = 0.5
    /// A measured distance that differs from the plan by more than this gets a warning.
    public static let mismatchWarningMeters: Double = 0.10
    /// Marks whose heights differ by more than this get a warning.
    public static let heightWarningMeters: Double = 0.10

    /// Two corners of the plan, each marked on the real floor.
    ///
    /// The turn makes the plan's line from the first to the second corner point the way
    /// the marks do. The shift puts the middle of the two plan corners on the middle of
    /// the two marks, so a mismatch in length is split evenly between both ends. The
    /// floor is the mean height of the marks. Swapping `first` and `second` gives the
    /// same alignment.
    public static func solve(
        first: PlanAlignmentMark,
        second: PlanAlignmentMark
    ) -> Result<PlanAlignmentSolution, PlanAlignmentFailure> {
        guard isFinite(first), isFinite(second) else { return .failure(.nonFiniteInput) }
        let planDelta = second.plan - first.plan
        let worldDelta = PlanPoint(x: second.world.x - first.world.x, z: second.world.z - first.world.z)
        let planDistance = planDelta.magnitude
        let measuredDistance = worldDelta.magnitude
        // Finite but absurdly large coordinates overflow here.
        guard planDistance.isFinite, measuredDistance.isFinite else { return .failure(.nonFiniteInput) }
        guard planDistance >= minimumBaselineMeters else { return .failure(.planPointsTooClose) }
        guard measuredDistance >= minimumBaselineMeters else { return .failure(.marksTooClose) }

        let rotation = rotationRadians(fromPlan: planDelta, toWorld: worldDelta)
        let planMiddle = SIMD2<Double>(
            (first.plan.x + second.plan.x) / 2,
            (first.plan.z + second.plan.z) / 2
        )
        let worldMiddle = SIMD2<Double>(
            (first.world.x + second.world.x) / 2,
            (first.world.z + second.world.z) / 2
        )
        let translation = worldMiddle - PlanAlignment.turned(planMiddle, byRadians: rotation)
        let floorY = (first.world.y + second.world.y) / 2
        let alignment = PlanAlignment(rotationRadians: rotation, translation: translation, floorY: floorY)
        guard alignment.isFinite else { return .failure(.nonFiniteInput) }
        return .success(PlanAlignmentSolution(
            alignment: alignment,
            planDistance: planDistance,
            measuredDistance: measuredDistance,
            heightDifference: abs(first.world.y - second.world.y)
        ))
    }

    /// One corner and the direction of a wall that leaves it.
    ///
    /// - Parameters:
    ///   - corner: the plan corner and its mark; the corner lands exactly on its mark.
    ///   - planWallDirection: the wall's direction in the plan, leaving the corner (any
    ///     length of at least a millimetre).
    ///   - pointAlongWall: a second mark on the floor anywhere along that wall, at least
    ///     `minimumBaselineMeters` from the corner's mark.
    public static func solve(
        corner: PlanAlignmentMark,
        planWallDirection: PlanPoint,
        pointAlongWall: SIMD3<Double>
    ) -> Result<PlanAlignmentSolution, PlanAlignmentFailure> {
        let directionIsFinite = planWallDirection.x.isFinite && planWallDirection.z.isFinite
        let pointIsFinite = pointAlongWall.x.isFinite && pointAlongWall.y.isFinite && pointAlongWall.z.isFinite
        guard isFinite(corner), directionIsFinite, pointIsFinite else { return .failure(.nonFiniteInput) }
        let worldDelta = PlanPoint(x: pointAlongWall.x - corner.world.x, z: pointAlongWall.z - corner.world.z)
        let directionLength = planWallDirection.magnitude
        guard directionLength.isFinite, worldDelta.magnitude.isFinite else { return .failure(.nonFiniteInput) }
        guard directionLength >= minimumDirectionLength else { return .failure(.planPointsTooClose) }
        guard worldDelta.magnitude >= minimumBaselineMeters else { return .failure(.marksTooClose) }

        let rotation = rotationRadians(fromPlan: planWallDirection, toWorld: worldDelta)
        let planCorner = SIMD2<Double>(corner.plan.x, corner.plan.z)
        let worldCorner = SIMD2<Double>(corner.world.x, corner.world.z)
        let translation = worldCorner - PlanAlignment.turned(planCorner, byRadians: rotation)
        let floorY = (corner.world.y + pointAlongWall.y) / 2
        let alignment = PlanAlignment(rotationRadians: rotation, translation: translation, floorY: floorY)
        guard alignment.isFinite else { return .failure(.nonFiniteInput) }
        return .success(PlanAlignmentSolution(
            alignment: alignment,
            heightDifference: abs(corner.world.y - pointAlongWall.y)
        ))
    }

    /// Shortest wall direction vector that still has a usable heading.
    static let minimumDirectionLength: Double = 0.001

    /// The turn about +Y that takes the heading of `plan` to the heading of `world`,
    /// in `(−π, π]`.
    static func rotationRadians(fromPlan plan: PlanPoint, toWorld world: PlanPoint) -> Double {
        let planHeading = PlanGeometry.rotationRadians(forWidthAxis: plan)
        let worldHeading = PlanGeometry.rotationRadians(forWidthAxis: world)
        return PlanAlignment.wrappedRadians(worldHeading - planHeading)
    }

    private static func isFinite(_ mark: PlanAlignmentMark) -> Bool {
        mark.plan.x.isFinite && mark.plan.z.isFinite
            && mark.world.x.isFinite && mark.world.y.isFinite && mark.world.z.isFinite
    }
}
