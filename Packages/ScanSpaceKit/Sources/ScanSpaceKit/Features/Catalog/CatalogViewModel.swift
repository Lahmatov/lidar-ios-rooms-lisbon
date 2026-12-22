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
    public private(set) var catalog: FurnitureCatalog = .empty {
        didSet {
            refreshSections()
            pruneRowTexts()
        }
    }
    public private(set) var lengthUnit: LengthUnit
    /// Applied at once (synchronously); `sections` follows in the same call.
    public var query = CatalogQuery() {
        didSet {
            guard query != oldValue else { return }
            refreshSections()
        }
    }
    /// Items matching the query, grouped into "My furniture", "IKEA" and "Generic".
    /// Stored (Phase 7): filtered once per catalog or query change, not on every access.
    public private(set) var sections: [CatalogSection] = []
    /// The search field's text (Phase 7). Typing is debounced: `query.searchText` follows
    /// `searchDelay` after the last keystroke, so the list is filtered once per pause, not
    /// once per character. Bind the search field to this, not to `query.searchText`.
    public var searchInput = "" {
        didSet {
            guard searchInput != oldValue else { return }
            let text = searchInput
            searchDebouncer.schedule { [weak self] in
                guard let self, self.query.searchText != text else { return }
                self.query.searchText = text
            }
        }
    }
    /// A problem with a delete, reset or model removal; shown in an alert.
    public private(set) var errorMessage: String?

    @ObservationIgnored private let furniture: FurnitureServices
    @ObservationIgnored private let settingsStore: any SettingsStore
    /// Incremented by every `load`; a load whose number is stale must not touch the state.
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private let searchDebouncer: Debouncer
    @ObservationIgnored private let performance: any PerformanceRecording
    /// Row texts by item id, valid for the item value and unit they were made for.
    @ObservationIgnored private var rowTexts: [UUID: CachedRowText] = [:]

    private struct CachedRowText {
        var item: FurnitureItem
        var unit: LengthUnit
        var text: CatalogRowText
    }

    /// Row texts kept beyond the catalog's own items (picker previews, deleted items)
    /// before the cache is emptied.
    static let extraRowTextLimit = 256

    /// Pause after the last keystroke before the list is filtered.
    public static let defaultSearchDelay: Duration = .milliseconds(250)

    public init(
        furniture: FurnitureServices,
        settingsStore: any SettingsStore,
        searchDelay: Duration = CatalogViewModel.defaultSearchDelay,
        searchSleep: @escaping Debouncer.Sleep = { duration in _ = try? await Task.sleep(for: duration) },
        performance: any PerformanceRecording = PerformanceMonitor.shared
    ) {
        self.furniture = furniture
        self.settingsStore = settingsStore
        self.lengthUnit = settingsStore.load().lengthUnit
        self.searchDebouncer = Debouncer(delay: searchDelay, sleep: searchSleep)
        self.performance = performance
    }

    /// Applies a pending search text now (the search field was submitted).
    public func commitSearch() {
        searchDebouncer.flush()
    }

    /// Suspends until a pending search text was applied (tests).
    public func waitForPendingSearch() async {
        await searchDebouncer.waitForTimer()
    }

    // MARK: Loading

    /// Re-reads the length unit and the catalog. The newest call wins. A catalog that is
    /// already shown stays on screen when a reload fails (the error goes to `errorMessage`).
    public func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        let unit = settingsStore.load().lengthUnit
        if unit != lengthUnit { lengthUnit = unit }
        // The locale may have changed while the app was in the background.
        rowTexts.removeAll()
        if state != .loaded { state = .loading }

        let furniture = self.furniture
        do {
            let loaded = try await BlockingWork.run { try furniture.loadCatalog() }
            guard generation == loadGeneration else { return }
            if loaded != catalog { catalog = loaded }
            if state != .loaded { state = .loaded }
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

    public var hasActiveFilter: Bool {
        query != CatalogQuery()
    }

    /// `true` when the catalog has items but none match the query. Cheap: reads the
    /// stored `sections`.
    public var hasNoMatches: Bool {
        state == .loaded && !catalog.isEmpty && sections.isEmpty
    }

    /// The texts of a list row, in the current unit and locale. Rows read this instead of
    /// formatting in their `body` (Phase 7); made once per item value and unit.
    public func rowText(for item: FurnitureItem) -> CatalogRowText {
        if let cached = rowTexts[item.id], cached.unit == lengthUnit, cached.item == item {
            return cached.text
        }
        let text = CatalogRowText(item: item, unit: lengthUnit)
        if rowTexts.count >= catalog.items.count + Self.extraRowTextLimit { rowTexts.removeAll() }
        rowTexts[item.id] = CachedRowText(item: item, unit: lengthUnit, text: text)
        return text
    }

    /// Filters and groups the catalog for the current query (`.catalogFilter`).
    private func refreshSections() {
        let items = catalog.items
        let query = self.query
        let made = performance.measure(.catalogFilter, count: items.count) {
            CatalogSections.make(from: query.filter(items))
        }
        if made != sections { sections = made }
    }

    /// Forgets row texts of items that left the catalog.
    private func pruneRowTexts() {
        guard !rowTexts.isEmpty else { return }
        rowTexts = rowTexts.filter { catalog.item(id: $0.key) != nil }
    }

    public func origin(of item: FurnitureItem) -> FurnitureCatalog.Origin? {
        catalog.origin(of: item.id)
    }

    public func clearFilters() {
        searchDebouncer.cancel()
        query = CatalogQuery()
        if !searchInput.isEmpty { searchInput = "" }
        searchDebouncer.cancel()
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

/// The formatted texts of one catalog row (Phase 7): made once per item and unit, not in
/// every `body` evaluation.
public struct CatalogRowText: Equatable, Sendable {
    /// `200 × 90 × 80 cm`.
    public let dimensions: String
    /// The formatted price, when the item has one.
    public let price: String?
    /// One sentence for VoiceOver (`CatalogItemFormat.accessibilityLabel`).
    public let accessibilityLabel: String

    public init(item: FurnitureItem, unit: LengthUnit, locale: Locale = .current) {
        dimensions = CatalogItemFormat.dimensions(of: item, unit: unit, locale: locale)
        price = item.price.map { CatalogItemFormat.price($0, locale: locale) }
        accessibilityLabel = CatalogItemFormat.accessibilityLabel(for: item, unit: unit, locale: locale)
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
