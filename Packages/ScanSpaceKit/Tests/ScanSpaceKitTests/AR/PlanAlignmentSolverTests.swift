import Foundation
import Testing
import simd
@testable import ScanSpaceKit

@Suite("PlanAlignmentSolver")
struct PlanAlignmentSolverTests {
    typealias SolverResult = Result<PlanAlignmentSolution, PlanAlignmentFailure>

    static func mark(_ x: Double, _ z: Double, world: SIMD3<Double>) -> PlanAlignmentMark {
        PlanAlignmentMark(plan: PlanPoint(x: x, z: z), world: world)
    }

    static func solution(_ result: SolverResult) -> PlanAlignmentSolution? {
        switch result {
        case .success(let solution): solution
        case .failure: nil
        }
    }

    static func failure(_ result: SolverResult) -> PlanAlignmentFailure? {
        switch result {
        case .success: nil
        case .failure(let failure): failure
        }
    }

    /// Plan (0, 0) and (length, 0) marked at world (0, 0, 0) and (measured, 0, 0).
    static func straight(plan length: Double, measured: Double, secondHeight: Double = 0) -> SolverResult {
        PlanAlignmentSolver.solve(
            first: mark(0, 0, world: SIMD3<Double>(0, 0, 0)),
            second: mark(length, 0, world: SIMD3<Double>(measured, secondHeight, 0))
        )
    }

    static func lands(_ mark: PlanAlignmentMark, under alignment: PlanAlignment) -> Bool {
        ARTestMath.isClose(alignment.worldPoint(of: mark.plan), mark.world)
    }

    // MARK: Two corners

    @Test func workedExampleTurnsAQuarterAndShifts() throws {
        // Plan heading 0, mark heading 90 degrees (the marks run towards -Z). The plan
        // middle (1, 0) turns to (0, -1); the mark middle is (1, 0): shift (1, 1).
        let first = Self.mark(0, 0, world: SIMD3<Double>(1, 0, 1))
        let second = Self.mark(2, 0, world: SIMD3<Double>(1, 0, -1))

        let solved = try #require(Self.solution(PlanAlignmentSolver.solve(first: first, second: second)))

        let rotationMatches = ARTestMath.isClose(solved.alignment.rotationRadians, Double.pi / 2)
        let shiftMatches = ARTestMath.isClose(solved.alignment.translation, SIMD2<Double>(1, 1))
        let floorMatches = ARTestMath.isClose(solved.alignment.floorY, 0)
        let planDistance = try #require(solved.planDistance)
        let measuredDistance = try #require(solved.measuredDistance)
        let mismatch = try #require(solved.mismatch)
        let planMatches = ARTestMath.isClose(planDistance, 2)
        let measuredMatches = ARTestMath.isClose(measuredDistance, 2)
        let mismatchMatches = ARTestMath.isClose(mismatch, 0)
        let firstLands = Self.lands(first, under: solved.alignment)
        let secondLands = Self.lands(second, under: solved.alignment)

        #expect(rotationMatches)
        #expect(shiftMatches)
        #expect(floorMatches)
        #expect(planMatches)
        #expect(measuredMatches)
        #expect(mismatchMatches)
        #expect(!solved.needsWarning)
        #expect(firstLands)
        #expect(secondLands)
    }

    @Test func pureTranslation() throws {
        // Same heading, so only the shift (3, -2) and the floor -1.2.
        let first = Self.mark(0, 0, world: SIMD3<Double>(3, -1.2, -2))
        let second = Self.mark(4, 0, world: SIMD3<Double>(7, -1.2, -2))

        let solved = try #require(Self.solution(PlanAlignmentSolver.solve(first: first, second: second)))

        let rotationMatches = ARTestMath.isClose(solved.alignment.rotationRadians, 0)
        let shiftMatches = ARTestMath.isClose(solved.alignment.translation, SIMD2<Double>(3, -2))
        let floorMatches = ARTestMath.isClose(solved.alignment.floorY, -1.2)
        #expect(rotationMatches)
        #expect(shiftMatches)
        #expect(floorMatches)
    }

    @Test func quarterTurnTheOtherWay() throws {
        // Marks towards +Z: heading -90 degrees.
        let first = Self.mark(0, 0, world: SIMD3<Double>(0, 0, 0))
        let second = Self.mark(2, 0, world: SIMD3<Double>(0, 0, 2))

        let solved = try #require(Self.solution(PlanAlignmentSolver.solve(first: first, second: second)))

        let rotationMatches = ARTestMath.isClose(solved.alignment.rotationRadians, -Double.pi / 2)
        let shiftMatches = ARTestMath.isClose(solved.alignment.translation, SIMD2<Double>(0, 0))
        #expect(rotationMatches)
        #expect(shiftMatches)
    }

