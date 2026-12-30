import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("ExportViewModel")
struct ExportViewModelTests {
    static let posix = Locale(identifier: "en_US_POSIX")

    static let scanID = UUID()

    let scan = ScanMeta.fixture("Mug", id: ExportViewModelTests.scanID)
    let store = FakeScanStore(scans: [ScanMeta.fixture("Mug", id: ExportViewModelTests.scanID)])
    let exporter = FakeMeshExporter()

    func makeViewModel(
        mesh: Mesh = .cube(edge: 0.05),
        exporter: FakeMeshExporter? = nil,
        unit: LengthUnit = .mm
    ) -> ExportViewModel {
        ExportViewModel(
            scan: scan,
            mesh: mesh,
            store: store,
            exporter: exporter ?? self.exporter,
            lengthUnit: unit,
            locale: Self.posix
        )
    }

    // MARK: Options

    @Test func defaultOptions() {
        let vm = makeViewModel()
        #expect(vm.options == ExportOptions(format: .stl, scale: 1, flatBaseHeight: nil))
        #expect(vm.state == .idle)
    }

    @Test func mapsPercentMillimetresAndFormat() {
        let vm = makeViewModel()
        vm.format = .obj
        vm.scalePercent = 150
        vm.isFlatBaseEnabled = true
        vm.flatBaseHeightMillimetres = 10
        #expect(vm.options.format == .obj)
        #expect(vm.options.scale == 1.5)
        #expect(vm.options.flatBaseHeight == 0.01)
    }

    @Test func flatBaseOffGivesNil() {
        let vm = makeViewModel()
        vm.flatBaseHeightMillimetres = 10
        #expect(vm.options.flatBaseHeight == nil)
    }

    @Test func scaleIsClamped() {
        let vm = makeViewModel()
        vm.scalePercent = 500
        #expect(vm.scalePercent == 200)
        vm.scalePercent = 1
        #expect(vm.scalePercent == 50)
        vm.scalePercent = .nan
        #expect(vm.scalePercent == 100)
    }

    struct RangeCase: Sendable {
        var edgeMetres: Float
        var upper: Double
    }

    @Test(arguments: [
        RangeCase(edgeMetres: 0.05, upper: 25),    // half of 50 mm
        RangeCase(edgeMetres: 0.2, upper: 30),     // capped at 30 mm
        RangeCase(edgeMetres: 0.0005, upper: 0.5), // tiny model: never below the minimum
    ])
    func flatBaseRange(_ testCase: RangeCase) {
        let vm = makeViewModel(mesh: .cube(edge: testCase.edgeMetres))
        #expect(vm.flatBaseRange == 0.5...testCase.upper)
    }

    @Test func flatBaseHeightIsClampedToRange() {
        let vm = makeViewModel()
        vm.flatBaseHeightMillimetres = 100
        #expect(vm.flatBaseHeightMillimetres == 25)
        vm.flatBaseHeightMillimetres = 0
        #expect(vm.flatBaseHeightMillimetres == 0.5)
    }

    // MARK: Preview

    private func expectClose(_ actual: SIMD3<Float>, _ expected: SIMD3<Float>, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(abs(actual.x - expected.x) < 0.001, sourceLocation: sourceLocation)
        #expect(abs(actual.y - expected.y) < 0.001, sourceLocation: sourceLocation)
        #expect(abs(actual.z - expected.z) < 0.001, sourceLocation: sourceLocation)
    }

    @Test func previewAtOriginalScale() {
        let vm = makeViewModel()
        expectClose(vm.previewSize, SIMD3<Float>(50, 50, 50))
    }

    @Test func previewAt150Percent() {
        let vm = makeViewModel()
        vm.scalePercent = 150
        expectClose(vm.previewSize, SIMD3<Float>(75, 75, 75))
    }

    @Test func previewSubtractsFlatBaseBeforeScaling() {
        let vm = makeViewModel()
        vm.scalePercent = 150
        vm.isFlatBaseEnabled = true
        vm.flatBaseHeightMillimetres = 10
        let size = vm.previewSize
        #expect(abs(size.x - 75) < 0.001)
        #expect(abs(size.z - 60) < 0.001) // (50 - 10) * 1.5
    }

    @Test func formattedPreviewUsesUnit() {
        #expect(makeViewModel(unit: .mm).formattedPreview.height == "50 mm")
        #expect(makeViewModel(unit: .cm).formattedPreview.height == "5.0 cm")
    }

    // MARK: Export

