import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("LayoutCodec")
struct LayoutCodecTests {
    private func sample() -> FurnitureLayout {
        FurnitureLayout(name: "Plan A", placements: [
            FurniturePlacement(itemID: UUID(), position: PlanPoint(x: 1.5, z: -2), rotationDegrees: 90, roomID: UUID()),
            FurniturePlacement(itemID: UUID(), position: PlanPoint(x: 0, z: 0)),
        ])
    }

    @Test("encode then decode returns an equal layout")
    func roundTrip() throws {
        let layout = sample()

        #expect(try LayoutCodec.decode(try LayoutCodec.encode(layout)) == layout)
    }

    @Test("a non-finite number fails to encode")
    func nonFinite() {
        var layout = sample()
        layout.placements[0].position = PlanPoint(x: .nan, z: 0)

        #expect(throws: LayoutError.self) { try LayoutCodec.encode(layout) }
    }

    @Test("too many placements fail to encode and to decode")
    func placementCap() throws {
        let many = (0...LayoutLimits.maxPlacements).map { _ in
            FurniturePlacement(itemID: UUID(), position: .zero)
        }
        let layout = FurnitureLayout(name: "Big", placements: many)

        #expect(throws: LayoutError.self) { try LayoutCodec.encode(layout) }

        let encoder = JSONEncoder()
        let data = try encoder.encode(layout)
        #expect(throws: LayoutError.unreadable("It has too many pieces of furniture.")) {
            try LayoutCodec.decode(data)
        }
    }

    @Test("a file above the size limit is unreadable")
    func tooLarge() {
        #expect(throws: LayoutError.unreadable("The file is too large.")) {
            try LayoutCodec.decode(Data(count: LayoutLimits.maxFileBytes + 1))
        }
    }

    @Test("garbage is unreadable")
    func garbage() {
        #expect(throws: LayoutError.self) { try LayoutCodec.decode(Data("nope".utf8)) }
        #expect(throws: LayoutError.self) { try LayoutCodec.decode(Data("{\"schemaVersion\":1}".utf8)) }
    }

    @Test("a newer or invalid schema version is reported before the body is read")
    func versions() {
        #expect(throws: LayoutError.unsupportedSchemaVersion(2)) {
            try LayoutCodec.decode(Data("{\"schemaVersion\":2,\"name\":5}".utf8))
        }
        #expect(throws: LayoutError.unsupportedSchemaVersion(0)) {
            try LayoutCodec.decode(Data("{\"schemaVersion\":0}".utf8))
        }
    }
}
