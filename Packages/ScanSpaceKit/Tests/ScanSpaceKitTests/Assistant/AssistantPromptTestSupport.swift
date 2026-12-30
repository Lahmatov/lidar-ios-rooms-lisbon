import Foundation
@testable import ScanSpaceKit

/// Fixtures of the assistant prompt, parser and markdown tests.
enum AssistantPromptTestSupport {
    static func uuid(_ number: Int) -> UUID {
        let digits = String(number)
        let padded = String(repeating: "0", count: Swift.max(0, 12 - digits.count)) + digits
        return UUID(uuidString: "00000000-0000-0000-0000-" + padded) ?? UUID()
    }

    static let livingID = uuid(1)
    static let bedroomID = uuid(2)
    static let doorID = uuid(10)
    static let windowID = uuid(11)
    static let openingID = uuid(12)
    static let sinkID = uuid(13)
    static let sofaScanID = uuid(14)
    static let outlineWallID = uuid(15)
    static let freeWallID = uuid(16)

    static let ownSofaID = uuid(100)
    static let ikeaBedID = uuid(101)
    static let genericTableID = uuid(102)

    static func rectangle(_ minX: Double, _ minZ: Double, _ maxX: Double, _ maxZ: Double) -> [PlanPoint] {
        [
            PlanPoint(x: minX, z: minZ), PlanPoint(x: maxX, z: minZ),
            PlanPoint(x: maxX, z: maxZ), PlanPoint(x: minX, z: maxZ),
        ]
    }

    /// Living room x 0...5, z 0...4 and bedroom x 5...9, z 0...4.
    static func plan(roomName: String = "Living room") -> FloorPlan {
        FloorPlan(
            rooms: [
                FloorPlan.Room(id: livingID, name: roomName, polygon: rectangle(0, 0, 5, 4)),
                FloorPlan.Room(id: bedroomID, name: "Bedroom", polygon: rectangle(5, 0, 9, 4)),
            ],
            walls: [
                FloorPlan.Wall(id: outlineWallID, start: PlanPoint(x: 0, z: 0), end: PlanPoint(x: 5, z: 0), thickness: 0.1, height: 2.5),
                FloorPlan.Wall(id: freeWallID, start: PlanPoint(x: 20, z: 20), end: PlanPoint(x: 22, z: 20), thickness: 0.1, height: 2.5),
            ],
            doors: [
                FloorPlan.Door(
                    id: doorID, start: PlanPoint(x: 5, z: 1), end: PlanPoint(x: 5, z: 1.9), height: 2.0,
                    swing: DoorSwing(hinge: .start, side: .left)
                ),
            ],
            windows: [
                FloorPlan.Window(id: windowID, start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 2.2, z: 0), height: 1.2, sillHeight: 0.9),
            ],
            openings: [
                FloorPlan.Opening(id: openingID, start: PlanPoint(x: 5, z: 3), end: PlanPoint(x: 5, z: 3.8), height: 2.1),
            ],
            objects: [
                FloorPlan.ExistingObject(
                    id: sinkID, category: PlanObjectCategory.sink, roomID: livingID,
                    center: PlanPoint(x: 4.5, z: 0.4), width: 0.6, depth: 0.5, height: 0.9
                ),
                FloorPlan.ExistingObject(
                    id: sofaScanID, category: PlanObjectCategory.sofa, roomID: livingID,
                    center: PlanPoint(x: 2, z: 2), width: 2, depth: 1, height: 0.8
                ),
            ]
        )
    }

    static func ownSofa(name: String = "My sofa") -> FurnitureItem {
        FurnitureItem(
            id: ownSofaID, name: name, category: .sofa, widthCm: 200, depthCm: 90, heightCm: 80,
            front: .positiveZ, source: .scanned
        )
    }

    static func ikeaBed() -> FurnitureItem {
        FurnitureItem(
            id: ikeaBedID, name: "MALM bed", category: .bed, widthCm: 160, depthCm: 209, heightCm: 100,
            front: .negativeX, source: .ikea, brand: "IKEA",
            price: FurniturePrice(approximateAmount: 199.99, currencyCode: "EUR")
        )
    }

    static func genericTable() -> FurnitureItem {
        FurnitureItem(
            id: genericTableID, name: "Table", category: .table, widthCm: 120, depthCm: 80, heightCm: 75,
            front: .positiveX, source: .generic
        )
    }

    static func catalog(_ items: [FurnitureItem]? = nil) -> FurnitureCatalog {
        FurnitureCatalog(userItems: items ?? [genericTable(), ikeaBed(), ownSofa()], builtInItems: [])
    }

    static func refs(
        plan: FloorPlan? = nil,
        catalog: FurnitureCatalog? = nil,
        baseLayout: FurnitureLayout? = nil
    ) -> LayoutAssistantRefs {
        LayoutAssistantPromptBuilder.refs(
            plan: plan ?? Self.plan(), catalog: catalog ?? Self.catalog(), baseLayout: baseLayout
        )
    }

    static func context(plan: FloorPlan? = nil, catalog: FurnitureCatalog? = nil, settings: LayoutValidatorSettings = .default) -> String {
        let resolvedPlan = plan ?? Self.plan()
        let table = refs(plan: resolvedPlan, catalog: catalog)
        return LayoutAssistantPromptBuilder.stableContext(plan: resolvedPlan, refs: table, settings: settings)
    }

    /// A proposal request for the sample plan.
    static func request(
        userRequest: String = "Arrange the living room",
        baseLayout: FurnitureLayout? = nil,
        conversation: [LayoutAssistantTurn] = [],
        plan: FloorPlan? = nil,
        catalog: FurnitureCatalog? = nil
    ) -> LayoutProposalRequest {
        LayoutProposalRequest(
            plan: plan ?? Self.plan(), catalog: catalog ?? Self.catalog(), baseLayout: baseLayout,
            userRequest: userRequest, conversation: conversation
        )
    }

    static func placementInput(
        itemId: String? = "i1", x: Double? = 1, y: Double? = 1, rotation: Double? = 0, roomId: String? = nil, reason: String? = nil
    ) -> LayoutProposalToolInput.Placement {
        LayoutProposalToolInput.Placement(
            itemId: itemId, roomId: roomId, x: x, y: y, rotationDegrees: rotation, reason: reason
        )
    }

    /// Every JSON string in `value`, for scans such as "no UUID anywhere".
    static func strings(in value: ClaudeJSONValue) -> [String] {
        switch value {
        case .string(let text): return [text]
        case .array(let elements): return elements.flatMap { strings(in: $0) }
        case .object(let fields): return fields.keys.sorted().flatMap { key in strings(in: fields[key] ?? .null) }
        case .null, .bool, .number: return []
        }
    }

    static func text(of block: ClaudeContentBlock?) -> String {
        block?.textValue ?? ""
    }

    static func userBlocks(_ request: ClaudeMessagesRequest) -> [ClaudeContentBlock] {
        request.messages.first?.content ?? []
    }
}
