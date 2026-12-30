import Foundation
import Testing
@testable import ScanSpaceKit

struct FinishesDocumentTests {
    private let kitchen = UUID()
    private let bedroom = UUID()
    private let face = WallFaceRef.wall(id: UUID(), side: .left)
    private let white = FinishSpec(kind: .paint, name: "White")
    private let blue = FinishSpec(kind: .paint, name: "Blue")

    @Test func settingAndClearingASurface() {
        let set = FinishesDocument.empty.setting(white, for: .floor, inRoom: kitchen)
        #expect(set.room(id: kitchen)?.floor == white)
        #expect(!set.hasNoFinishes)

        let cleared = set.setting(nil, for: .floor, inRoom: kitchen)
        #expect(cleared.room(id: kitchen) == nil)
        #expect(cleared.rooms.isEmpty)
        #expect(cleared.hasNoFinishes)
    }

    @Test func clearingNothingAddsNoEntry() {
        let document = FinishesDocument.empty.setting(nil, for: .ceiling, inRoom: kitchen)
        #expect(document.rooms.isEmpty)
    }

    @Test func anOverrideWinsOverTheDefaultUntilItIsCleared() {
        let document = FinishesDocument.empty
            .setting(white, for: .wallDefault, inRoom: kitchen)
            .setting(blue, for: .wallFace(face), inRoom: kitchen)
        #expect(document.finishes(forRoom: kitchen).effectiveWallFinish(for: face) == blue)
        let other = WallFaceRef.roomEdge(roomID: kitchen, index: 0)
        #expect(document.finishes(forRoom: kitchen).effectiveWallFinish(for: other) == white)

        let cleared = document.setting(nil, for: .wallFace(face), inRoom: kitchen)
        #expect(cleared.finishes(forRoom: kitchen).effectiveWallFinish(for: face) == white)
        #expect(cleared.room(id: kitchen)?.wallOverrides.isEmpty == true)
    }

    @Test func settingAFaceTwiceKeepsOneOverride() {
        let document = FinishesDocument.empty
            .setting(white, for: .wallFace(face), inRoom: kitchen)
            .setting(blue, for: .wallFace(face), inRoom: kitchen)
        #expect(document.room(id: kitchen)?.wallOverrides == [WallFaceFinish(face: face, finish: blue)])
    }

    @Test func appliesToSeveralRoomsAndKeepsOverrides() {
        let document = FinishesDocument.empty
            .setting(blue, for: .wallFace(face), inRoom: kitchen)
            .setting(white, for: .wallDefault, inRooms: [kitchen, bedroom])
        #expect(document.room(id: kitchen)?.wallDefault == white)
        #expect(document.room(id: bedroom)?.wallDefault == white)
        #expect(document.room(id: kitchen)?.finish(for: .wallFace(face)) == blue)
        #expect(document.rooms.count == 2)
    }

    @Test func entriesForUnknownIdsAreKept() throws {
        let stranger = UUID()
        let document = FinishesDocument.empty
            .setting(white, for: .floor, inRoom: stranger)
            .setting(blue, for: .floor, inRoom: kitchen)
        #expect(document.validationFailure == nil)
        let decoded = try FinishesCodec.decode(FinishesCodec.encode(document))
        #expect(decoded.room(id: stranger)?.floor == white)
    }

    @Test func aDeliberateNoneIsNotEmpty() {
        let none = FinishSpec(kind: .noFinish)
        let document = FinishesDocument.empty.setting(none, for: .floor, inRoom: kitchen)
        #expect(document.room(id: kitchen)?.floor == none)
        #expect(!document.hasNoFinishes)
    }
}
