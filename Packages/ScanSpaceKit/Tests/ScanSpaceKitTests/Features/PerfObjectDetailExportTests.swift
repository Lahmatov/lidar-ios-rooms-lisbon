import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// Phase 7: loading a mesh, measuring it and exporting it run off the main actor; the
/// bounding box is computed once per load (the detail screen read it twice per `body`,
/// each a pass over every vertex) and handed to the export sheet; both are measured.
@MainActor
@Suite("Object detail and export off the main actor")
struct PerfObjectDetailExportTests {
    static let posix = Locale(identifier: "en_US_POSIX")

    let scan = ScanMeta.fixture("Mug")
    let store = FakeScanStore(scans: [])
    let settings = InMemorySettingsStore()
    let monitor = PerformanceMonitor()
    let loader = PerfThreadMeshLoader(mesh: Mesh.cube(edge: 0.05))

    func makeDetail(existing: Set<String> = ["model.usdz"], log: PerfVMThreadLog = PerfVMThreadLog()) -> ObjectDetailViewModel {
        ObjectDetailViewModel(
            scan: scan,
            store: store,
            loader: loader,
            settingsStore: settings,
            locale: Self.posix,
            fileExists: { url in
                log.record()
                return existing.contains(url.lastPathComponent)
            },
            performance: monitor
        )
    }

    // MARK: Loading

    @Test func meshAndFileChecksLoadOffTheMainThread() async {
        let log = PerfVMThreadLog()
        let vm = makeDetail(log: log)

        await vm.load()

        #expect(loader.calledOnMainThread == [false])
        #expect(!log.entries.isEmpty)
        #expect(!log.entries.contains(true))
    }

    @Test func dimensionsAreStoredWithTheMesh() async throws {
        let vm = makeDetail()

        await vm.load()

        let mesh = try #require(vm.mesh)
        #expect(vm.dimensions == mesh.boundingBox)
        #expect(vm.formattedDimensions != nil)
    }

    /// A reload that no longer finds the model must clear what the first load stored.
    @Test func reloadWithoutAModelClearsMeshAndDimensions() async {
        let files = PerfVMFileSet(["model.usdz"])
        let vm = ObjectDetailViewModel(
            scan: scan,
            store: store,
            loader: loader,
            settingsStore: settings,
            locale: Self.posix,
            fileExists: { files.contains($0.lastPathComponent) },
            performance: monitor
        )
        await vm.load()
        #expect(vm.mesh != nil)
        #expect(vm.dimensions != nil)

        files.remove("model.usdz")
        await vm.load()

        #expect(vm.state == .missing(hasImages: false))
        #expect(vm.mesh == nil)
        #expect(vm.dimensions == nil)
    }

    @Test func sampleCubeHasDimensions() {
        let vm = makeDetail()

        vm.useSampleCube()

        #expect(vm.dimensions == Mesh.cube(edge: 0.05).boundingBox)
    }

    @Test func meshLoadIsRecordedWithTheVertexCount() async {
        let vm = makeDetail()

        await vm.load()

        #expect(PerfVMSupport.spanCount(.meshLoad, in: monitor) == 1)
        #expect(PerfVMSupport.lastCount(.meshLoad, in: monitor) == Mesh.cube(edge: 0.05).positions.count)
    }

    @Test func aLoadCancelledBeforeItStartsReadsNothing() async {
        let vm = makeDetail()

        let task = Task { await vm.load() }
        task.cancel()
        await task.value

        #expect(loader.calledOnMainThread.isEmpty)
        #expect(vm.state == .loading)
    }

    @Test func exportSheetGetsTheMeasuredSize() async throws {
        let vm = makeDetail()
        await vm.load()

        let export = try #require(vm.makeExportViewModel(exporter: FakeMeshExporter()))
        let direct = ExportViewModel(
            scan: scan, mesh: Mesh.cube(edge: 0.05), store: store, exporter: FakeMeshExporter(),
            lengthUnit: .cm, locale: Self.posix
        )

        #expect(export.previewSize == direct.previewSize)
        #expect(export.flatBaseRange == direct.flatBaseRange)
    }

