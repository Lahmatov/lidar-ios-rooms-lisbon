import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// `CatalogStoring` whose first `loadItems` blocks until `releaseFirstLoad()` (bounded wait on a GCD
/// thread), later loads return at once. Lets a test finish an older load after a newer one.
final class CatalogUIGatedCatalogStore: CatalogStoring {
    private struct State {
        var loadCount = 0
    }

    private static let gateTimeoutSeconds = 10
    private static let startTimeout: Duration = .seconds(10)
    private static let pollInterval: Duration = .milliseconds(2)

    let catalogDirectory = URL(filePath: "/catalog-ui-gated", directoryHint: .isDirectory)
    private let state = Mutex(State())
    private let gate = DispatchSemaphore(value: 0)
    private let firstItems: [FurnitureItem]
    private let laterItems: [FurnitureItem]

    init(firstItems: [FurnitureItem], laterItems: [FurnitureItem]) {
        self.firstItems = firstItems
        self.laterItems = laterItems
    }

    var loadCount: Int { state.withLock { $0.loadCount } }

    func releaseFirstLoad() { gate.signal() }

    /// `true` once the first load is running; `false` after the timeout.
    func waitUntilFirstLoadStarted() async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: Self.startTimeout)
        while clock.now < deadline {
            if loadCount > 0 { return true }
            try? await Task.sleep(for: Self.pollInterval)
        }
        return loadCount > 0
    }

    func prepareDirectory() throws {}

    func loadItems() throws -> [FurnitureItem] {
        let number = state.withLock { state -> Int in
            state.loadCount += 1
            return state.loadCount
        }
        if number == 1 {
            _ = gate.wait(timeout: .now() + .seconds(Self.gateTimeoutSeconds))
            return firstItems
        }
        return laterItems
    }

    func save(_ item: FurnitureItem) throws -> FurnitureItem { item }
    func delete(id: UUID) throws {}
    func installModel(from sourceURL: URL, forItemID id: UUID) throws -> String { "" }
    func installThumbnail(from sourceURL: URL, forItemID id: UUID) throws -> String { "" }
    func removeFiles(forItemID id: UUID) throws {}
}

@MainActor
@Suite("CatalogViewModel")
struct CatalogViewModelTests {
    static let posix = Locale(identifier: "en_US_POSIX")

    let store = FurnitureFakeCatalogStore()
    let settings = InMemorySettingsStore()

    static let builtInSofa = FurnitureTestSupport.item(
        id: FurnitureItem.stableID(namespace: FurnitureItem.genericNamespace, index: 1),
        name: "Sofa", category: .sofa
    )
    static let ikeaBed = FurnitureTestSupport.item(
        id: FurnitureItem.stableID(namespace: FurnitureItem.ikeaStarterNamespace, index: 1),
        name: "Malm bed", category: .bed, source: .ikea, articleNumber: "123.456.78"
    )

    func makeViewModel(builtIn: [FurnitureItem] = [CatalogViewModelTests.builtInSofa, CatalogViewModelTests.ikeaBed]) -> CatalogViewModel {
        let services = FurnitureTestSupport.services(
            catalogStore: store, builtInCatalog: FurnitureFakeBuiltInCatalog(items: builtIn)
        )
        return CatalogViewModel(furniture: services, settingsStore: settings)
    }

    // MARK: Loading

    @Test func startsLoading() {
        #expect(makeViewModel().state == .loading)
    }

    @Test func loadMergesUserItemsAndBuiltIns() async {
        let mine = FurnitureTestSupport.item(name: "My shelf", category: .bookshelf, source: .scanned)
        store.update { $0.items = [mine] }
        let vm = makeViewModel()
        await vm.load()

        #expect(vm.state == .loaded)
        #expect(vm.catalog.items.map(\.name) == ["My shelf", "Sofa", "Malm bed"])
        #expect(vm.origin(of: mine) == .user)
        #expect(vm.origin(of: Self.ikeaBed) == .builtIn)
    }

