import Foundation

/// Short, stable names for everything the model may refer to, instead of UUIDs: fewer
/// tokens, fewer copy mistakes, and an id the model invents can never match by chance.
///
/// - Rooms `r1…`, doors `d1…`, windows `w1…`, openings `o1…`: in plan order.
/// - Fixed objects `f1…`: `LayoutValidationRules.fixedObjects(in:)` order.
/// - Catalog items `i1…`: in `promptItems` order (own furniture first, then IKEA, then
///   generic; within a source by category, name and id), at most `maxItems`.
///
/// The same plan and catalog always give the same references, so the stable part of the
/// prompt stays byte-identical between requests (prompt caching).
public struct LayoutAssistantRefs: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let ref: String
        public let id: UUID

        public init(ref: String, id: UUID) {
            self.ref = ref
            self.id = id
        }
    }

    public let rooms: [Entry]
    public let doors: [Entry]
    public let windows: [Entry]
    public let openings: [Entry]
    public let fixedObjects: [Entry]
    /// Same order as `promptItems`.
    public let items: [Entry]
    /// The catalog items described to the model, in prompt order.
    public let promptItems: [FurnitureItem]
    /// `true` when the catalog had more items than fit; the rest cannot be placed.
    public let isCatalogTruncated: Bool

    private let refsByID: [UUID: String]
    private let roomIDsByRef: [String: UUID]
    private let itemIDsByRef: [String: UUID]

    /// - Parameters:
    ///   - requiredItemIDs: items that must be described even when the catalog is cut
    ///     (those placed in the current layout).
    ///   - maxItems: cap on `promptItems`.
    public init(
        plan: FloorPlan,
        catalog: FurnitureCatalog,
        requiredItemIDs: Set<UUID> = [],
        maxItems: Int = LayoutAssistantLimits.maxCatalogItems
    ) {
        let sorted = Self.promptOrder(catalog.items)
        let limit = Swift.max(0, maxItems)
        let chosen = Self.capped(sorted, limit: limit, requiredItemIDs: requiredItemIDs)

        let roomEntries = Self.entries(prefix: "r", ids: plan.rooms.map(\.id))
        let doorEntries = Self.entries(prefix: "d", ids: plan.doors.map(\.id))
        let windowEntries = Self.entries(prefix: "w", ids: plan.windows.map(\.id))
        let openingEntries = Self.entries(prefix: "o", ids: plan.openings.map(\.id))
        let fixedIDs = LayoutValidationRules.fixedObjects(in: plan).map(\.id)
        let fixedEntries = Self.entries(prefix: "f", ids: fixedIDs)
        let itemEntries = Self.entries(prefix: "i", ids: chosen.map(\.id))

        var byID: [UUID: String] = [:]
        let groups: [[Entry]] = [roomEntries, doorEntries, windowEntries, openingEntries, fixedEntries, itemEntries]
        for group in groups {
            for entry in group where byID[entry.id] == nil {
                byID[entry.id] = entry.ref
            }
        }

        rooms = roomEntries
        doors = doorEntries
        windows = windowEntries
        openings = openingEntries
        fixedObjects = fixedEntries
        items = itemEntries
        promptItems = chosen
        isCatalogTruncated = chosen.count < sorted.count
        refsByID = byID
        roomIDsByRef = Self.lookup(roomEntries)
        itemIDsByRef = Self.lookup(itemEntries)
    }

    // MARK: Lookups

    /// The reference of a room, door, window, opening, fixed object or prompt item.
    public func ref(for id: UUID) -> String? {
        refsByID[id]
    }

    /// The room a model-written `roomId` means: a reference (`r2`, any letter case,
    /// surrounding spaces ignored) or the room's UUID. `nil` for anything else.
    public func roomID(forRef raw: String) -> UUID? {
        Self.resolve(raw, in: roomIDsByRef, entries: rooms)
    }

    /// The catalog item a model-written `itemId` means; same rules as `roomID(forRef:)`.
    public func itemID(forRef raw: String) -> UUID? {
        Self.resolve(raw, in: itemIDsByRef, entries: items)
    }

    /// The prompt item with this id.
    public func item(id: UUID) -> FurnitureItem? {
        promptItems.first { $0.id == id }
    }

    /// Names for `LayoutValidationInput.featureLabels`: `room r1 "Living room"`,
    /// `door d2`, `window w1`, `opening o1`, `fixed object f3 (sink)`.
    public func featureLabels(for plan: FloorPlan) -> [UUID: String] {
        var labels: [UUID: String] = [:]
        for room in plan.rooms {
            guard let ref = refsByID[room.id] else { continue }
            let name = LayoutValidationRules.sanitizedName(room.name)
            labels[room.id] = "room \(ref) \"\(name)\""
        }
        for entry in doors { labels[entry.id] = "door \(entry.ref)" }
        for entry in windows { labels[entry.id] = "window \(entry.ref)" }
        for entry in openings { labels[entry.id] = "opening \(entry.ref)" }
        for object in LayoutValidationRules.fixedObjects(in: plan) {
            guard let ref = refsByID[object.id] else { continue }
            let category = LayoutValidationRules.sanitizedName(object.category)
            labels[object.id] = "fixed object \(ref) (\(category))"
        }
        return labels
    }

    /// The model-facing name of a placement: `placement 3 (i7 "MALM bed")`, where the
    /// number is `index + 1` (the position in the model's `placements` array).
    public func placementLabel(index: Int, item: FurnitureItem) -> String {
        let number = index + 1
        let name = LayoutValidationRules.sanitizedName(item.name)
        guard let ref = refsByID[item.id] else { return "placement \(number) (\"\(name)\")" }
        return "placement \(number) (\(ref) \"\(name)\")"
    }

    // MARK: Building

    /// Own furniture first (scanned, then from room scans), then IKEA, then generic;
    /// within a source by category, name and id.
    static func promptOrder(_ items: [FurnitureItem]) -> [FurnitureItem] {
        items.sorted { lhs, rhs in
            let left: (Int, String, String, String) = orderKey(for: lhs)
            let right: (Int, String, String, String) = orderKey(for: rhs)
            return left < right
        }
    }

    private static func orderKey(for item: FurnitureItem) -> (Int, String, String, String) {
        let sourceRank: Int
        switch item.source {
        case .scanned: sourceRank = 0
        case .roomplan: sourceRank = 1
        case .ikea: sourceRank = 2
        case .generic: sourceRank = 3
        }
        return (sourceRank, item.category.rawValue, item.name, item.id.uuidString)
    }

    /// The first `limit` items of `sorted`, but with every required item kept (required
    /// items replace the last optional ones); the result stays in `sorted` order.
    static func capped(_ sorted: [FurnitureItem], limit: Int, requiredItemIDs: Set<UUID>) -> [FurnitureItem] {
        guard sorted.count > limit else { return sorted }
        let required = sorted.filter { requiredItemIDs.contains($0.id) }
        let requiredKept = Array(required.prefix(limit))
        let room = limit - requiredKept.count
        let optional = sorted.filter { !requiredItemIDs.contains($0.id) }
        let keptIDs = Set(requiredKept.map(\.id)).union(optional.prefix(room).map(\.id))
        return sorted.filter { keptIDs.contains($0.id) }
    }

    private static func entries(prefix: String, ids: [UUID]) -> [Entry] {
        var result: [Entry] = []
        for (index, id) in ids.enumerated() {
            let number = index + 1
            result.append(Entry(ref: "\(prefix)\(number)", id: id))
        }
        return result
    }

    private static func lookup(_ entries: [Entry]) -> [String: UUID] {
        var result: [String: UUID] = [:]
        for entry in entries where result[entry.ref] == nil {
            result[entry.ref] = entry.id
        }
        return result
    }

    private static func resolve(_ raw: String, in table: [String: UUID], entries: [Entry]) -> UUID? {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        if let id = table[key] { return id }
        guard let uuid = UUID(uuidString: key) else { return nil }
        return entries.contains { $0.id == uuid } ? uuid : nil
    }
}
