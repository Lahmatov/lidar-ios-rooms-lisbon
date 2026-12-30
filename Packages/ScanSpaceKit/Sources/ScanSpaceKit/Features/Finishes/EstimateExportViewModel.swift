import Foundation
import Observation

/// Drives the export buttons of the estimate: makes the CSV and the PDF as temporary
/// files off the main actor and hands out their URLs for the share sheet.
///
/// The files belong to one snapshot of the estimate. They are deleted when the estimate
/// changes (`update(input:)`) and when the screen goes away (`cancel()`), so the Share
/// button never offers a file that does not match what is on screen.
@MainActor
@Observable
public final class EstimateExportViewModel {
    public enum Format: String, CaseIterable, Identifiable, Sendable {
        case csv
        case pdf

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .csv: "CSV"
            case .pdf: "PDF"
            }
        }

        public var fileExtension: String { rawValue }
    }

    /// Shown when a file could not be made and the error has no text of its own.
    public static let failureText = "The file could not be saved. Check that your iPhone has free storage and try again."

    /// The finished file of each format.
    public private(set) var fileURLs: [Format: URL] = [:]
    /// The format that is being made; one at a time.
    public private(set) var busyFormat: Format?
    /// User-facing; `nil` after `dismissError()`.
    public private(set) var errorText: String?

    @ObservationIgnored private var input: EstimateExportInput
    /// Counts snapshots: the result of an export started for an older one is thrown away.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let renderer: any EstimatePDFRendering
    @ObservationIgnored private let temporaryDirectory: URL
    @ObservationIgnored private let removeItem: @Sendable (URL) -> Void
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let locale: Locale
    @ObservationIgnored private let performance: any PerformanceRecording

    /// - Parameters:
    ///   - temporaryDirectory: every export makes its own folder in here
    ///     (`EstimateExportFiles`).
    ///   - removeItem: deletes one of those folders; called off the main actor.
    ///   - performance: records `.estimateExport` around making and writing a file.
    public init(
        input: EstimateExportInput,
        renderer: any EstimatePDFRendering,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory,
        removeItem: @escaping @Sendable (URL) -> Void = { url in _ = try? FileManager.default.removeItem(at: url) },
        now: @escaping @Sendable () -> Date = { Date() },
        locale: Locale = .current,
        performance: any PerformanceRecording = PerformanceMonitor.shared
    ) {
        self.input = input
        self.renderer = renderer
        self.temporaryDirectory = temporaryDirectory
        self.removeItem = removeItem
        self.now = now
        self.locale = locale
        self.performance = performance
    }

    public var isBusy: Bool { busyFormat != nil }

    public func url(for format: Format) -> URL? { fileURLs[format] }

    // MARK: Export

    /// Makes the file of `format`, replacing an earlier one. Ignored while another export runs.
    public func export(_ format: Format) async {
        guard !isBusy else { return }
        busyFormat = format
        errorText = nil
        discardFile(of: format)

        let startedGeneration = generation
        let folder = EstimateExportFiles.makeFolderURL(in: temporaryDirectory)
        let job = Job(
            input: input, format: format, folder: folder, date: now(), locale: locale,
            renderer: renderer, removeItem: removeItem
        )
        let performance = self.performance
        let result: Result<URL, any Error>
        do {
            // Blocking file work runs on GCD, never on the main actor.
            let url = try await BlockingWork.run {
                try performance.measure(.estimateExport, count: job.itemCount) { try job.run() }
            }
            result = .success(url)
        } catch {
            result = .failure(error)
        }

        guard startedGeneration == generation else {
            // Cancelled, or the estimate changed meanwhile: nobody wants this file.
            remove(folder)
            return
        }
        busyFormat = nil
        switch result {
        case .success(let url): fileURLs[format] = url
        case .failure(let error): errorText = Self.message(for: error)
        }
    }

    /// Takes the estimate as it is now. A different one drops the files made from the old
    /// one, and the result of an export that is still running.
    public func update(input newInput: EstimateExportInput) {
        guard newInput != input else { return }
        input = newInput
        errorText = nil
        cancel()
    }

    /// Call when the screen goes away: deletes the files and drops a running export (it
    /// can't be interrupted; its file is deleted when it is done).
    public func cancel() {
        generation += 1
        busyFormat = nil
        for format in Format.allCases { discardFile(of: format) }
    }

    public func dismissError() {
        errorText = nil
    }

    // MARK: Helpers

    private func discardFile(of format: Format) {
        guard let url = fileURLs.removeValue(forKey: format) else { return }
        remove(url.deletingLastPathComponent())
    }

    private func remove(_ folder: URL) {
        let removeItem = self.removeItem
        Task {
            _ = try? await BlockingWork.run(qos: .utility) { removeItem(folder) }
        }
    }

    private static func message(for error: any Error) -> String {
        guard let localized = error as? any LocalizedError, let text = localized.errorDescription else {
            return failureText
        }
        return text
    }

    // MARK: Job

    /// Everything one export needs, so it can run on another thread.
    private struct Job: Sendable {
        let input: EstimateExportInput
        let format: Format
        let folder: URL
        let date: Date
        let locale: Locale
        let renderer: any EstimatePDFRendering
        let removeItem: @Sendable (URL) -> Void

        /// Rows of the bill: how much work the export was.
        var itemCount: Int {
            input.bill.rooms.reduce(0) { $0 + $1.lines.count }
                + input.bill.shoppingList.count
                + input.bill.furniture.count
        }

        /// Writes the file; leaves nothing behind when it fails.
        func run() throws -> URL {
            let name = EstimateExportFiles.fileName(scanName: input.scanName, fileExtension: format.fileExtension)
            let url = folder.appending(path: name, directoryHint: .notDirectory)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                switch format {
                case .csv:
                    try EstimateCSVWriter.makeCSV(input).write(to: url, options: .atomic)
                case .pdf:
                    let document = EstimatePDFContent.makeDocument(input, date: date, locale: locale)
                    try renderer.renderPDF(document, to: url)
                }
                return url
            } catch {
                removeItem(folder)
                throw error
            }
        }
    }
}
