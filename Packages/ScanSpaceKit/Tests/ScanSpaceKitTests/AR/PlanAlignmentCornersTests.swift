import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("PlanAlignmentCorners")
struct PlanAlignmentCornersTests {
    static func points(_ coordinates: [(Double, Double)]) -> [PlanPoint] {
        coordinates.map { PlanPoint(x: $0.0, z: $0.1) }
    }

    static func room(_ number: UInt8, _ coordinates: [(Double, Double)]) -> FloorPlan.Room {
        FloorPlan.Room(id: RoomTestIDs.id(number), name: "Room \(number)", polygon: points(coordinates))
    }

    static let rectangle = FloorPlan(rooms: [room(1, [(0, 0), (4, 0), (4, 3), (0, 3)])])

    @Test func rectangleHasFourCornersWithUnitDirections() throws {
        let corners = PlanAlignmentCorners.corners(in: Self.rectangle)

        #expect(corners.map(\.id.index) == [0, 1, 2, 3])
        let first = try #require(corners.first)
        let nextMatches = ARTestMath.isClose(first.nextDirection, PlanPoint(x: 1, z: 0))
        let previousMatches = ARTestMath.isClose(first.previousDirection, PlanPoint(x: 0, z: 1))
        #expect(first.point == PlanPoint(x: 0, z: 0))
        #expect(first.id.roomID == RoomTestIDs.id(1))
        #expect(nextMatches)
        #expect(previousMatches)
    }

    @Test func suggestedPairIsTheFirstLongEdge() throws {
        let pair = PlanAlignmentCorners.suggestedPair(in: Self.rectangle)

        let found = try #require(pair)
        #expect(found.first.id.index == 0)
        #expect(found.second.id.index == 1)
    }

    @Test func aRoomWithTwoCornersGivesNothing() {
        let plan = FloorPlan(rooms: [Self.room(1, [(0, 0), (4, 0)])])

        #expect(PlanAlignmentCorners.corners(in: plan).isEmpty)
        let hasNoPair = PlanAlignmentCorners.suggestedPair(in: plan) == nil
        let emptyHasNoPair = PlanAlignmentCorners.suggestedPair(in: FloorPlan.empty) == nil
        #expect(hasNoPair)
        #expect(emptyHasNoPair)
    }

    @Test func aRepeatedCornerPointIsLeftOut() {
        // Both copies of (4, 0) have a neighbour at the same point.
        let plan = FloorPlan(rooms: [Self.room(1, [(0, 0), (4, 0), (4, 0), (4, 3), (0, 3)])])

        let corners = PlanAlignmentCorners.corners(in: plan)

        #expect(corners.map(\.id.index) == [0, 3, 4])
    }

    @Test func nonFiniteCornersAreLeftOut() {
        let plan = FloorPlan(rooms: [Self.room(1, [(0, 0), (4, 0), (Double.nan, 3), (0, 3)])])

        let indices = PlanAlignmentCorners.corners(in: plan).map(\.id.index)

        #expect(!indices.contains(2))
        #expect(indices.contains(0))
    }

    @Test func roomFilterLimitsCornersAndThePair() throws {
        let plan = FloorPlan(rooms: [
            Self.room(1, [(0, 0), (4, 0), (4, 3), (0, 3)]),
            Self.room(2, [(5, 0), (11, 0), (11, 2), (5, 2)]),
        ])

        let second = PlanAlignmentCorners.corners(in: plan, roomID: RoomTestIDs.id(2))
        let firstRoomPair = try #require(PlanAlignmentCorners.suggestedPair(in: plan, roomID: RoomTestIDs.id(1)))
        let anyPair = try #require(PlanAlignmentCorners.suggestedPair(in: plan))

        #expect(PlanAlignmentCorners.corners(in: plan).count == 8)
        #expect(second.count == 4)
        #expect(second.allSatisfy { $0.id.roomID == RoomTestIDs.id(2) })
        #expect(firstRoomPair.first.id.roomID == RoomTestIDs.id(1))
        // The second room's 6 m wall is the longest of all.
        #expect(anyPair.first.id.roomID == RoomTestIDs.id(2))
    }

    @Test func noPairWhenEveryEdgeIsTooShort() {
        let plan = FloorPlan(rooms: [Self.room(1, [(0, 0), (0.3, 0), (0.3, 0.3), (0, 0.3)])])

        let hasNoPair = PlanAlignmentCorners.suggestedPair(in: plan) == nil
        #expect(hasNoPair)
    }

    @Test func usablePairNeedsTwoCornersFarEnoughApart() throws {
        let corners = PlanAlignmentCorners.corners(in: Self.rectangle)
        let small = PlanAlignmentCorners.corners(
            in: FloorPlan(rooms: [Self.room(2, [(0, 0), (0.4, 0), (0.4, 3), (0, 3)])])
        )
        try #require(corners.count == 4)
        try #require(small.count == 4)

        #expect(PlanAlignmentCorners.isUsablePair(corners[0], corners[2]))
        #expect(!PlanAlignmentCorners.isUsablePair(corners[0], corners[0]))
        #expect(!PlanAlignmentCorners.isUsablePair(small[0], small[1]))
    }
}
