import Foundation
import Synchronization
@testable import ScanSpaceKit

// Shared test doubles for the Phase 4 furniture protocols (catalog, layouts, IKEA
// import, model pipeline). Every package's view-model tests use these, so there is one
// fake per protocol. None of them blocks a thread or touches the file system.

/// In-memory `CatalogStoring` with switchable failures and call recording.
final class FurnitureFakeCatalogStore: CatalogStoring {
    struct State {
        var items: [FurnitureItem] = []
        var loadError: CatalogError?
        var saveError: CatalogError?
        var deleteError: CatalogError?
        /// Thrown by `installModel` and `installThumbnail`.
        var installError: CatalogError?
        var loadCount = 0
        var savedItems: [FurnitureItem] = []
        var deletedIDs: [UUID] = []
        var installedModelIDs: [UUID] = []
        var installedThumbnailIDs: [UUID] = []
        var removedFileIDs: [UUID] = []
    }

    let catalogDirectory: URL
    private let state: Mutex<State>

    init(
        items: [FurnitureItem] = [],
        catalogDirectory: URL = URL(filePath: "/furniture-fake-catalog", directoryHint: .isDirectory)
    ) {
        self.catalogDirectory = catalogDirectory
        state = Mutex(State(items: items))
    }

    func update(_ body: (inout State) -> Void) {
        state.withLock { body(&$0) }
    }

    var snapshot: State { state.withLock { $0 } }

    func prepareDirectory() throws {}

    func loadItems() throws -> [FurnitureItem] {
        try state.withLock { state in
            state.loadCount += 1
            if let error = state.loadError { throw error }
            return state.items
        }
    }

    @discardableResult
    func save(_ item: FurnitureItem) throws -> FurnitureItem {
        let stored = try item.validated()
        return try state.withLock { state in
            if let error = state.saveError { throw error }
            state.savedItems.append(stored)
            if let index = state.items.firstIndex(where: { $0.id == stored.id }) {
                state.items[index] = stored
            } else {
                state.items.append(stored)
            }
            return stored
        }
    }

    func delete(id: UUID) throws {
        try state.withLock { state in
            if let error = state.deleteError { throw error }
            state.deletedIDs.append(id)
            state.items.removeAll { $0.id == id }
        }
    }

    func installModel(from sourceURL: URL, forItemID id: UUID) throws -> String {
        try state.withLock { state in
            if let error = state.installError { throw error }
            state.installedModelIDs.append(id)
            return CatalogLayout.modelRelativePath(for: id)
        }
    }

    func installThumbnail(from sourceURL: URL, forItemID id: UUID) throws -> String {
        try state.withLock { state in
            if let error = state.installError { throw error }
            state.installedThumbnailIDs.append(id)
            return CatalogLayout.thumbnailRelativePath(for: id)
        }
    }

    func removeFiles(forItemID id: UUID) throws {
        state.withLock { $0.removedFileIDs.append(id) }
    }
}

/// `BuiltInFurnitureProviding` with a fixed list.
struct FurnitureFakeBuiltInCatalog: BuiltInFurnitureProviding {
    var items: [FurnitureItem] = []

    func builtInItems() -> [FurnitureItem] { items }
}

/// In-memory `LayoutStoring`, keyed by scan folder. Names are trimmed and compared
/// without case; it does not sanitise file names (that is `LayoutFileStore`'s job).
final class FurnitureFakeLayoutStore: LayoutStoring {
    struct State {
        var layouts: [URL: [FurnitureLayout]] = [:]
        var listError: LayoutError?
        var loadError: LayoutError?
        var saveError: LayoutError?
        var deleteError: LayoutError?
        var savedLayouts: [FurnitureLayout] = []
        var deletedNames: [String] = []
    }

    private let state: Mutex<State>

    init(layouts: [URL: [FurnitureLayout]] = [:]) {
        state = Mutex(State(layouts: layouts))
    }

    func update(_ body: (inout State) -> Void) {
        state.withLock { body(&$0) }
    }

    var snapshot: State { state.withLock { $0 } }