    @Test func halfTurn() throws {
        // Marks towards -X: heading 180 degrees. Plan middle (1, 0) turns to (-1, 0),
        // which is already the mark middle.
        let first = Self.mark(0, 0, world: SIMD3<Double>(0, 0, 0))
        let second = Self.mark(2, 0, world: SIMD3<Double>(-2, 0, 0))

        let solved = try #require(Self.solution(PlanAlignmentSolver.solve(first: first, second: second)))

        let turn = abs(solved.alignment.rotationRadians)
        let rotationMatches = ARTestMath.isClose(turn, Double.pi)
        let firstLands = Self.lands(first, under: solved.alignment)
        let secondLands = Self.lands(second, under: solved.alignment)
        #expect(rotationMatches)
        #expect(firstLands)
        #expect(secondLands)
    }

    @Test func swappingTheCornersGivesTheSameAlignment() throws {
        let first = Self.mark(0.5, 1, world: SIMD3<Double>(2, -1.3, 0.4))
        let second = Self.mark(3.5, 2, world: SIMD3<Double>(0.1, -1.25, 2.9))

        let forward = try #require(Self.solution(PlanAlignmentSolver.solve(first: first, second: second)))
        let backward = try #require(Self.solution(PlanAlignmentSolver.solve(first: second, second: first)))

        // The difference of the turns, wrapped, so that pi and -pi count as equal.
        let difference = PlanAlignment.wrappedRadians(
            forward.alignment.rotationRadians - backward.alignment.rotationRadians
        )
        let rotationMatches = ARTestMath.isClose(difference, 0)
        let shiftMatches = ARTestMath.isClose(forward.alignment.translation, backward.alignment.translation)
        let floorMatches = ARTestMath.isClose(forward.alignment.floorY, backward.alignment.floorY)
        #expect(rotationMatches)
        #expect(shiftMatches)
        #expect(floorMatches)
    }

    // MARK: Mismatch and height

    @Test func aLongMeasurementWarnsAndIsSplitBetweenBothEnds() throws {
        let solved = try #require(Self.solution(Self.straight(plan: 2, measured: 2.3)))

        let mismatch = try #require(solved.mismatch)
        // Plan middle (1, 0) lands on mark middle (1.15, 0): corners at 0.15 and 2.15.
        let firstWorld = solved.alignment.worldPoint(of: PlanPoint(x: 0, z: 0))
        let secondWorld = solved.alignment.worldPoint(of: PlanPoint(x: 2, z: 0))
        let mismatchMatches = ARTestMath.isClose(mismatch, 0.3)
        let firstMatches = ARTestMath.isClose(firstWorld, SIMD3<Double>(0.15, 0, 0))
        let secondMatches = ARTestMath.isClose(secondWorld, SIMD3<Double>(2.15, 0, 0))

        #expect(mismatchMatches)
        #expect(solved.needsWarning)
        #expect(firstMatches)
        #expect(secondMatches)
    }

    @Test func aShortMeasurementWarnsToo() throws {
        let solved = try #require(Self.solution(Self.straight(plan: 2, measured: 1.7)))

        #expect(solved.needsWarning)
    }

    @Test func aSmallMismatchDoesNotWarn() throws {
        let solved = try #require(Self.solution(Self.straight(plan: 2, measured: 2.05)))

        #expect(!solved.needsWarning)
    }

    @Test func aMismatchExactlyAtTheLimitDoesNotWarn() {
        // Built directly: 2.1 - 2.0 is not exactly 0.1 in binary.
        let solution = PlanAlignmentSolution(alignment: .identity, planDistance: 0, measuredDistance: 0.1)

        #expect(!solution.needsWarning)
    }

    @Test func marksAtDifferentHeightsWarnAndUseTheMeanFloor() throws {
        let solved = try #require(Self.solution(Self.straight(plan: 2, measured: 2, secondHeight: 0.2)))

        let floorMatches = ARTestMath.isClose(solved.alignment.floorY, 0.1)
        let heightMatches = ARTestMath.isClose(solved.heightDifference, 0.2)
        #expect(floorMatches)
        #expect(heightMatches)
        #expect(solved.needsWarning)
    }

    @Test func aHeightDifferenceExactlyAtTheLimitDoesNotWarn() throws {
        let solved = try #require(Self.solution(Self.straight(plan: 2, measured: 2, secondHeight: 0.1)))

        #expect(!solved.needsWarning)
    }

    // MARK: Refusals

    @Test func planPointsTooCloseAreRefused() {
        let result = Self.straight(plan: 0.4, measured: 2)

        #expect(Self.failure(result) == .planPointsTooClose)
    }

    @Test func marksTooCloseAreRefused() {
        let close = Self.straight(plan: 2, measured: 0.4)
        let identical = Self.straight(plan: 2, measured: 0)

        #expect(Self.failure(close) == .marksTooClose)
        #expect(Self.failure(identical) == .marksTooClose)
    }

