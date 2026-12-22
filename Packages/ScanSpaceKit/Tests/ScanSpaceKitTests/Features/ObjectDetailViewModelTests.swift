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
            fileExists: { existing.contains($0.lastPathComponent) },
            containsPhotos: { existing.contains($0.lastPathComponent) }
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

    /// The capture creates `Images/` before the first photo.
    @Test func anEmptyImagesFolderDoesNotCountAsPhotos() async throws {
        let temporary = try TemporaryDirectory()
        let images = ObjectScanLayout.imagesDirectory(in: temporary.url)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        let vm = ObjectDetailViewModel(
            scan: scan,
            store: store,
            loader: loader,
            settingsStore: settings,
            locale: Self.posix,
            fileExists: { $0.lastPathComponent == "Images" },
            containsPhotos: { _ in ObjectScanLayout.containsPhotos(in: images) }
        )

        await vm.load()
        #expect(vm.state == .missing(hasImages: false))
    }

    @Test(arguments: [true, false])
    func aLoadedModelCanBeRebuiltOnlyFromPhotos(hasPhotos: Bool) async {
        let vm = makeViewModel(existing: hasPhotos ? ["model.usdz", "Images"] : ["model.usdz"])
        #expect(!vm.canRebuildModel, "Nothing is known before loading")
        await vm.load()
        #expect(vm.canRebuildModel == hasPhotos)

        vm.useSampleCube()
        #expect(!vm.canRebuildModel)
    }

    @Test func anUnreadableModelCanBeRebuilt() async {
        let failing = FakeMeshLoader(result: .failure(.loadFailed("boom")))
        let vm = makeViewModel(existing: ["model.usdz", "Images"], loader: failing)
        await vm.load()
        guard case .failed = vm.state else {
            Issue.record("expected failed, got \(vm.state)")
            return
        }
        #expect(vm.canRebuildModel)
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
            fileExists: { files.contains($0.lastPathComponent) },
            containsPhotos: { files.contains($0.lastPathComponent) }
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

    @Test func overlappingLoadsKeepLatestResult() async {
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let gated = GatedSequenceLoader(
            meshes: [.cube(edge: 0.05), .cube(edge: 0.10)],
            gatedCalls: [1],
            gate: gate
        )
        let vm = ObjectDetailViewModel(
            scan: scan,
            store: store,
            loader: gated,
            settingsStore: settings,
            locale: Self.posix,
            fileExists: { $0.lastPathComponent == "model.usdz" }
        )
        let older = Task { await vm.load() }
        for _ in 0..<10_000 where gated.callCount < 1 { await Task.yield() }
        #expect(gated.callCount == 1)

        await vm.load() // newer load finishes first
        #expect(abs((vm.dimensions?.size.y ?? 0) - 0.10) < 0.0001)

        gate.signal() // now the older load finishes
        await older.value
        #expect(abs((vm.dimensions?.size.y ?? 0) - 0.10) < 0.0001)
        #expect(vm.state == .loaded(.usdz(ObjectScanLayout.modelURL(in: store.folderURL(id: scan.id, kind: .object)))))
    }

    @Test func reloadKeepsLoadedStateUnlessForced() async {
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let gated = GatedSequenceLoader(
            meshes: [.cube(edge: 0.05), .cube(edge: 0.05), .cube(edge: 0.05)],
            gatedCalls: [2, 3],
            gate: gate
        )
        let vm = ObjectDetailViewModel(
            scan: scan,
            store: store,
            loader: gated,
            settingsStore: settings,
            locale: Self.posix,
            fileExists: { $0.lastPathComponent == "model.usdz" }
        )
        await vm.load()
        guard case .loaded = vm.state else {
            Issue.record("expected loaded, got \(vm.state)")
            return
        }

        let soft = Task { await vm.load() }
        for _ in 0..<500 where gated.callCount < 2 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(gated.callCount == 2)
        guard case .loaded = vm.state else {
            Issue.record("expected loaded during soft reload, got \(vm.state)")
            return
        }
        gate.signal()
        await soft.value

        let forced = Task { await vm.load(force: true) }
        for _ in 0..<500 where gated.callCount < 3 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(gated.callCount == 3)
        #expect(vm.state == .loading)
        gate.signal()
        await forced.value
        guard case .loaded = vm.state else {
            Issue.record("expected loaded after forced reload, got \(vm.state)")
            return
        }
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

/// Returns `meshes[callIndex]` per call; calls listed in `gatedCalls` (1-based) block on `gate`
/// first. Runs inside the view model's detached task, never on the main actor.
// NOTE: `@unchecked` only in case `DispatchSemaphore` is not marked `Sendable` in the SDK; it is thread-safe.
private final class GatedSequenceLoader: MeshLoading, @unchecked Sendable {
    private let meshes: [Mesh]
    private let gatedCalls: Set<Int>
    private let gate: DispatchSemaphore
    private let calls = Mutex(0)

    init(meshes: [Mesh], gatedCalls: Set<Int>, gate: DispatchSemaphore) {
        self.meshes = meshes
        self.gatedCalls = gatedCalls
        self.gate = gate
    }

    var callCount: Int { calls.withLock { $0 } }

    func loadMesh(from url: URL) throws -> Mesh {
        let call = calls.withLock { count -> Int in
            count += 1
            return count
        }
        if gatedCalls.contains(call) { _ = gate.wait(timeout: .now() + 10) } // bounded, never hangs the run
        guard call - 1 < meshes.count else { throw MeshError.empty }
        return meshes[call - 1]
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
