import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("FloorPlanCodec")
struct FloorPlanCodecTests {
    // MARK: Helpers

    private func planCodecError(decoding data: Data) -> FloorPlanError? {
        do {
            _ = try FloorPlanCodec.decode(data)
            return nil
        } catch let error as FloorPlanError {
            return error
        } catch {
            return nil
        }
    }

    private func planIsUnreadable(_ error: FloorPlanError?) -> Bool {
        if case .unreadable = error { return true }
        return false
    }

    /// Encodes `plan`, lets `mutate` change the JSON dictionary, and returns the new data.
    private func planMutatedJSON(
        _ plan: FloorPlan,
        mutate: (inout [String: Any]) -> Void
    ) throws -> Data {
        let data = try FloorPlanCodec.encode(plan)
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        mutate(&json)
        return try JSONSerialization.data(withJSONObject: json)
    }

    private func planRoomsJSON(count: Int) -> Data {
        let room = #"{"id":"00000000-0000-0000-0000-000000000001","name":"R","polygon":[]}"#
        let rooms = Array(repeating: room, count: count).joined(separator: ",")
        let text = #"{"schemaVersion":1,"rooms":["# + rooms
            + #"],"walls":[],"doors":[],"windows":[],"openings":[],"objects":[]}"#
        return Data(text.utf8)
    }

    // MARK: Round trips

    @Test("round trips the studio plan")
    func roundTripsStudio() throws {
        let plan = FloorPlan.roomTestStudio()

        let decoded = try FloorPlanCodec.decode(FloorPlanCodec.encode(plan))

        #expect(decoded == plan)
    }

    @Test("round trips the sample apartment (decode, encode, decode)")
    func roundTripsSample() throws {
        let sample = try SampleFloorPlan.apartment()

        let again = try FloorPlanCodec.decode(FloorPlanCodec.encode(sample))

        #expect(again == sample)
    }

    @Test("encoding is deterministic and names the schema version")
    func encodingIsDeterministic() throws {
        let plan = FloorPlan.roomTestStudio()

        let first = try FloorPlanCodec.encode(plan)
        let second = try FloorPlanCodec.encode(plan)

        #expect(first == second)
        #expect(String(decoding: first, as: UTF8.self).contains("schemaVersion"))
    }

    // MARK: Schema version

    @Test("rejects a newer schema version")
    func rejectsVersionTwo() throws {
        let data = try planMutatedJSON(.roomTestStudio()) { $0["schemaVersion"] = 2 }

        #expect(planCodecError(decoding: data) == .unsupportedSchemaVersion(2))
    }

    @Test("rejects schema version 0")
    func rejectsVersionZero() throws {
        let data = try planMutatedJSON(.roomTestStudio()) { $0["schemaVersion"] = 0 }

        #expect(planCodecError(decoding: data) == .unsupportedSchemaVersion(0))
    }

    // MARK: Unreadable input

    @Test("a missing schemaVersion is unreadable")
    func missingVersionIsUnreadable() throws {
        let data = try planMutatedJSON(.roomTestStudio()) { $0["schemaVersion"] = nil }

        #expect(planIsUnreadable(planCodecError(decoding: data)))
    }

    @Test("data that is not JSON is unreadable")
    func nonJSONIsUnreadable() {
        let error = planCodecError(decoding: Data("not json at all".utf8))

        #expect(planIsUnreadable(error))
    }

    @Test("a missing required key is unreadable")
    func missingKeyIsUnreadable() throws {
        let data = try planMutatedJSON(.roomTestStudio()) { $0["walls"] = nil }

        #expect(planIsUnreadable(planCodecError(decoding: data)))
    }

    @Test("data above maxFileBytes is unreadable")
    func oversizedDataIsUnreadable() {
        let data = Data(repeating: 0x20, count: FloorPlanCodec.maxFileBytes + 1)

        #expect(planIsUnreadable(planCodecError(decoding: data)))
    }

    @Test("more than maxElementCount elements is unreadable")
    func tooManyElementsIsUnreadable() {
        let data = planRoomsJSON(count: FloorPlanCodec.maxElementCount + 1)

        #expect(planIsUnreadable(planCodecError(decoding: data)))
    }

    @Test("exactly maxElementCount elements still decodes")
    func maxElementCountIsAccepted() throws {
        let data = planRoomsJSON(count: FloorPlanCodec.maxElementCount)

        let plan = try FloorPlanCodec.decode(data)

        #expect(plan.rooms.count == FloorPlanCodec.maxElementCount)
    }

    @Test("a room outline with more than maxPolygonPoints corners is unreadable")
    func tooManyOutlineCornersIsUnreadable() throws {
        let corners = Array(repeating: PlanPoint.zero, count: FloorPlanCodec.maxPolygonPoints + 1)
        let data = try FloorPlanCodec.encode(FloorPlan(rooms: [FloorPlan.Room(name: "R", polygon: corners)]))

        #expect(planIsUnreadable(planCodecError(decoding: data)))
    }

    @Test("a room outline with exactly maxPolygonPoints corners still decodes")
    func maxOutlineCornersAreAccepted() throws {
        let corners = Array(repeating: PlanPoint.zero, count: FloorPlanCodec.maxPolygonPoints)
        let data = try FloorPlanCodec.encode(FloorPlan(rooms: [FloorPlan.Room(name: "R", polygon: corners)]))

        let plan = try FloorPlanCodec.decode(data)

        #expect(plan.rooms.first?.polygon.count == FloorPlanCodec.maxPolygonPoints)
    }

    // MARK: Encoding failures

    @Test("a NaN value makes encoding fail with writeFailed")
    func nanFailsEncoding() {
        var plan = FloorPlan.roomTestStudio()
        plan.walls[0].height = .nan

        do {
            _ = try FloorPlanCodec.encode(plan)
            Issue.record("Encoding should have thrown")
        } catch let error as FloorPlanError {
            if case .writeFailed = error { return }
            Issue.record("Unexpected error \(error)")
        } catch {
            Issue.record("Unexpected error \(error)")
        }
    }

    // MARK: Optional fields

    @Test("optional fields may be absent in the JSON")
    func optionalFieldsMayBeAbsent() throws {
        let data = try planMutatedJSON(.roomTestStudio()) { json in
            var walls = json["walls"] as? [[String: Any]] ?? []
            for index in walls.indices { walls[index]["roomID"] = nil }
            json["walls"] = walls
            var doors = json["doors"] as? [[String: Any]] ?? []
            for index in doors.indices {
                doors[index]["swing"] = nil
                doors[index]["wallID"] = nil
                doors[index]["isOpen"] = nil
            }
            json["doors"] = doors
            var objects = json["objects"] as? [[String: Any]] ?? []
            for index in objects.indices { objects[index]["roomID"] = nil }
            json["objects"] = objects
        }

        let plan = try FloorPlanCodec.decode(data)

        #expect(plan.walls.allSatisfy { $0.roomID == nil })
        #expect(plan.doors.count == 1)
        #expect(plan.doors[0].swing == nil)
        #expect(plan.doors[0].wallID == nil)
        #expect(plan.doors[0].isOpen == nil)
        #expect(plan.objects[0].roomID == nil)
    }
}