    @Test func loadFailureShowsMessage() async {
        store.update { $0.loadError = .unreadable("broken") }
        let vm = makeViewModel()
        await vm.load()

        guard case .failed(let message) = vm.state else {
            Issue.record("expected failed, got \(vm.state)")
            return
        }
        #expect(!message.isEmpty)
        #expect(vm.catalog.isEmpty)
    }

    @Test func failedReloadKeepsLoadedCatalog() async {
        let vm = makeViewModel()
        await vm.load()
        store.update { $0.loadError = .unreadable("broken") }
        await vm.load()

        #expect(vm.state == .loaded)
        #expect(vm.catalog.items.count == 2)
        #expect(vm.errorMessage != nil)
    }

    @Test func readsLengthUnitFromSettings() async {
        settings.save(AppSettings(lengthUnit: .mm))
        let vm = makeViewModel()
        #expect(vm.lengthUnit == .mm)
        settings.save(AppSettings(lengthUnit: .cm))
        await vm.load()
        #expect(vm.lengthUnit == .cm)
    }

    @Test func staleLoadIsIgnored() async {
        let old = FurnitureTestSupport.item(name: "Old")
        let fresh = FurnitureTestSupport.item(name: "Fresh")
        let gated = CatalogUIGatedCatalogStore(firstItems: [old], laterItems: [fresh])
        let services = FurnitureTestSupport.services(catalogStore: gated)
        let vm = CatalogViewModel(furniture: services, settingsStore: settings)

        let first = Task { await vm.load() }
        let started = await gated.waitUntilFirstLoadStarted()
        #expect(started)
        await vm.load()
        gated.releaseFirstLoad()
        await first.value

        #expect(vm.catalog.items.map(\.name) == ["Fresh"])
    }

    // MARK: Search, filter, sections

    @Test func sectionsGroupBySource() async {
        let mine = FurnitureTestSupport.item(name: "Scanned chair", category: .chair, source: .roomplan)
        store.update { $0.items = [mine] }
        let vm = makeViewModel()
        await vm.load()

        #expect(vm.sections.map(\.kind) == [.myFurniture, .ikea, .generic])
    }

    @Test func searchFiltersByNameAndArticleNumber() async {
        let vm = makeViewModel()
        await vm.load()

        vm.query.searchText = "malm"
        #expect(vm.sections.flatMap(\.items).map(\.name) == ["Malm bed"])
        vm.query.searchText = "12345678"
        #expect(vm.sections.flatMap(\.items).map(\.name) == ["Malm bed"])
        #expect(vm.hasActiveFilter)
    }

    @Test func categoryAndSourceFiltersCombine() async {
        let vm = makeViewModel()
        await vm.load()

        vm.query.category = .sofa
        #expect(vm.sections.flatMap(\.items).map(\.name) == ["Sofa"])
        vm.query.source = .ikea
        #expect(vm.sections.isEmpty)
        #expect(vm.hasNoMatches)
        vm.clearFilters()
        #expect(!vm.hasActiveFilter)
        #expect(vm.sections.flatMap(\.items).count == 2)
    }

    @Test func emptyCatalogIsNotReportedAsNoMatches() async {
        let vm = makeViewModel(builtIn: [])
        await vm.load()
        #expect(!vm.hasNoMatches)
        #expect(vm.sections.isEmpty)
    }

    // MARK: Delete and reset

    @Test func deletesUserItemAndReloads() async {
        let mine = FurnitureTestSupport.item(name: "Mine", source: .scanned)
        store.update { $0.items = [mine] }
        let vm = makeViewModel()
        await vm.load()

        #expect(vm.removalTitle(for: mine) == "Delete")
        let removed = await vm.remove(mine)

        #expect(removed)
        #expect(store.snapshot.deletedIDs == [mine.id])
        #expect(vm.catalog.item(id: mine.id) == nil)
    }

