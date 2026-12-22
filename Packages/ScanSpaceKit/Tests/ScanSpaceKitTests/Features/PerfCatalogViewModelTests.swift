import Foundation
import Testing
@testable import ScanSpaceKit

/// Phase 7: `CatalogViewModel.sections` is filtered once per catalog or query change
/// (not per access), row texts are made once per item and unit, and loading and filtering
/// are measured.
@MainActor
@Suite("CatalogViewModel memoisation")
struct PerfCatalogViewModelTests {
    let store = FurnitureFakeCatalogStore()
    let settings = InMemorySettingsStore()
    let monitor = PerformanceMonitor()

    let sofa = FurnitureTestSupport.item(name: "Sofa", category: .sofa)
    let bed = FurnitureTestSupport.item(name: "Malm bed", category: .bed, source: .ikea, articleNumber: "123.456.78")
    let shelf = FurnitureTestSupport.item(name: "My shelf", category: .bookshelf, source: .scanned)

    /// - Parameter searchSleep: the debounce timer; `nil` keeps the view model's default.
    func makeViewModel(searchDelay: Duration = .zero, searchSleep: Debouncer.Sleep? = nil) -> CatalogViewModel {
        let services = FurnitureTestSupport.services(
            catalogStore: store,
            builtInCatalog: FurnitureFakeBuiltInCatalog(items: [sofa, bed]),
            performance: monitor
        )
        guard let searchSleep else {
            return CatalogViewModel(
                furniture: services,
                settingsStore: settings,
                searchDelay: searchDelay,
                performance: monitor
            )
        }
        return CatalogViewModel(
            furniture: services,
            settingsStore: settings,
            searchDelay: searchDelay,
            searchSleep: searchSleep,
            performance: monitor
        )
    }

    func loaded(searchDelay: Duration = .zero, searchSleep: Debouncer.Sleep? = nil) async -> CatalogViewModel {
        let shelf = self.shelf
        store.update { $0.items = [shelf] }
        let vm = makeViewModel(searchDelay: searchDelay, searchSleep: searchSleep)
        await vm.load()
        return vm
    }

    var filterCount: Int { PerfVMSupport.spanCount(.catalogFilter, in: monitor) }

    // MARK: Sections

    @Test func sectionsAreFilteredOncePerLoadNotPerAccess() async {
        let vm = await loaded()
        let afterLoad = filterCount

        for _ in 0..<5 { _ = vm.sections; _ = vm.hasNoMatches }

        #expect(afterLoad == 1)
        #expect(filterCount == 1)
        #expect(vm.sections.flatMap(\.items).count == 3)
        #expect(PerfVMSupport.lastCount(.catalogFilter, in: monitor) == 3)
    }

    @Test func sectionsFollowAQueryChangeAtOnce() async {
        let vm = await loaded()

        vm.query.searchText = "malm"

        #expect(vm.sections.flatMap(\.items).map(\.name) == ["Malm bed"])
        #expect(filterCount == 2)
    }

    @Test func settingAnEqualQueryDoesNotFilterAgain() async {
        let vm = await loaded()

        vm.query = CatalogQuery()

        #expect(filterCount == 1)
    }

    @Test func noMatchesIsTrueOnlyForALoadedCatalogWithoutHits() async {
        let vm = await loaded()
        #expect(!vm.hasNoMatches)

        vm.query.searchText = "no such thing"

        #expect(vm.sections.isEmpty)
        #expect(vm.hasNoMatches)
    }

    @Test func clearFiltersRestoresAllSections() async {
        let vm = await loaded()
        vm.query.searchText = "malm"

        vm.clearFilters()

        #expect(vm.sections.flatMap(\.items).count == 3)
    }

    @Test func debouncedSearchFiltersOncePerPause() async {
        let gate = PerfSleepGate()
        let vm = await loaded(searchDelay: .milliseconds(250), searchSleep: gate.sleep)
        vm.searchInput = "m"
        vm.searchInput = "ma"
        vm.searchInput = "mal"
        #expect(filterCount == 1, "typing alone must not filter")

        vm.commitSearch()

        #expect(vm.query.searchText == "mal")
        #expect(filterCount == 2)
        #expect(vm.sections.flatMap(\.items).map(\.name) == ["Malm bed"])
        gate.release()
    }

    @Test func debouncedSearchIsAppliedWhenThePauseEnds() async {
        let gate = PerfSleepGate()
        let vm = await loaded(searchDelay: .milliseconds(250), searchSleep: gate.sleep)
        vm.searchInput = "mal"
        #expect(vm.query.searchText == "")

        gate.release()
        await vm.waitForPendingSearch()

        #expect(vm.query.searchText == "mal")
        #expect(filterCount == 2)
    }

    /// Clearing the filters also drops text that was typed but not applied yet: it must
    /// not come back when its pause ends.
    @Test func clearFiltersDropsAPendingSearch() async {
        let gate = PerfSleepGate()
        let vm = await loaded(searchDelay: .milliseconds(250), searchSleep: gate.sleep)
        vm.searchInput = "mal"
        let beforeClear = filterCount

        vm.clearFilters()
        gate.release()
        await vm.waitForPendingSearch()

        #expect(vm.searchInput == "")
        #expect(vm.query.searchText == "")
        #expect(filterCount == beforeClear, "the query did not change, so nothing is filtered again")
        #expect(vm.sections.flatMap(\.items).count == 3)
    }

    @Test func clearFiltersResetsAnAppliedSearch() async {
        let gate = PerfSleepGate()
        let vm = await loaded(searchDelay: .milliseconds(250), searchSleep: gate.sleep)
        vm.searchInput = "mal"
        vm.commitSearch()
        #expect(vm.sections.flatMap(\.items).count == 1)

        vm.clearFilters()
        gate.release()
        await vm.waitForPendingSearch()

        #expect(vm.searchInput == "")
        #expect(vm.query == CatalogQuery())
        #expect(vm.sections.flatMap(\.items).count == 3)
    }

    // MARK: Measurements

    @Test func loadIsRecordedWithTheItemCount() async {
        _ = await loaded()

        #expect(PerfVMSupport.spanCount(.catalogLoad, in: monitor) == 1)
        #expect(PerfVMSupport.lastCount(.catalogLoad, in: monitor) == 3)
    }

    // MARK: Row texts

    @Test func rowTextMatchesTheFormatter() async {
        let vm = await loaded()

        #expect(vm.rowText(for: bed) == CatalogRowText(item: bed, unit: .cm))
        #expect(vm.rowText(for: bed) == vm.rowText(for: bed))
    }

    @Test func rowTextFollowsTheUnit() async {
        let vm = await loaded()
        let inCentimetres = vm.rowText(for: sofa)

        settings.save(AppSettings(lengthUnit: .mm))
        await vm.load()

        #expect(vm.rowText(for: sofa) == CatalogRowText(item: sofa, unit: .mm))
        #expect(vm.rowText(for: sofa) != inCentimetres)
    }

    @Test func rowTextFollowsAnEditedItem() async {
        let vm = await loaded()
        _ = vm.rowText(for: shelf)
        var wider = shelf
        wider.widthCm = 150

        #expect(vm.rowText(for: wider) == CatalogRowText(item: wider, unit: .cm))
    }
}
