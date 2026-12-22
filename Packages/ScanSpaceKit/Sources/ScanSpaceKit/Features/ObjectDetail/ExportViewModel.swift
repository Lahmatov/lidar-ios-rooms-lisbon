import Foundation
import Observation
import simd

/// Drives the "Export for 3D printing" sheet: format, scale and flat-base options, a
/// live size preview, and the export itself.
///
/// The exported file goes to `<scan folder>/exports/<name>[-150pct][-flat].<ext>` (visible
/// in the Files app); `updatedScan` then holds the meta with the refreshed file list.
@MainActor
@Observable
public final class ExportViewModel {
    public enum State: Equatable {
        case idle
        case exporting
        case exported(url: URL, result: PreparedExport)
        /// User-facing message.
        case failed(String)
    }

    public static let scalePercentRange: ClosedRange<Double> = 50...200

    /// General advice shown after an export: scans often have tiny holes that slicers flag.
    public static let watertightWarning = "Scanned models can have tiny holes that some printers reject. If your slicer reports an error, run its repair tool before printing."

    public let scan: ScanMeta
    public let lengthUnit: LengthUnit
    public private(set) var state: State = .idle
    /// Set after a successful export once `meta.files` was re-synced.
    public private(set) var updatedScan: ScanMeta?

    // Backing storage for the clamped properties below. Any change resets a finished
    // export to idle, so the Share button never offers a file that doesn't match the options.
    private var storedFormat: MeshExportFormat = .stl
    private var storedScalePercent: Double = 100
    private var storedIsFlatBaseEnabled = false
    private var storedFlatBaseMillimetres: Double

    @ObservationIgnored private let mesh: Mesh
    @ObservationIgnored private let store: any ScanStoring
    @ObservationIgnored private let exporter: any MeshExporting
    @ObservationIgnored private let locale: Locale
    /// Model size in metres (+Y up).
    @ObservationIgnored private let modelSize: SIMD3<Float>
    @ObservationIgnored private var exportTask: Task<PreparedExport, any Error>?
    @ObservationIgnored private let performance: any PerformanceRecording

    /// - Parameters:
    ///   - modelSize: `ExportViewModel.measuredSize(of: mesh)` when the caller already has
    ///     it (Phase 7: `ObjectDetailViewModel` measures off the main actor while loading).
    ///     `nil` measures here, on the main actor: a copy of the mesh and a pass over it.
    ///   - performance: records `.meshExport` around preparing and writing.
    public init(
        scan: ScanMeta,
        mesh: Mesh,
        store: any ScanStoring,
        exporter: any MeshExporting,
        lengthUnit: LengthUnit,
        locale: Locale = .current,
        modelSize: SIMD3<Float>? = nil,
        performance: any PerformanceRecording = PerformanceMonitor.shared
    ) {
        self.scan = scan
        self.mesh = mesh
        self.store = store
        self.exporter = exporter
        self.lengthUnit = lengthUnit
        self.locale = locale
        self.performance = performance
        let size = modelSize ?? Self.measuredSize(of: mesh)
        self.modelSize = size
        let range = Self.flatBaseRange(modelHeightMillimetres: Double(size.y) * 1000)
        self.storedFlatBaseMillimetres = Swift.min(Swift.max(2, range.lowerBound), range.upperBound)
    }

    // MARK: Options

    public var format: MeshExportFormat {
        get { storedFormat }
        set {
            guard !isExporting, newValue != storedFormat else { return }
            storedFormat = newValue
            optionsDidChange()
        }
    }

    /// 50...200; the UI steps by 5. Option setters are ignored while an export runs.
    public var scalePercent: Double {
        get { storedScalePercent }
        set {
            guard !isExporting else { return }
            let clamped = Self.clamp(newValue, to: Self.scalePercentRange, fallback: 100)
            guard clamped != storedScalePercent else { return }
            storedScalePercent = clamped
            optionsDidChange()
        }
    }

    public var isFlatBaseEnabled: Bool {
        get { storedIsFlatBaseEnabled }
        set {
            guard !isExporting, newValue != storedIsFlatBaseEnabled else { return }
            storedIsFlatBaseEnabled = newValue
            optionsDidChange()
        }
    }

    /// Height of the cut above the lowest point of the (unscaled) model, in millimetres.
    public var flatBaseHeightMillimetres: Double {
        get { storedFlatBaseMillimetres }
        set {
            guard !isExporting else { return }
            let clamped = Self.clamp(newValue, to: flatBaseRange, fallback: flatBaseRange.lowerBound)
            guard clamped != storedFlatBaseMillimetres else { return }
            storedFlatBaseMillimetres = clamped
            optionsDidChange()
        }
    }