    /// The export sheet gets the size of the referenced vertices (what an export
    /// measures), not the bounding box of every vertex that `dimensions` shows.
    @Test func exportSheetGetsTheSizeOfReferencedVerticesOnly() async throws {
        var mesh = Mesh.cube(edge: 0.05)
        mesh.positions.append(SIMD3<Float>(9, 9, 9))
        if !mesh.normals.isEmpty { mesh.normals.append(Mesh.up) }
        let vm = ObjectDetailViewModel(
            scan: scan,
            store: store,
            loader: PerfThreadMeshLoader(mesh: mesh),
            settingsStore: settings,
            locale: Self.posix,
            fileExists: { _ in true },
            performance: monitor
        )
        await vm.load()

        let export = try #require(vm.makeExportViewModel(exporter: FakeMeshExporter()))
        let cube = ExportViewModel(
            scan: scan, mesh: Mesh.cube(edge: 0.05), store: store, exporter: FakeMeshExporter(),
            lengthUnit: .cm, locale: Self.posix
        )

        #expect(export.previewSize == cube.previewSize)
        let shownSize = try #require(vm.dimensions?.size)
        #expect(shownSize.x > 1, "the stray vertex is part of the shown bounding box")
    }

    // MARK: Export

    func makeExport(exporter: PerfThreadMeshExporter, modelSize: SIMD3<Float>? = nil) -> ExportViewModel {
        ExportViewModel(
            scan: scan,
            mesh: .cube(edge: 0.05),
            store: FakeScanStore(scans: [scan]),
            exporter: exporter,
            lengthUnit: .mm,
            locale: Self.posix,
            modelSize: modelSize,
            performance: monitor
        )
    }

    @Test func exportRunsOffTheMainThreadAndIsRecorded() async {
        let exporter = PerfThreadMeshExporter()
        let vm = makeExport(exporter: exporter)

        await vm.export()

        guard case .exported = vm.state else {
            Issue.record("expected exported, got \(vm.state)")
            return
        }
        #expect(exporter.calledOnMainThread == [false])
        #expect(vm.updatedScan != nil)
        #expect(PerfVMSupport.spanCount(.meshExport, in: monitor) == 1)
    }

    @Test func givenModelSizeIsUsedForThePreview() {
        let vm = makeExport(exporter: PerfThreadMeshExporter(), modelSize: SIMD3<Float>(0.1, 0.2, 0.3))

        let expected = SIMD3<Float>(100, 300, 200)
        let difference = vm.previewSize - expected
        #expect(abs(difference.x) < 0.01 && abs(difference.y) < 0.01 && abs(difference.z) < 0.01)
    }
}

/// The files a fake `fileExists` reports; a test removes one between two loads.
final class PerfVMFileSet: Sendable {
    private let names: Mutex<Set<String>>

    init(_ names: Set<String>) {
        self.names = Mutex(names)
    }

    func contains(_ name: String) -> Bool {
        names.withLock { $0.contains(name) }
    }

    func remove(_ name: String) {
        names.withLock { _ = $0.remove(name) }
    }
}

/// `MeshLoading` that returns `mesh` and records whether each call ran on the main thread.
final class PerfThreadMeshLoader: MeshLoading {
    private let mesh: Mesh
    private let calls = Mutex<[Bool]>([])

    init(mesh: Mesh) {
        self.mesh = mesh
    }

    var calledOnMainThread: [Bool] { calls.withLock { $0 } }

    func loadMesh(from url: URL) throws -> Mesh {
        let isMain = Thread.isMainThread
        calls.withLock { $0.append(isMain) }
        return mesh
    }
}

/// `MeshExporting` that prepares nothing heavy and records the thread of each write.
final class PerfThreadMeshExporter: MeshExporting {
    private let calls = Mutex<[Bool]>([])

    var calledOnMainThread: [Bool] { calls.withLock { $0 } }

    func prepare(_ mesh: Mesh, options: ExportOptions) throws -> PreparedExport {
        PreparedExport(mesh: mesh, sizeMillimetres: SIMD3<Float>(50, 50, 50), flatBase: nil)
    }

    func write(_ prepared: PreparedExport, format: MeshExportFormat, to url: URL) throws {
        let isMain = Thread.isMainThread
        calls.withLock { $0.append(isMain) }
    }
}
