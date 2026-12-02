import Foundation
import Observation

/// Drives the Catalog tab and the catalog picker: loads the merged catalog (user items
/// plus built-ins), applies search and filters, and removes or resets items.
@MainActor
@Observable
public final class CatalogViewModel {
    public enum State: Equatable, Sendable {
        case loading
        case loaded
        /// User-facing message; nothing was loaded yet.
        case failed(String)
    }

    public private(set) var state: State = .loading
    public private(set) var catalog: FurnitureCatalog = .empty
    public private(set) var lengthUnit: LengthUnit
    public var query = CatalogQuery()
    /// A problem with a delete, reset or model removal; shown in an alert.
    public private(set) var errorMessage: String?

    @ObservationIgnored private let furniture: FurnitureServices
    @ObservationIgnored private let settingsStore: any SettingsStore
    /// Incremented by every `load`; a load whose number is stale must not touch the state.
    @ObservationIgnored private var loadGeneration = 0

    public init(furniture: FurnitureServices, settingsStore: any SettingsStore) {
        self.furniture = furniture
        self.settingsStore = settingsStore
        self.lengthUnit = settingsStore.load().lengthUnit
    }

    // MARK: Loading

    /// Re-reads the length unit and the catalog. The newest call wins. A catalog that is
    /// already shown stays on screen when a reload fails (the error goes to `errorMessage`).
    public func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        lengthUnit = settingsStore.load().lengthUnit
        if state != .loaded { state = .loading }

        let furniture = self.furniture
        do {
            let loaded = try await BlockingWork.run { try furniture.loadCatalog() }
            guard generation == loadGeneration else { return }
            catalog = loaded
            state = .loaded
        } catch {
            guard generation == loadGeneration else { return }
            let message = CatalogUIMessage.text(for: error)
            if state == .loaded {
                errorMessage = message
            } else {
                state = .failed(message)
            }
        }
    }

    // MARK: Derived data

    /// Items matching the query, grouped into "My furniture", "IKEA" and "Generic".
    public var sections: [CatalogSection] {
        CatalogSections.make(from: query.filter(catalog.items))
    }

    public var hasActiveFilter: Bool {
        query != CatalogQuery()
    }

    /// `true` when the catalog has items but none match the query.
    public var hasNoMatches: Bool {
        state == .loaded && !catalog.isEmpty && sections.isEmpty
    }

    public func origin(of item: FurnitureItem) -> FurnitureCatalog.Origin? {
        catalog.origin(of: item.id)
    }

    public func clearFilters() {
        query = CatalogQuery()
    }

    // MARK: Removing

    /// Only the user's own items and overrides can be removed; a built-in item stays.
    public func canRemove(_ item: FurnitureItem) -> Bool {
        switch origin(of: item) {
        case .user, .userOverride: true
        case .builtIn, nil: false
        }
    }

    /// "Reset to default" for an edited built-in item, "Delete" for the user's own items.
    public func removalTitle(for item: FurnitureItem) -> String {
        origin(of: item) == .userOverride ? "Reset to default" : "Delete"
    }

    public func removalMessage(for item: FurnitureItem) -> String {
        if origin(of: item) == .userOverride {
            return "Your changes to “\(item.name)” are discarded and the original values come back. "
                + "Layouts that use it are not affected."
        }
        return "“\(item.name)” and its 3D model are deleted. Layouts that use it keep a gap "
            + "where it was until you remove it there."
    }

    /// Deletes a user item (and its files) or resets an override, then reloads.
    /// - Returns: `true` when the store accepted the change.
    @discardableResult
    public func remove(_ item: FurnitureItem) async -> Bool {
        guard canRemove(item) else { return false }
        let store = furniture.catalogStore
        let id = item.id
        do {
            try await BlockingWork.run { try store.delete(id: id) }
        } catch {
            errorMessage = CatalogUIMessage.text(for: error)
            return false
        }
        await load()
        return true
    }

    /// Drops the 3D model of an item: saves it without `modelPath` / `thumbnailPath`, then
    /// deletes the files. The catalog is saved first, so it never points at a missing file.
    /// - Returns: the saved item, or `nil` when saving failed.
    public func removeModel(from item: FurnitureItem) async -> FurnitureItem? {
        var updated = item
        updated.modelPath = nil
        updated.thumbnailPath = nil
        let store = furniture.catalogStore
        let id = item.id
        let saved: FurnitureItem
        do {
            let candidate = updated
            saved = try await BlockingWork.run { try store.save(candidate) }
        } catch {
            errorMessage = CatalogUIMessage.text(for: error)
            return nil
        }
        do {
            try await BlockingWork.run { try store.removeFiles(forItemID: id) }
        } catch {
            // The item is already saved without the model; leftover files are harmless.
            errorMessage = CatalogUIMessage.text(for: error)
        }
        await load()
        return saved
    }

    public func dismissError() {
        errorMessage = nil
    }
}

/// User-facing text for errors from the stores and importers.
enum CatalogUIMessage {
    static func text(for error: any Error) -> String {
        if let localized = error as? any LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}

/// Texts for catalog rows and the detail screen, in the user's length unit and locale.
public enum CatalogItemFormat {
    /// `200 × 90 × 80 cm`.
    public static func dimensions(of item: FurnitureItem, unit: LengthUnit, locale: Locale = .current) -> String {
        let parts = [item.widthCm, item.depthCm, item.heightCm].map { number(cm: $0, unit: unit, locale: locale) }
        return "\(parts.joined(separator: " × ")) \(unit.symbol)"
    }

    /// A length given in centimetres, as a number in `unit` (without the unit symbol).
    public static func number(cm: Double, unit: LengthUnit, locale: Locale = .current) -> String {
        let value = cm * unit.unitsPerMeter / FurnitureItem.centimetresPerMetre
        let fractionDigits = Swift.max(unit.displayFractionDigits, 0)
        return value.formatted(
            .number
                .precision(.fractionLength(0...fractionDigits))
                .grouping(.never)
                .locale(locale)
        )
    }

    public static func price(_ price: FurniturePrice, locale: Locale = .current) -> String {
        price.amount.formatted(.currency(code: price.currencyCode).locale(locale))
    }

    /// One sentence for VoiceOver: name, source, size, price and "unverified".
    public static func accessibilityLabel(for item: FurnitureItem, unit: LengthUnit, locale: Locale = .current) -> String {
        var parts = [item.name, item.source.displayName, dimensions(of: item, unit: unit, locale: locale)]
        if let articleNumber = item.articleNumber {
            parts.append("Article \(articleNumber)")
        }
        if let itemPrice = item.price {
            parts.append(price(itemPrice, locale: locale))
        }
        if item.source == .ikea, !item.isVerified {
            parts.append("Unverified")
        }
        return parts.joined(separator: ", ")
    }
}
