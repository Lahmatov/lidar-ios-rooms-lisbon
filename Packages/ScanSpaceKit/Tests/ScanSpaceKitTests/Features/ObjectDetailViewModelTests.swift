import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("ObjectDetailViewModel")
struct ObjectDetailViewModelTests {
    static let posix = Locale(identifier: "en_US_POSIX")

    let scan = ScanMeta.fixture("Mug")
    let store = FakeScanStore()
    let loader = FakeMeshLoader()
    let settings = InMemorySettingsStore()

    func makeViewModel(
        existing: Set<String> = [],
        loader: FakeMeshLoader? = nil
    ) -> ObjectDetailViewModel {
        ObjectDetailViewModel(
            scan: scan,
            store: store,
            loader: loader ?? self.loader,
            settingsStore: settings,
            locale: Self.posix,
            fileExists: { existing.contains($0.lastPathComponent) }
        )
    }

    @Test func loadsModelWhenUSDZExists() async {
        let vm = makeViewModel(existing: ["model.usdz"])
        await vm.load()

        let modelURL = ObjectScanLayout.modelURL(in: store.folderURL(id: scan.id, kind: .object))
        #expect(loader.loadedURLs == [modelURL])
        #expect(vm.state == .loaded(.usdz(modelURL)))
        #expect(vm.mesh != nil)
        #expect(abs((vm.dimensions?.size.y ?? 0) - 0.05) < 0.0001)
    }

    struct UnitCase: Sendable {
        var unit: LengthUnit
        var expected: String
    }

    @Test(arguments: [UnitCase(unit: .cm, expected: "5.0 cm"), UnitCase(unit: .mm, expected: "50 mm")])
    func formatsDimensionsInSettingsUnit(_ testCase: UnitCase) async {
        settings.save(AppSettings(lengthUnit: testCase.unit))
        let vm = makeViewModel(existing: ["model.usdz"])
        await vm.load()

        let dimensions = vm.formattedDimensions
        #expect(dimensions?.width == testCase.expected)
        #expect(dimensions?.depth == testCase.expected)
        #expect(dimensions?.height == testCase.expected)
    }

    @Test func heightIsYAndDepthIsZ() async {
        let box = Mesh.cube(edge: 1).transformedForTest(scale: SIMD3<Float>(0.1, 0.3, 0.2))
        let vm = makeViewModel(existing: ["model.usdz"], loader: FakeMeshLoader(result: .success(box)))
        await vm.load()
        #expect(vm.formattedDimensions?.width == "10.0 cm")
        #expect(vm.formattedDimensions?.height == "30.0 cm")
        #expect(vm.formattedDimensions?.depth == "20.0 cm")
    }

    @Test func settingsUnitChangeIsPickedUpOnLoad() async {
        let vm = makeViewModel(existing: ["model.usdz"])
        await vm.load()
        #expect(vm.formattedDimensions?.width == "5.0 cm")

        settings.save(AppSettings(lengthUnit: .mm))
        await vm.load()
        #expect(vm.lengthUnit == .mm)
        #expect(vm.formattedDimensions?.width == "50 mm")
    }

    @Test(arguments: [true, false])
    func missingModel(hasImages: Bool) async {
        let vm = makeViewModel(existing: hasImages ? ["Images"] : [])
        await vm.load()
        #expect(vm.state == .missing(hasImages: hasImages))
        #expect(vm.mesh == nil)
        #expect(vm.formattedDimensions == nil)
        #expect(loader.loadedURLs.isEmpty)
    }

    @Test func loaderErrorBecomesFailedState() async {
        let failing = FakeMeshLoader(result: .failure(.loadFailed("boom")))
        let vm = makeViewModel(existing: ["model.usdz"], loader: failing)
        await vm.load()
        #expect(vm.state == .failed(MeshError.loadFailed("boom").errorDescription ?? ""))
        #expect(vm.mesh == nil)
    }

    @Test func emptyMeshShowsEmptyMessage() async {
        let vm = makeViewModel(existing: ["model.usdz"], loader: FakeMeshLoader(result: .failure(.empty)))
        await vm.load()
        #expect(vm.state == .failed(MeshError.empty.errorDescription ?? ""))
        #expect(vm.mesh == nil)
    }

    @Test func reloadAfterModelWasDeletedShowsMissing() async {
        let files = MutableFileSet(["model.usdz", "Images"])
        let vm = ObjectDetailViewModel(
            scan: scan,
            store: store,
            loader: loader,
            settingsStore: settings,
            locale: Self.posix,
            fileExists: { files.contains($0.lastPathComponent) }
        )
        await vm.load()
        #expect(vm.mesh != nil)

        files.remove("model.usdz")
        await vm.load()
        #expect(vm.state == .missing(hasImages: true))
        #expect(vm.mesh == nil)
        #expect(vm.formattedDimensions == nil)
    }

    @Test func reloadFailureClearsThePreviousMesh() async {
        let vm = makeViewModel(existing: ["model.usdz"])
        await vm.load()
        #expect(vm.mesh != nil)

        loader.setResult(.failure(.loadFailed("corrupt")))
        await vm.load()
        #expect(vm.state == .failed(MeshError.loadFailed("corrupt").errorDescription ?? ""))
        #expect(vm.mesh == nil)
        #expect(vm.formattedDimensions == nil)
    }

    @Test func sampleCube() {
        let vm = makeViewModel()
        vm.useSampleCube()
        #expect(vm.state == .loaded(.sampleCube))
        #expect(vm.mesh == Mesh.cube(edge: 0.05))
        #expect(vm.formattedDimensions?.height == "5.0 cm")
    }

    @Test func scanDidChangeReplacesScan() {
        let vm = makeViewModel()
        var changed = scan
        changed.files = ["model.usdz"]
        vm.scanDidChange(changed)
        #expect(vm.scan.files == ["model.usdz"])
    }

    @Test func exportViewModelRequiresMesh() async {
        let vm = makeViewModel(existing: ["model.usdz"])
        #expect(vm.makeExportViewModel(exporter: FakeMeshExporter()) == nil)
        await vm.load()
        #expect(vm.makeExportViewModel(exporter: FakeMeshExporter()) != nil)
    }
}

/// File names that `fileExists` reports, changeable between loads.
private final class MutableFileSet: Sendable {
    private let names: Mutex<Set<String>>

    init(_ names: Set<String>) {
        self.names = Mutex(names)
    }

    func contains(_ name: String) -> Bool { names.withLock { $0.contains(name) } }
    func remove(_ name: String) { names.withLock { _ = $0.remove(name) } }
}

private extension Mesh {
    /// Non-uniform scale, test helper only.
    func transformedForTest(scale: SIMD3<Float>) -> Mesh {
        Mesh(positions: positions.map { $0 * scale }, normals: [], indices: indices)
    }
}
