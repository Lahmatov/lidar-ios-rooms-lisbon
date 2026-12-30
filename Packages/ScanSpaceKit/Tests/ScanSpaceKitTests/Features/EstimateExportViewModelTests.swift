import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("EstimateExportViewModel")
struct EstimateExportViewModelTests {
    typealias Support = EstimateExportTestSupport

    let directory: TemporaryDirectory
    let monitor = PerformanceMonitor()

    init() throws {
        directory = try TemporaryDirectory()
    }

    // MARK: Helpers

    private func makeViewModel(
        input: EstimateExportInput = EstimateExportTestSupport.input(),
        renderer: EstimateFakePDFRenderer = EstimateFakePDFRenderer(),
        removed: EstimateRemovalLog? = nil
    ) -> EstimateExportViewModel {
        guard let removed else {
            return EstimateExportViewModel(
                input: input, renderer: renderer, temporaryDirectory: directory.url,
                now: { TestDates.jan1 }, locale: Support.posix, performance: monitor
            )
        }
        return EstimateExportViewModel(
            input: input, renderer: renderer, temporaryDirectory: directory.url,
            removeItem: { removed.append($0) },
            now: { TestDates.jan1 }, locale: Support.posix, performance: monitor
        )
    }

    private func entries() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.url.path(percentEncoded: false))) ?? []
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    // MARK: Files

    @Test("the CSV export writes the writer's data under a readable name")
    func exportsCSV() async throws {
        let input = Support.input(name: "Living room", bill: BillOfQuantities(shoppingList: [Support.item()]))
        let vm = makeViewModel(input: input)

        await vm.export(.csv)

        let url = try #require(vm.url(for: .csv))
        #expect(url.lastPathComponent == "ScanSpace-estimate-Living room.csv")
        #expect(try Data(contentsOf: url) == EstimateCSVWriter.makeCSV(input))
        #expect(vm.url(for: .pdf) == nil)
        #expect(!vm.isBusy)
        #expect(vm.errorText == nil)
        #expect(PerfVMSupport.spanCount(.estimateExport, in: monitor) == 1)
        #expect(PerfVMSupport.lastCount(.estimateExport, in: monitor) == 1)
    }

    @Test("the PDF export hands the laid-out document to the renderer, off the main thread")
    func exportsPDF() async throws {
        let renderer = EstimateFakePDFRenderer()
        let vm = makeViewModel(renderer: renderer)

        await vm.export(.pdf)

        let url = try #require(vm.url(for: .pdf))
        #expect(url.lastPathComponent == "ScanSpace-estimate-Flat.pdf")
        #expect(exists(url))
        let expected = EstimatePDFContent.makeDocument(Support.input(), date: TestDates.jan1, locale: Support.posix)
        #expect(renderer.documents == [expected])
        #expect(!renderer.wasOnMainThread)
    }

    @Test("both files can exist at once, and exporting again replaces the old file")
    func replacesFile() async throws {
        let vm = makeViewModel()
        await vm.export(.csv)
        await vm.export(.pdf)
        let first = try #require(vm.url(for: .csv))
        #expect(entries().count == 2)

        await vm.export(.csv)

        let second = try #require(vm.url(for: .csv))
        #expect(first != second)
        #expect(exists(second))
        let isRemoved = await PerfVMSupport.waitUntil { !exists(first) }
        #expect(isRemoved)
        #expect(vm.url(for: .pdf) != nil)
    }

    // MARK: Cleaning up

    @Test("cancel deletes the files with their folders")
    func cancelDeletesFiles() async {
        let vm = makeViewModel()
        await vm.export(.csv)
        await vm.export(.pdf)

        vm.cancel()

        #expect(vm.fileURLs.isEmpty)
        let isClean = await PerfVMSupport.waitUntil { entries().isEmpty }
        #expect(isClean)
    }

    @Test("a new estimate drops the old files, the same one keeps them")
    func newInputDropsFiles() async throws {
        let vm = makeViewModel()
        await vm.export(.csv)

        vm.update(input: Support.input())
        #expect(vm.url(for: .csv) != nil)

        vm.update(input: Support.input(name: "Renamed"))
        #expect(vm.url(for: .csv) == nil)
        let isClean = await PerfVMSupport.waitUntil { entries().isEmpty }
        #expect(isClean)

        await vm.export(.csv)
        #expect(vm.url(for: .csv)?.lastPathComponent == "ScanSpace-estimate-Renamed.csv")
    }

    @Test("folders are removed through the injected function")
    func usesRemovalSeam() async throws {
        let log = EstimateRemovalLog()
        let vm = makeViewModel(removed: log)
        await vm.export(.csv)
        let folder = try #require(vm.url(for: .csv)).deletingLastPathComponent()

        vm.cancel()

        let isLogged = await PerfVMSupport.waitUntil { !log.urls.isEmpty }
        #expect(isLogged)
        #expect(log.urls.map { $0.lastPathComponent } == [folder.lastPathComponent])
        #expect(folder.lastPathComponent.hasPrefix(EstimateExportFiles.prefix))
    }

    @Test("an export cancelled while it runs leaves no file and no URL")
    func cancelWhileRunning() async {
        let renderer = EstimateFakePDFRenderer(isGated: true)
        let vm = makeViewModel(renderer: renderer)
        let export = Task { await vm.export(.pdf) }
        let hasStarted = await PerfVMSupport.waitUntil { renderer.startedCount == 1 }
        #expect(hasStarted)
        #expect(vm.busyFormat == .pdf)

        // One at a time: ignored while the PDF is being made.
        await vm.export(.csv)
        #expect(vm.url(for: .csv) == nil)

        vm.cancel()
        #expect(!vm.isBusy)
        renderer.open()
        await export.value

        #expect(vm.fileURLs.isEmpty)
        #expect(vm.errorText == nil)
        let isClean = await PerfVMSupport.waitUntil { entries().isEmpty }
        #expect(isClean)
    }

    @Test("a result for an older estimate is thrown away")
    func newInputWhileRunning() async {
        let renderer = EstimateFakePDFRenderer(isGated: true)
        let vm = makeViewModel(renderer: renderer)
        let export = Task { await vm.export(.pdf) }
        let hasStarted = await PerfVMSupport.waitUntil { renderer.startedCount == 1 }
        #expect(hasStarted)

        vm.update(input: Support.input(name: "Newer"))
        renderer.open()
        await export.value

        #expect(vm.url(for: .pdf) == nil)
        #expect(!vm.isBusy)
        let isClean = await PerfVMSupport.waitUntil { entries().isEmpty }
        #expect(isClean)
    }

    // MARK: Errors

    @Test("a failure shows a text, leaves nothing behind and can be dismissed")
    func failure() async {
        let vm = makeViewModel(renderer: EstimateFakePDFRenderer(error: EstimateFakeError.plain))

        await vm.export(.pdf)

        #expect(vm.errorText == EstimateExportViewModel.failureText)
        #expect(vm.url(for: .pdf) == nil)
        #expect(!vm.isBusy)
        #expect(entries().isEmpty)

        vm.dismissError()
        #expect(vm.errorText == nil)
    }

    @Test("an error with its own text shows that text")
    func localizedFailure() async {
        let vm = makeViewModel(renderer: EstimateFakePDFRenderer(error: EstimateFakeLocalizedError()))
        await vm.export(.pdf)
        #expect(vm.errorText == "The page could not be drawn.")
    }

    // MARK: Names and stale files

    @Test("file names are safe and never too long")
    func fileNames() {
        #expect(EstimateExportFiles.fileName(scanName: "A/B: C", fileExtension: "csv") == "ScanSpace-estimate-A-B- C.csv")
        #expect(EstimateExportFiles.fileName(scanName: "  ", fileExtension: "pdf") == "ScanSpace-estimate-room.pdf")
        #expect(EstimateExportFiles.fileName(scanName: "Küche 🛋", fileExtension: "pdf") == "ScanSpace-estimate-Küche 🛋.pdf")
        let long = EstimateExportFiles.fileName(scanName: String(repeating: "🛋", count: 300), fileExtension: "csv")
        #expect(long.utf8.count <= EstimateExportFiles.maxFileNameBytes)
        #expect(long.hasSuffix("🛋.csv"))
    }

    @Test("the sweep removes old exports and keeps fresh ones and other files")
    func sweepsStaleFiles() throws {
        let old = directory.url.appending(path: EstimateExportFiles.prefix + "old", directoryHint: .isDirectory)
        let fresh = directory.url.appending(path: EstimateExportFiles.prefix + "fresh", directoryHint: .isDirectory)
        let other = directory.url.appending(path: "Other", directoryHint: .isDirectory)
        for folder in [old, fresh, other] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([1]).write(to: folder.appending(path: "file.csv", directoryHint: .notDirectory))
        }
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: old)
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: other)

        EstimateExportFiles.removeStaleFiles(in: directory.url)

        #expect(entries().sorted() == ["Other", fresh.lastPathComponent].sorted())
    }
}