    @Test func exportWritesIntoExportsFolderAndSyncsOnce() async throws {
        let vm = makeViewModel()
        await vm.export()

        let folder = store.folderURL(id: scan.id, kind: .object)
        let expectedURL = ObjectScanLayout.exportsDirectory(in: folder).appending(path: "Mug.stl")
        #expect(exporter.prepareCalls == [ExportOptions()])
        #expect(exporter.writeCalls == [FakeMeshExporter.WriteCall(format: .stl, url: expectedURL)])
        #expect(store.snapshot.syncCalls == [FakeScanStore.SyncCall(id: scan.id, thumbnailFile: nil)])
        guard case .exported(let url, _) = vm.state else {
            Issue.record("expected exported, got \(vm.state)")
            return
        }
        #expect(url == expectedURL)
        #expect(vm.updatedScan?.id == scan.id)
    }

    @Test func fileNameFollowsOptions() async {
        let vm = makeViewModel()
        vm.format = .obj
        vm.scalePercent = 150
        vm.isFlatBaseEnabled = true
        await vm.export()
        #expect(exporter.writeCalls.first?.url.lastPathComponent == "Mug-150pct-flat.obj")
        #expect(vm.fileName == "Mug-150pct-flat.obj")
    }

    @Test func exporterErrorBecomesFailed() async {
        let failing = FakeMeshExporter(prepareError: .invalidOptions("too high"))
        let vm = makeViewModel(exporter: failing)
        await vm.export()
        #expect(vm.state == .failed(MeshError.invalidOptions("too high").errorDescription ?? ""))
        #expect(store.snapshot.syncCalls.isEmpty)
        #expect(vm.updatedScan == nil)
    }

    @Test func syncFailureStillCountsAsExported() async {
        store.update { $0.syncError = .scanNotFound(UUID()) }
        let vm = makeViewModel()
        await vm.export()
        guard case .exported = vm.state else {
            Issue.record("expected exported, got \(vm.state)")
            return
        }
        #expect(vm.updatedScan == nil)
    }

    @Test func optionChangeResetsToIdle() async {
        let vm = makeViewModel()
        await vm.export()
        vm.scalePercent = 120
        #expect(vm.state == .idle)

        await vm.export()
        vm.format = .obj
        #expect(vm.state == .idle)

        let failing = FakeMeshExporter(writeError: .writeFailed("disk"))
        let failedVM = makeViewModel(exporter: failing)
        await failedVM.export()
        failedVM.isFlatBaseEnabled = true
        #expect(failedVM.state == .idle)
    }

    // MARK: Warnings

    @Test func openBaseWarningOnlyWhenLoopsAreOpen() async {
        let open = FakeMeshExporter(prepared: PreparedExport(
            mesh: .cube(edge: 50),
            sizeMillimetres: SIMD3<Float>(50, 50, 40),
            flatBase: FlatBaseResult(cappedLoops: 1, openLoops: 2)
        ))
        let vm = makeViewModel(exporter: open)
        #expect(vm.openBaseWarning == nil)
        await vm.export()
        #expect(vm.openBaseWarning?.contains("2 places") == true)

        let closed = FakeMeshExporter(prepared: PreparedExport(
            mesh: .cube(edge: 50),
            sizeMillimetres: SIMD3<Float>(50, 50, 40),
            flatBase: FlatBaseResult(cappedLoops: 1, openLoops: 0)
        ))
        let closedVM = makeViewModel(exporter: closed)
        await closedVM.export()
        #expect(closedVM.openBaseWarning == nil)
    }

    @Test func openBaseWarningUsesSingularForOnePlace() async {
        let open = FakeMeshExporter(prepared: PreparedExport(
            mesh: .cube(edge: 50),
            sizeMillimetres: SIMD3<Float>(50, 50, 40),
            flatBase: FlatBaseResult(cappedLoops: 0, openLoops: 1)
        ))
        let vm = makeViewModel(exporter: open)
        await vm.export()
        #expect(vm.openBaseWarning?.contains("in 1 place.") == true)
    }

    @Test func writeErrorBecomesFailedWithItsMessage() async {
        let failing = FakeMeshExporter(writeError: .writeFailed("disk full"))
        let vm = makeViewModel(exporter: failing)
        await vm.export()
        #expect(vm.state == .failed(MeshError.writeFailed("disk full").errorDescription ?? ""))
        #expect(store.snapshot.syncCalls.isEmpty)
    }

    @Test func secondExportWritesTheSameFileName() async {
        let vm = makeViewModel()
        await vm.export()
        await vm.export()
        let names = exporter.writeCalls.map(\.url.lastPathComponent)
        #expect(names == ["Mug.stl", "Mug.stl"])
    }

    @Test func optionChangesAndSecondExportWhileExportingAreIgnored() async {
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() } // never leave the detached task blocked if an expectation fails
        let vm = ExportViewModel(
            scan: scan,
            mesh: .cube(edge: 0.05),
            store: store,
            exporter: GatedMeshExporter(gate: gate),
            lengthUnit: .mm,
            locale: Self.posix
        )
        let first = Task { await vm.export() }
        var reachedExporting = false
        for _ in 0..<10_000 where !reachedExporting {
            await Task.yield()
            reachedExporting = vm.isExporting
        }
        #expect(reachedExporting)

