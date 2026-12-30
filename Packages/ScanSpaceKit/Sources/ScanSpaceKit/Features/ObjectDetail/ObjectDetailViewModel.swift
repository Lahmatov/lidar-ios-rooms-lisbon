import Foundation
import Observation
import simd

/// Drives the object detail screen: loads `model.usdz` into a `Mesh` (for the
/// dimensions and for export) and tells the UI what to show when there is no model yet.
@MainActor
@Observable
public final class ObjectDetailViewModel {
    public enum ModelSource: Equatable, Sendable {
        case usdz(URL)
        /// Debug-only stand-in so the viewer and export can be tried without a scan.
        case sampleCube
    }

    public enum ModelState: Equatable, Sendable {
        case loading
        /// No `model.usdz` yet. `hasImages` tells whether it can be built from the photos.
        case missing(hasImages: Bool)
        case loaded(ModelSource)
        /// User-facing message.
        case failed(String)
    }

    public private(set) var scan: ScanMeta
    public private(set) var state: ModelState = .loading
    public private(set) var mesh: Mesh?
    public private(set) var lengthUnit: LengthUnit
    /// Bounding box in metres (+Y up). Stored (Phase 7): computed once per load, off the
    /// main actor, instead of a pass over every vertex on each access.
    public private(set) var dimensions: BoundingBox?
    /// The scan still has the photos a model can be built from.
    public private(set) var hasPhotos = false

    @ObservationIgnored private let store: any ScanStoring
    @ObservationIgnored private let loader: any MeshLoading
    @ObservationIgnored private let settingsStore: any SettingsStore
    @ObservationIgnored private let fileExists: @Sendable (URL) -> Bool
    @ObservationIgnored private let containsPhotos: @Sendable (URL) -> Bool
    @ObservationIgnored private let locale: Locale
    /// Incremented by every `load`; a load whose number is stale must not touch the state.
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private let performance: any PerformanceRecording
    /// Size of the referenced vertices (what an export measures), made with the mesh.
    @ObservationIgnored private var exportModelSize: SIMD3<Float>?

    /// A mesh with the numbers made from it off the main actor.
    private struct LoadedMesh: Sendable {
        var mesh: Mesh
        var bounds: BoundingBox?
        var exportSize: SIMD3<Float>

        init(_ mesh: Mesh) {
            self.mesh = mesh
            bounds = mesh.boundingBox
            exportSize = ExportViewModel.measuredSize(of: mesh)
        }
    }

    /// What one background look at the scan folder found.
    private struct FolderRead: Sendable {
        var hasPhotos: Bool
        /// `nil` when there is no `model.usdz`.
        var model: Result<LoadedMesh, any Error>?
    }