// MARK: - Fakes

enum EstimateFakeError: Error {
    case plain
}

struct EstimateFakeLocalizedError: LocalizedError {
    var errorDescription: String? { "The page could not be drawn." }
}

/// Writes a few bytes instead of a PDF; can fail or wait until it is opened.
final class EstimateFakePDFRenderer: EstimatePDFRendering {
    private struct State {
        var documents: [EstimatePDFDocument] = []
        var startedCount = 0
        var wasOnMainThread = false
    }

    private static let gateTimeoutSeconds = 30

    private let state = Mutex(State())
    private let error: (any Error)?
    private let isGated: Bool
    private let gate = DispatchSemaphore(value: 0)

    init(error: (any Error)? = nil, isGated: Bool = false) {
        self.error = error
        self.isGated = isGated
    }

    var documents: [EstimatePDFDocument] { state.withLock { $0.documents } }
    var startedCount: Int { state.withLock { $0.startedCount } }
    var wasOnMainThread: Bool { state.withLock { $0.wasOnMainThread } }

    /// Lets one waiting render continue.
    func open() {
        gate.signal()
    }

    func renderPDF(_ document: EstimatePDFDocument, to url: URL) throws {
        let isMain = Thread.isMainThread
        state.withLock { state in
            state.documents.append(document)
            state.startedCount += 1
            state.wasOnMainThread = state.wasOnMainThread || isMain
        }
        if isGated {
            _ = gate.wait(timeout: .now() + .seconds(Self.gateTimeoutSeconds))
        }
        if let error { throw error }
        try Data("fake".utf8).write(to: url)
    }
}

/// The folders the view model asked to remove.
final class EstimateRemovalLog: Sendable {
    private let state = Mutex<[URL]>([])

    var urls: [URL] { state.withLock { $0 } }

    func append(_ url: URL) {
        state.withLock { $0.append(url) }
    }
}