        vm.scalePercent = 150
        vm.format = .obj
        #expect(vm.state == .exporting)
        #expect(vm.scalePercent == 100)
        #expect(vm.format == .stl)
        vm.isFlatBaseEnabled = true
        vm.flatBaseHeightMillimetres = 10
        #expect(!vm.isFlatBaseEnabled)
        #expect(vm.options == ExportOptions())
        await vm.export() // re-entrant call returns at once
        #expect(vm.state == .exporting)

        gate.signal()
        await first.value
        guard case .exported = vm.state else {
            Issue.record("expected exported, got \(vm.state)")
            return
        }
        #expect(store.snapshot.syncCalls.count == 1)
        #expect(vm.fileName == "Mug.stl")
        if case .exported(let url, _) = vm.state {
            #expect(url.lastPathComponent == "Mug.stl")
        }
    }

    @Test func cancelExportWhileRunningEndsIdleWithoutSync() async {
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let vm = ExportViewModel(
            scan: scan,
            mesh: .cube(edge: 0.05),
            store: store,
            exporter: GatedMeshExporter(gate: gate),
            lengthUnit: .mm,
            locale: Self.posix
        )
        let first = Task { await vm.export() }
        var reachedExporting = false
        for _ in 0..<10_000 where !reachedExporting {
            await Task.yield()
            reachedExporting = vm.isExporting
        }
        #expect(reachedExporting)

        vm.cancelExport()
        gate.signal()
        await first.value
        #expect(vm.state == .idle)
        #expect(vm.updatedScan == nil)
        #expect(store.snapshot.syncCalls.isEmpty)
    }

    @Test func cancelExportWhenIdleIsHarmless() {
        let vm = makeViewModel()
        vm.cancelExport()
        #expect(vm.state == .idle)
    }

    // MARK: Real exporter

    @Test func previewMatchesPreparedSizeForCubeWithStrayVertex() throws {
        let cube = Mesh.cube(edge: 0.05)
        // An extra vertex that no triangle uses; the exporter drops it before measuring.
        let mesh = Mesh(positions: cube.positions + [SIMD3<Float>(10, 10, 10)], normals: [], indices: cube.indices)
        let vm = makeViewModel(mesh: mesh)
        vm.scalePercent = 150
        let prepared = try MeshExporter().prepare(mesh, options: vm.options)
        expectClose(vm.previewSize, prepared.sizeMillimetres)
        expectClose(vm.previewSize, SIMD3<Float>(75, 75, 75))
    }

    @Test func exportViewModelWritesRealSTLIntoScanFolder() async throws {
        let temp = try TemporaryDirectory()
        let realStore = ScanStore(rootURL: temp.url)
        try realStore.prepareDirectories()
        let meta = try realStore.create(kind: .object, name: "Mug")
        let vm = ExportViewModel(
            scan: meta,
            mesh: .cube(edge: 0.05),
            store: realStore,
            exporter: MeshExporter(),
            lengthUnit: .mm,
            locale: Self.posix
        )
        await vm.export()

        guard case .exported(let url, _) = vm.state else {
            Issue.record("expected exported, got \(vm.state)")
            return
        }
        let folder = realStore.folderURL(id: meta.id, kind: .object)
        #expect(url == ObjectScanLayout.exportsDirectory(in: folder).appending(path: "Mug.stl"))
        #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
        let parsed = MeshTestSupport.parseBinarySTL(try Data(contentsOf: url))
        #expect(parsed?.count == 12)
        #expect(vm.updatedScan?.files.contains("exports") == true)
    }

    @Test func watertightWarningMentionsRepair() {
        #expect(ExportViewModel.watertightWarning.contains("repair"))
    }
}

/// Blocks `prepare` until the test signals `gate`, so the view model stays in `.exporting`.
/// Runs inside the view model's detached task, never on the main actor.
// NOTE: `@unchecked` only in case `DispatchSemaphore` is not marked `Sendable` in the SDK; it is thread-safe.
private struct GatedMeshExporter: MeshExporting, @unchecked Sendable {
    let gate: DispatchSemaphore

    func prepare(_ mesh: Mesh, options: ExportOptions) throws -> PreparedExport {
        // Bounded: a failing test must not block a thread forever.
        _ = gate.wait(timeout: .now() + 10)
        return PreparedExport(mesh: .cube(edge: 50), sizeMillimetres: SIMD3<Float>(50, 50, 50), flatBase: nil)
    }

    func write(_ prepared: PreparedExport, format: MeshExportFormat, to url: URL) throws {}
}