    public init(
        scan: ScanMeta,
        store: any ScanStoring,
        loader: any MeshLoading,
        settingsStore: any SettingsStore,
        locale: Locale = .current,
        fileExists: @escaping @Sendable (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) },
        containsPhotos: @escaping @Sendable (URL) -> Bool = { ObjectScanLayout.containsPhotos(in: $0) },
        performance: any PerformanceRecording = PerformanceMonitor.shared
    ) {
        self.performance = performance
        self.scan = scan
        self.store = store
        self.loader = loader
        self.settingsStore = settingsStore
        self.locale = locale
        self.fileExists = fileExists
        self.containsPhotos = containsPhotos
        self.lengthUnit = settingsStore.load().lengthUnit
    }

    // MARK: Loading

    /// Re-reads the length unit and the model. Safe to call again; the newest call wins.
    ///
    /// A model that is already shown stays on screen while it is re-read, unless `force`
    /// is set (use it after the model was rebuilt, so the old one is not shown meanwhile).
    ///
    /// The file checks, the USDZ parsing and the measuring all run off the main actor
    /// (`BlockingWork`), recorded as `.meshLoad` with the vertex count. A load whose task
    /// is cancelled before it starts reads nothing; one cancelled while ModelIO parses
    /// (which cannot be interrupted) drops its result.
    public func load(force: Bool = false) async {
        guard !Task.isCancelled else { return }
        loadGeneration += 1
        let generation = loadGeneration
        let unit = settingsStore.load().lengthUnit
        if unit != lengthUnit { lengthUnit = unit }

        if force {
            state = .loading
        } else if case .loaded = state {
            // Keep showing the current model while it is re-read.
        } else if state != .loading {
            state = .loading
        }

        let folder = store.folderURL(id: scan.id, kind: scan.kind)
        let modelURL = ObjectScanLayout.modelURL(in: folder)
        do {
            let read = try await readModel(at: modelURL, folder: folder)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            if hasPhotos != read.hasPhotos { hasPhotos = read.hasPhotos }
            guard let model = read.model else {
                setMesh(nil)
                state = .missing(hasImages: read.hasPhotos)
                return
            }
            setMesh(try model.get())
            state = .loaded(.usdz(modelURL))
        } catch {
            guard generation == loadGeneration else { return }
            setMesh(nil)
            state = .failed(Self.message(for: error))
        }
    }

    /// Shows a 5 cm cube instead of a scan. The UI offers this in debug builds only.
    public func useSampleCube() {
        loadGeneration += 1
        setMesh(LoadedMesh(Mesh.cube(edge: 0.05)))
        state = .loaded(.sampleCube)
    }

    /// The model can be built again from the photos: the result is poor (e.g. a plain object
    /// built without the low-texture option), or the file cannot be opened.
    public var canRebuildModel: Bool {
        guard hasPhotos else { return false }
        switch state {
        case .loaded(.usdz), .failed: return true
        case .loaded(.sampleCube), .loading, .missing: return false
        }
    }

    private func readModel(at modelURL: URL, folder: URL) async throws -> FolderRead {
        let loader = self.loader
        let fileExists = self.fileExists
        let containsPhotos = self.containsPhotos
        let performance = self.performance
        return try await BlockingWork.run {
            let hasPhotos = containsPhotos(ObjectScanLayout.imagesDirectory(in: folder))
            guard fileExists(modelURL) else {
                return FolderRead(hasPhotos: hasPhotos, model: nil)
            }
            let token = performance.begin(.meshLoad)
            do {
                let loaded = LoadedMesh(try loader.loadMesh(from: modelURL))
                performance.end(token, count: loaded.mesh.positions.count)
                return FolderRead(hasPhotos: hasPhotos, model: .success(loaded))
            } catch {
                return FolderRead(hasPhotos: hasPhotos, model: .failure(error))
            }
        }
    }

    private func setMesh(_ loaded: LoadedMesh?) {
        mesh = loaded?.mesh
        if dimensions != loaded?.bounds { dimensions = loaded?.bounds }
        exportModelSize = loaded?.exportSize
    }

    /// Call after the model was rebuilt or an export changed `meta.files`.
    public func scanDidChange(_ meta: ScanMeta) {
        scan = meta
    }

    // MARK: Dimensions

    /// Width (x), depth (z) and height (y) in the chosen unit.
    public var formattedDimensions: (width: String, depth: String, height: String)? {
        guard let size = dimensions?.size else { return nil }
        return (
            width: lengthUnit.format(meters: Double(size.x), locale: locale),
            depth: lengthUnit.format(meters: Double(size.z), locale: locale),
            height: lengthUnit.format(meters: Double(size.y), locale: locale)
        )
    }

    // MARK: Export

    public func makeExportViewModel(exporter: any MeshExporting) -> ExportViewModel? {
        guard let mesh else { return nil }
        return ExportViewModel(
            scan: scan,
            mesh: mesh,
            store: store,
            exporter: exporter,
            lengthUnit: lengthUnit,
            locale: locale,
            modelSize: exportModelSize,
            performance: performance
        )
    }

    private static func message(for error: any Error) -> String {
        if let localized = error as? any LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
