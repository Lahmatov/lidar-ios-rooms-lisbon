import Foundation

/// The items that ship with the app and need no file in `Documents/Catalog`: the generic
/// starter boxes and the bundled IKEA starter set. Their ids are stable
/// (`FurnitureItem.stableID`), so layouts can refer to them.
public protocol BuiltInFurnitureProviding: Sendable {
    /// Never throws: a set that cannot be loaded (e.g. a damaged bundle resource) is
    /// left out, so the rest of the catalog still works. May read a small bundle file;
    /// call it through `BlockingWork.run` from the main actor.
    func builtInItems() -> [FurnitureItem]
}

/// Everything the user can place: the built-in items plus the user's own
/// (`catalog.json`). A user item with the id of a built-in one replaces it, which is how
/// an edited or verified starter item is stored.
public struct FurnitureCatalog: Equatable, Sendable {
    /// Where an item of the merged catalog comes from.
    public enum Origin: Equatable, Sendable {
        /// Shipped with the app and not changed by the user. Cannot be deleted.
        case builtIn
        /// Stored in `catalog.json` only.
        case user
        /// A built-in item the user edited; deleting it restores the built-in one.
        case userOverride
    }

    /// User items first (in stored order), then the built-in items that are not overridden.
    public private(set) var items: [FurnitureItem]
    private var indexByID: [UUID: Int]
    private var originByID: [UUID: Origin]

    public static let empty = FurnitureCatalog(userItems: [], builtInItems: [])

    /// Items that repeat an earlier id within the same list are dropped.
    public init(userItems: [FurnitureItem], builtInItems: [FurnitureItem]) {
        var items: [FurnitureItem] = []
        var indexByID: [UUID: Int] = [:]
        var originByID: [UUID: Origin] = [:]
        let builtInIDs = Set(builtInItems.map(\.id))

        for item in userItems where indexByID[item.id] == nil {
            indexByID[item.id] = items.count
            originByID[item.id] = builtInIDs.contains(item.id) ? .userOverride : .user
            items.append(item)
        }
        for item in builtInItems where indexByID[item.id] == nil {
            indexByID[item.id] = items.count
            originByID[item.id] = .builtIn
            items.append(item)
        }
        self.items = items
        self.indexByID = indexByID
        self.originByID = originByID
    }

    public var isEmpty: Bool { items.isEmpty }

    public func item(id: UUID) -> FurnitureItem? {
        guard let index = indexByID[id], items.indices.contains(index) else { return nil }
        return items[index]
    }

    /// `nil` when the catalog has no item with this id.
    public func origin(of id: UUID) -> Origin? {
        originByID[id]
    }
}