    @Test func removingOverrideRestoresBuiltIn() async {
        var edited = Self.builtInSofa
        edited.name = "My sofa"
        store.update { $0.items = [edited] }
        let vm = makeViewModel()
        await vm.load()

        #expect(vm.origin(of: edited) == .userOverride)
        #expect(vm.removalTitle(for: edited) == "Reset to default")
        await vm.remove(edited)

        #expect(vm.catalog.item(id: edited.id)?.name == "Sofa")
        #expect(vm.origin(of: edited) == .builtIn)
    }

    @Test func builtInItemCannotBeRemoved() async {
        let vm = makeViewModel()
        await vm.load()

        #expect(!vm.canRemove(Self.builtInSofa))
        let removed = await vm.remove(Self.builtInSofa)
        #expect(!removed)
        #expect(store.snapshot.deletedIDs.isEmpty)
    }

    @Test func deleteFailureSurfacesMessageAndKeepsItem() async {
        let mine = FurnitureTestSupport.item(name: "Mine", source: .scanned)
        store.update { $0.items = [mine]; $0.deleteError = .writeFailed("disk full") }
        let vm = makeViewModel()
        await vm.load()
        let removed = await vm.remove(mine)

        #expect(!removed)
        #expect(vm.errorMessage != nil)
        #expect(vm.catalog.item(id: mine.id) != nil)
        vm.dismissError()
        #expect(vm.errorMessage == nil)
    }

    // MARK: Remove model

    @Test func removeModelClearsPathsSavesThenDeletesFiles() async {
        var item = FurnitureTestSupport.item(name: "Scanned", source: .scanned, modelPath: "x/model.usdz")
        item.thumbnailPath = "x/thumbnail.jpg"
        store.update { $0.items = [item] }
        let vm = makeViewModel()
        await vm.load()

        let saved = await vm.removeModel(from: item)

        #expect(saved?.modelPath == nil)
        #expect(saved?.thumbnailPath == nil)
        #expect(store.snapshot.savedItems.last?.modelPath == nil)
        #expect(store.snapshot.removedFileIDs == [item.id])
    }

    @Test func removeModelSaveFailureKeepsFiles() async {
        let item = FurnitureTestSupport.item(source: .scanned, modelPath: "x/model.usdz")
        store.update { $0.items = [item]; $0.saveError = .writeFailed("disk full") }
        let vm = makeViewModel()
        await vm.load()

        let saved = await vm.removeModel(from: item)
        #expect(saved == nil)
        #expect(store.snapshot.removedFileIDs.isEmpty)
        #expect(vm.errorMessage != nil)
    }

    // MARK: Formatting

    @Test func dimensionsUseTheSettingsUnit() {
        let item = FurnitureTestSupport.item(widthCm: 62.5, depthCm: 90, heightCm: 80)
        #expect(CatalogItemFormat.dimensions(of: item, unit: .cm, locale: Self.posix) == "62.5 × 90 × 80 cm")
        #expect(CatalogItemFormat.dimensions(of: item, unit: .mm, locale: Self.posix) == "625 × 900 × 800 mm")
    }

    @Test func accessibilityLabelNamesSourceSizePriceAndUnverified() {
        let price = FurniturePrice(amount: 199, currencyCode: "EUR")
        let item = FurnitureTestSupport.item(
            name: "Malm", source: .ikea, articleNumber: "123.456.78", price: price, isVerified: false
        )
        let label = CatalogItemFormat.accessibilityLabel(for: item, unit: .cm, locale: Self.posix)
        #expect(label.contains("Malm"))
        #expect(label.contains("IKEA"))
        #expect(label.contains("200 × 90 × 80 cm"))
        #expect(label.contains("123.456.78"))
        #expect(label.contains("Unverified"))
        #expect(label.contains("199"))
    }
}
