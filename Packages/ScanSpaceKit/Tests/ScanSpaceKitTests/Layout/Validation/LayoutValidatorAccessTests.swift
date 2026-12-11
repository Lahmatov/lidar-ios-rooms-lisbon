import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("LayoutValidator bed and sofa access")
struct LayoutValidatorAccessTests {
    typealias Support = ValidatorTestSupport

    static func singleBed() -> FurnitureItem {
        Support.item(40, .bed, width: 90, depth: 200, height: 50, name: "Single bed")
    }

    static func doubleBed() -> FurnitureItem {
        Support.item(41, .bed, width: 160, depth: 200, height: 50, name: "Double bed")
    }

    static func sofa(front: FurnitureFront) -> FurnitureItem {
        Support.item(42, .sofa, width: 200, depth: 90, height: 80, front: front)
    }

    static func plan() -> FloorPlan {
        Support.rectanglePlan(doors: [Support.southDoor()])
    }

    @Test("a single bed with one long side against the wall is valid with every check on")
    func singleBedAgainstWall() {
        // x 0…0.9, z 1…3: the −x long side touches the west wall, the +x side is free.
        let bed = Support.entry(Self.singleBed(), x: 0.45, z: 2, id: 1)

        let report = Support.validate(Self.plan(), [bed])

        #expect(report.isValid)
    }

    @Test("a double bed with one long side against the wall has blocked access and an unreachable side")
    func doubleBedAgainstWall() throws {
        // x 0…1.6, z 1…3.
        let bed = Support.entry(Self.doubleBed(), x: 0.8, z: 2, id: 1)

        let report = Support.validate(Self.plan(), [bed])

        #expect(Support.kinds(report) == [.itemUnreachable, .accessBlocked])
        let access = try #require(report.violations(of: .accessBlocked).first)
        #expect(access.placementIDs == [Support.placementID(1)])
        #expect(access.roomID == Support.roomID)
        #expect(access.message.contains("placement 1 (\"Double bed\")"))
        #expect(access.message.contains("facing -x"))
        #expect(access.message.contains("0.60 m"))
        #expect(access.message.contains("room \"Living room\""))
        #expect(access.userDescription.contains("Double bed"))
        // The blocked strip lies outside the room, west of x = 0.
        #expect(access.region.count == 4)
        #expect(access.region.allSatisfy { $0.x <= 1e-9 })
        let reach = try #require(report.violations(of: .itemUnreachable).first)
        #expect(reach.message.contains("facing -x"))
    }

    @Test("a double bed free on both long sides is valid")
    func doubleBedFree() {
        let bed = Support.entry(Self.doubleBed(), x: 2.5, z: 1.5, id: 1)

        let report = Support.validate(Self.plan(), [bed], only: [.access, .reachability])

        #expect(report.isValid)
    }

    @Test("a wardrobe standing in a double bed's access strip blocks it")
    func strip() throws {
        // Bed x 1.7…3.3; wardrobe turned 90° at x 3.3…3.9, flush against the bed.
        let bed = Support.entry(Self.doubleBed(), x: 2.5, z: 1.5, id: 1)
        let wardrobe = Support.entry(Support.wardrobe(), x: 3.6, z: 1.5, rotation: 90, id: 2)

        let report = Support.validate(Self.plan(), [bed, wardrobe], only: [.access])

        #expect(Support.kinds(report) == [.accessBlocked])
        let violation = try #require(report.violations.first)
        #expect(violation.placementIDs == [Support.placementID(1)])
        #expect(violation.message.contains("placement 2 (\"Wardrobe\")"))
        #expect(violation.message.contains("facing +x"))
    }

    @Test("a sofa with its front against a wall has blocked access")
    func sofaFrontAgainstWall() throws {
        // z 0…0.9 with the front on the north wall.
        let sofa = Support.entry(Self.sofa(front: .negativeZ), x: 2.5, z: 0.45, id: 1)

        let report = Support.validate(Self.plan(), [sofa], only: [.access])

        #expect(Support.kinds(report) == [.accessBlocked])
        #expect(report.violations.first?.message.contains("front") == true)
    }

    @Test("a sofa with its back against a wall is valid")
    func sofaBackAgainstWall() {
        let sofa = Support.entry(Self.sofa(front: .positiveZ), x: 2.5, z: 0.45, id: 1)

        let report = Support.validate(Self.plan(), [sofa], only: [.access, .reachability])

        #expect(report.isValid)
    }

    @Test("access requirements follow the rules: single beds any long side, double beds both")
    func requirements() {
        let settings = LayoutValidatorSettings.default
        let single = LayoutValidationRules.accessRequirement(for: Self.singleBed(), settings: settings)
        let double = LayoutValidationRules.accessRequirement(for: Self.doubleBed(), settings: settings)

        #expect(single == .anyOf([.positiveX, .negativeX]))
        #expect(double == .allOf([.positiveX, .negativeX]))
    }
}