    func layoutNames(inScanFolder folder: URL) throws -> [String] {
        try state.withLock { state in
            if let error = state.listError { throw error }
            let names = (state.layouts[folder] ?? []).map(\.name)
            return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
    }

    func loadLayout(named name: String, inScanFolder folder: URL) throws -> FurnitureLayout {
        try state.withLock { state in
            if let error = state.loadError { throw error }
            guard let layout = (state.layouts[folder] ?? []).first(where: { Self.same($0.name, name) }) else {
                throw LayoutError.notFound(name)
            }
            return layout
        }
    }

    func saveLayout(_ layout: FurnitureLayout, inScanFolder folder: URL) throws {
        let name = try Self.normalized(layout.name)
        try state.withLock { state in
            if let error = state.saveError { throw error }
            var stored = layout
            stored.name = name
            state.savedLayouts.append(stored)
            var layouts = state.layouts[folder] ?? []
            if let index = layouts.firstIndex(where: { Self.same($0.name, name) }) {
                layouts[index] = stored
            } else {
                layouts.append(stored)
            }
            state.layouts[folder] = layouts
        }
    }

    func createLayout(named name: String, inScanFolder folder: URL) throws -> FurnitureLayout {
        let normalizedName = try Self.normalized(name)
        try throwIfTaken(normalizedName, inScanFolder: folder, ignoring: nil)
        let layout = FurnitureLayout(name: normalizedName)
        try saveLayout(layout, inScanFolder: folder)
        return layout
    }

    func renameLayout(named name: String, to newName: String, inScanFolder folder: URL) throws -> FurnitureLayout {
        let normalizedName = try Self.normalized(newName)
        try throwIfTaken(normalizedName, inScanFolder: folder, ignoring: name)
        return try state.withLock { state in
            if let error = state.saveError { throw error }
            var layouts = state.layouts[folder] ?? []
            guard let index = layouts.firstIndex(where: { Self.same($0.name, name) }) else {
                throw LayoutError.notFound(name)
            }
            layouts[index].name = normalizedName
            state.layouts[folder] = layouts
            return layouts[index]
        }
    }

    func duplicateLayout(named name: String, as newName: String, inScanFolder folder: URL) throws -> FurnitureLayout {
        let normalizedName = try Self.normalized(newName)
        try throwIfTaken(normalizedName, inScanFolder: folder, ignoring: nil)
        let original = try loadLayout(named: name, inScanFolder: folder)
        let placements = original.placements.map { placement -> FurniturePlacement in
            var copy = placement
            copy.id = UUID()
            return copy
        }
        let copy = FurnitureLayout(name: normalizedName, placements: placements)
        try saveLayout(copy, inScanFolder: folder)
        return copy
    }

    func deleteLayout(named name: String, inScanFolder folder: URL) throws {
        try state.withLock { state in
            if let error = state.deleteError { throw error }
            var layouts = state.layouts[folder] ?? []
            guard let index = layouts.firstIndex(where: { Self.same($0.name, name) }) else {
                throw LayoutError.notFound(name)
            }
            layouts.remove(at: index)
            state.layouts[folder] = layouts
            state.deletedNames.append(name)
        }
    }

    private func throwIfTaken(_ name: String, inScanFolder folder: URL, ignoring current: String?) throws {
        let taken = state.withLock { state in
            (state.layouts[folder] ?? []).contains { layout in
                if let current, Self.same(layout.name, current) { return false }
                return Self.same(layout.name, name)
            }
        }
        if taken { throw LayoutError.nameTaken(name) }
    }

    private static func normalized(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LayoutError.invalidName }
        guard trimmed.count <= LayoutLimits.maxNameLength else {
            throw LayoutError.nameTooLong(maxLength: LayoutLimits.maxNameLength)
        }
        return trimmed
    }

    private static func same(_ lhs: String, _ rhs: String) -> Bool {
        lhs.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(rhs.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }
}

/// `IKEAProductImporting` that returns a prepared result and records the queries.
final class FurnitureFakeProductImporter: IKEAProductImporting {
    struct State {
        var result: Result<IKEAProductDraft, any Error>
        var queries: [IKEAProductQuery] = []
    }

    private let state: Mutex<State>

    init(result: Result<IKEAProductDraft, any Error> = .failure(IKEAImportError.productNotFound)) {
        state = Mutex(State(result: result))
    }

    func setResult(_ result: Result<IKEAProductDraft, any Error>) {
        state.withLock { $0.result = result }
    }

    var queries: [IKEAProductQuery] { state.withLock { $0.queries } }

    func importProduct(_ query: IKEAProductQuery) async throws -> IKEAProductDraft {
        let result = state.withLock { state in
            state.queries.append(query)
            return state.result
        }
        return try result.get()
    }
}

/// `FurnitureModelBuilding` that returns prepared results and records the calls.
/// Without a prepared build result it reports the files `CatalogLayout` would name.
final class FurnitureFakeModelBuilder: FurnitureModelBuilding {
    struct BuildCall: Equatable {
        var request: FurnitureModelRequest
        var itemID: UUID
    }