    static func brokenMarks() -> [PlanAlignmentMark] {
        var marks: [PlanAlignmentMark] = []
        let values: [Double] = [Double.nan, Double.infinity]
        for value in values {
            marks.append(mark(value, 0, world: SIMD3<Double>(2, 0, 0)))
            marks.append(mark(2, value, world: SIMD3<Double>(2, 0, 0)))
            marks.append(mark(2, 0, world: SIMD3<Double>(value, 0, 0)))
            marks.append(mark(2, 0, world: SIMD3<Double>(2, value, 0)))
            marks.append(mark(2, 0, world: SIMD3<Double>(2, 0, value)))
        }
        return marks
    }

    @Test func nonFiniteValuesAreRefusedInEitherMark() {
        let good = Self.mark(0, 0, world: SIMD3<Double>(0, 0, 0))

        for bad in Self.brokenMarks() {
            let asSecond = PlanAlignmentSolver.solve(first: good, second: bad)
            let asFirst = PlanAlignmentSolver.solve(first: bad, second: good)
            #expect(Self.failure(asSecond) == .nonFiniteInput)
            #expect(Self.failure(asFirst) == .nonFiniteInput)
        }
    }

    @Test func coordinatesThatOverflowAreRefused() {
        let result = Self.straight(plan: 2, measured: 1e200)

        #expect(Self.failure(result) == .nonFiniteInput)
    }

    @Test func everyFailureHasASentence() {
        let failures: [PlanAlignmentFailure] = [.nonFiniteInput, .planPointsTooClose, .marksTooClose]
        for failure in failures {
            #expect(!failure.message.isEmpty)
        }
    }

    // MARK: Corner and wall direction

    @Test func aCornerAndAWallDirectionPinTheCorner() throws {
        // Plan wall along +x, marked towards -Z: a quarter turn. The corner (1, 1) turns
        // to (1, -1); it must land on (4, 2): shift (3, 3).
        let corner = Self.mark(1, 1, world: SIMD3<Double>(4, -1, 2))

        for length in [1.0, 7.5, 0.01] {
            let result = PlanAlignmentSolver.solve(
                corner: corner,
                planWallDirection: PlanPoint(x: length, z: 0),
                pointAlongWall: SIMD3<Double>(4, -1, 0)
            )
            let solved = try #require(Self.solution(result))
            let rotationMatches = ARTestMath.isClose(solved.alignment.rotationRadians, Double.pi / 2)
            let shiftMatches = ARTestMath.isClose(solved.alignment.translation, SIMD2<Double>(3, 3))
            let cornerLands = Self.lands(corner, under: solved.alignment)

            #expect(rotationMatches)
            #expect(shiftMatches)
            #expect(cornerLands)
            #expect(solved.planDistance == nil)
            #expect(solved.measuredDistance == nil)
            #expect(solved.mismatch == nil)
            #expect(!solved.needsWarning)
        }
    }

    @Test func wallPointAtAnotherHeightWarns() throws {
        let result = PlanAlignmentSolver.solve(
            corner: Self.mark(0, 0, world: SIMD3<Double>(0, 0, 0)),
            planWallDirection: PlanPoint(x: 1, z: 0),
            pointAlongWall: SIMD3<Double>(1, 0.3, 0)
        )

        let solved = try #require(Self.solution(result))
        let floorMatches = ARTestMath.isClose(solved.alignment.floorY, 0.15)
        #expect(floorMatches)
        #expect(solved.needsWarning)
    }

    @Test func cornerAndDirectionRefusals() {
        let corner = Self.mark(0, 0, world: SIMD3<Double>(0, 0, 0))
        let along = SIMD3<Double>(1, 0, 0)
        let direction = PlanPoint(x: 1, z: 0)

        let zeroDirection = PlanAlignmentSolver.solve(
            corner: corner, planWallDirection: PlanPoint(x: 0, z: 0), pointAlongWall: along
        )
        let shortPoint = PlanAlignmentSolver.solve(
            corner: corner, planWallDirection: direction, pointAlongWall: SIMD3<Double>(0.4, 0, 0)
        )
        #expect(Self.failure(zeroDirection) == .planPointsTooClose)
        #expect(Self.failure(shortPoint) == .marksTooClose)

        for value in [Double.nan, Double.infinity] {
            let badDirections = [PlanPoint(x: value, z: 0), PlanPoint(x: 0, z: value)]
            for bad in badDirections {
                let result = PlanAlignmentSolver.solve(corner: corner, planWallDirection: bad, pointAlongWall: along)
                #expect(Self.failure(result) == .nonFiniteInput)
            }
            let badPoints = [
                SIMD3<Double>(value, 0, 0), SIMD3<Double>(1, value, 0), SIMD3<Double>(1, 0, value),
            ]
            for bad in badPoints {
                let result = PlanAlignmentSolver.solve(
                    corner: corner, planWallDirection: direction, pointAlongWall: bad
                )
                #expect(Self.failure(result) == .nonFiniteInput)
            }
        }
        for bad in Self.brokenMarks() {
            let result = PlanAlignmentSolver.solve(corner: bad, planWallDirection: direction, pointAlongWall: along)
            #expect(Self.failure(result) == .nonFiniteInput)
        }
    }
}