    /// Up to half the model height, but at most 30 mm, so a base can never eat the model.
    public var flatBaseRange: ClosedRange<Double> {
        Self.flatBaseRange(modelHeightMillimetres: Double(modelSize.y) * 1000)
    }

    /// Model size in metres (+Y up) as the export measures it. `MeshExporter.prepare`
    /// drops unreferenced vertices before measuring, so stray vertices must not inflate the
    /// preview either. Pure; call it from any thread.
    public nonisolated static func measuredSize(of mesh: Mesh) -> SIMD3<Float> {
        mesh.removingUnreferencedVertices().boundingBox?.size ?? .zero
    }

    private static func flatBaseRange(modelHeightMillimetres: Double) -> ClosedRange<Double> {
        // Rounded to 0.01 mm so Float noise (25.0000004) doesn't leak into the slider range.
        let half = (Swift.min(30, modelHeightMillimetres * 0.5) * 100).rounded() / 100
        return 0.5...Swift.max(0.5, half)
    }

    public var options: ExportOptions {
        ExportOptions(
            format: format,
            scale: scalePercent / 100,
            flatBaseHeight: isFlatBaseEnabled ? flatBaseHeightMillimetres / 1000 : nil
        )
    }

    // MARK: Preview

    /// Expected size in millimetres after cut and scale: x = width, y = depth, z = height
    /// (same order as `PreparedExport.sizeMillimetres`).
    public var previewSize: SIMD3<Float> {
        let scale = Float(options.clampedScale)
        let cutMetres = Float(options.flatBaseHeight ?? 0)
        let height = Swift.max(0, modelSize.y - cutMetres)
        return SIMD3<Float>(modelSize.x, modelSize.z, height) * scale * ExportUnits.millimetresPerMetre
    }

    public var formattedPreview: (width: String, depth: String, height: String) {
        let size = previewSize
        func text(_ millimetres: Float) -> String {
            lengthUnit.format(meters: Double(millimetres) / 1000, locale: locale)
        }
        return (text(size.x), text(size.y), text(size.z))
    }

    // MARK: Warnings

    /// Only when the flat-base cut left an opening that could not be capped.
    public var openBaseWarning: String? {
        guard case .exported(_, let result) = state,
              let openLoops = result.flatBase?.openLoops, openLoops > 0
        else { return nil }
        let places = openLoops == 1 ? "1 place" : "\(openLoops) places"
        return "The flat base could not be closed in \(places). The print still sits flat, but your slicer may need to repair the opening."
    }

    public var fileName: String {
        ObjectScanLayout.exportFileName(scanName: scan.name, options: options)
    }

    public var isExporting: Bool { state == .exporting }

    // MARK: Export

    public func export() async {
        guard !isExporting else { return }
        state = .exporting
        updatedScan = nil

        let options = self.options
        let folder = store.folderURL(id: scan.id, kind: scan.kind)
        let url = ObjectScanLayout.exportsDirectory(in: folder)
            .appending(path: ObjectScanLayout.exportFileName(scanName: scan.name, options: options), directoryHint: .notDirectory)
        let mesh = self.mesh
        let exporter = self.exporter
        let performance = self.performance

        // A plain task only awaits; the blocking work (prepare, write) runs on GCD through
        // `BlockingWork`, never on the cooperative pool and never on the main actor.
        let task = Task { () async throws -> PreparedExport in
            try Task.checkCancellation()
            return try await BlockingWork.run {
                try performance.measure(.meshExport, count: mesh.triangleCount) {
                    try exporter.export(mesh, options: options, to: url)
                }
            }
        }
        exportTask = task

        do {
            let result = try await task.value
            exportTask = nil
            // Cancelled while the (uninterruptible) export was running: nobody is listening.
            if task.isCancelled {
                state = .idle
                return
            }
            // The file is on disk. A failing meta sync only costs the refreshed file list.
            // Listing the folder and writing `meta.json` stay off the main actor too.
            let store = self.store
            let id = scan.id
            let kind = scan.kind
            updatedScan = try? await BlockingWork.run { try store.syncFileList(id: id, kind: kind, thumbnailFile: nil) }
            state = .exported(url: url, result: result)
        } catch is CancellationError {
            exportTask = nil
            state = .idle
        } catch {
            exportTask = nil
            state = .failed(Self.message(for: error))
        }
    }

    /// Call when the sheet goes away. An export that has not started writing is skipped; one
    /// that already runs finishes its file but no longer updates the meta.
    public func cancelExport() {
        exportTask?.cancel()
    }

    // MARK: Helpers

    private func optionsDidChange() {
        switch state {
        case .exported, .failed: state = .idle
        case .idle, .exporting: break
        }
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return Swift.min(Swift.max(value, range.lowerBound), range.upperBound)
    }

    private static func message(for error: any Error) -> String {
        if let localized = error as? any LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