    struct MeasureCall: Equatable {
        var sourceURL: URL
        var orientation: ModelOrientation
    }

    struct State {
        var measurement: Result<FurnitureModelMeasurement, any Error>
        var buildResult: Result<FurnitureModelResult, any Error>?
        var measureCalls: [MeasureCall] = []
        var buildCalls: [BuildCall] = []
    }

    let supportedFileExtensions: [String]
    private let state: Mutex<State>

    init(
        measurement: FurnitureModelMeasurement = FurnitureModelMeasurement(
            size: FurnitureSize(widthCm: 50, depthCm: 40, heightCm: 30),
            triangleCount: 1_000
        ),
        supportedFileExtensions: [String] = FurnitureModelLimits.importableFileExtensions
    ) {
        self.supportedFileExtensions = supportedFileExtensions
        state = Mutex(State(measurement: .success(measurement)))
    }

    func update(_ body: (inout State) -> Void) {
        state.withLock { body(&$0) }
    }

    var measureCalls: [MeasureCall] { state.withLock { $0.measureCalls } }
    var buildCalls: [BuildCall] { state.withLock { $0.buildCalls } }

    func measure(sourceURL: URL, orientation: ModelOrientation) async throws -> FurnitureModelMeasurement {
        let result = state.withLock { state in
            state.measureCalls.append(MeasureCall(sourceURL: sourceURL, orientation: orientation))
            return state.measurement
        }
        return try result.get()
    }

    func buildModel(
        _ request: FurnitureModelRequest,
        forItemID itemID: UUID
    ) async throws -> FurnitureModelResult {
        let (prepared, measurement) = state.withLock { state in
            state.buildCalls.append(BuildCall(request: request, itemID: itemID))
            return (state.buildResult, state.measurement)
        }
        if let prepared { return try prepared.get() }
        let measured = try measurement.get()
        return FurnitureModelResult(
            modelPath: CatalogLayout.modelRelativePath(for: itemID),
            thumbnailPath: CatalogLayout.thumbnailRelativePath(for: itemID),
            size: request.targetSize ?? measured.size,
            triangleCount: Swift.min(measured.triangleCount, request.triangleBudget),
            wasSimplified: measured.triangleCount > request.triangleBudget
        )
    }
}

/// Fixtures for furniture tests.
enum FurnitureTestSupport {
    /// A valid catalog item; override what the test is about.
    static func item(
        id: UUID = UUID(),
        name: String = "Test sofa",
        category: FurnitureCategory = .sofa,
        widthCm: Double = 200,
        depthCm: Double = 90,
        heightCm: Double = 80,
        front: FurnitureFront = .positiveZ,
        source: FurnitureSource = .generic,
        modelPath: String? = nil,
        articleNumber: String? = nil,
        price: FurniturePrice? = nil,
        isVerified: Bool = false
    ) -> FurnitureItem {
        FurnitureItem(
            id: id,
            name: name,
            category: category,
            widthCm: widthCm,
            depthCm: depthCm,
            heightCm: heightCm,
            front: front,
            source: source,
            modelPath: modelPath,
            articleNumber: articleNumber,
            price: price,
            isVerified: isVerified
        )
    }

    /// `FurnitureServices` made of fakes; pass the ones the test wants to inspect.
    static func services(
        catalogStore: any CatalogStoring = FurnitureFakeCatalogStore(),
        builtInCatalog: any BuiltInFurnitureProviding = FurnitureFakeBuiltInCatalog(),
        layoutStore: any LayoutStoring = FurnitureFakeLayoutStore(),
        productImporter: any IKEAProductImporting = FurnitureFakeProductImporter(),
        modelBuilder: any FurnitureModelBuilding = FurnitureFakeModelBuilder(),
        performance: any PerformanceRecording = NoopPerformanceRecorder(),
        draftStore: any LayoutDraftStoring = DisabledLayoutDraftStore()
    ) -> FurnitureServices {
        FurnitureServices(
            catalogStore: catalogStore,
            builtInCatalog: builtInCatalog,
            layoutStore: layoutStore,
            productImporter: productImporter,
            modelBuilder: modelBuilder,
            performance: performance,
            draftStore: draftStore
        )
    }
}
