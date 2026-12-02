import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("SampleFloorPlan")
struct SampleFloorPlanTests {
    private func planSample() throws -> FloorPlan {
        try SampleFloorPlan.apartment()
    }

    private func planRoom(named name: String, in plan: FloorPlan) throws -> FloorPlan.Room {
        try #require(plan.rooms.first { $0.name == name })
    }

    @Test("decodes with the current schema version")
    func decodes() throws {
        let plan = try planSample()

        #expect(plan.schemaVersion == FloorPlan.currentSchemaVersion)
        #expect(!plan.isEmpty)
        #expect(SampleFloorPlan.scanName == "Sample apartment")
    }

    @Test("has a living room of 20 m² and a bedroom of 11.2 m²")
    func rooms() throws {
        let plan = try planSample()
        let living = try planRoom(named: "Living room", in: plan)
        let bedroom = try planRoom(named: "Bedroom", in: plan)

        #expect(plan.rooms.count == 2)
        #expect(abs(living.area - 20.0) < 0.01)
        #expect(abs(bedroom.area - 11.2) < 0.01)
    }

    @Test("has at least three doors and three windows, and every door has a swing")
    func doorsAndWindows() throws {
        let plan = try planSample()

        #expect(plan.doors.count >= 3)
        #expect(plan.windows.count >= 3)
        #expect(plan.doors.allSatisfy { $0.swing != nil })
    }

    @Test("has the expected furniture categories")
    func categories() throws {
        let plan = try planSample()
        let expected: Set<String> = [
            PlanObjectCategory.sofa, PlanObjectCategory.table, PlanObjectCategory.refrigerator,
            PlanObjectCategory.stove, PlanObjectCategory.sink, PlanObjectCategory.storage,
            PlanObjectCategory.bed,
        ]

        #expect(expected.isSubset(of: Set(plan.objects.map(\.category))))
    }

    @Test("every category is a known one")
    func knownCategories() throws {
        let plan = try planSample()

        #expect(plan.objects.allSatisfy { PlanObjectCategory.all.contains($0.category) })
    }

    @Test("passes the validator")
    func isValid() throws {
        let plan = try planSample()
        let issues = FloorPlanValidator.issues(in: plan)

        #expect(issues.isEmpty, "\(issues)")
    }

    @Test("uses a rotated object and a wall shared by both rooms")
    func hasRotationAndSharedWall() throws {
        let plan = try planSample()

        #expect(plan.objects.contains { $0.rotationDegrees != 0 })
        #expect(plan.walls.contains { $0.roomID == nil })
    }

    @Test("every object lies inside its room")
    func objectsInsideRooms() throws {
        let plan = try planSample()

        for object in plan.objects {
            let roomID = try #require(object.roomID)
            let room = try #require(plan.room(id: roomID))
            for corner in object.footprint {
                #expect(
                    PlanGeometry.contains(corner, in: room.polygon),
                    "\(object.category) sticks out of \(room.name)"
                )
            }
        }
    }

    @Test("objects do not overlap each other")
    func objectsDoNotOverlap() throws {
        let plan = try planSample()
        let boxes = plan.objects.map { (category: $0.category, bounds: PlanBounds(points: $0.footprint)) }

        for first in boxes.indices {
            for second in boxes.indices where second > first {
                guard let a = boxes[first].bounds, let b = boxes[second].bounds else {
                    Issue.record("An object has no footprint")
                    continue
                }
                let apart = a.maxX <= b.minX || b.maxX <= a.minX || a.maxZ <= b.minZ || b.maxZ <= a.minZ
                #expect(apart, "\(boxes[first].category) overlaps \(boxes[second].category)")
            }
        }
    }
}
