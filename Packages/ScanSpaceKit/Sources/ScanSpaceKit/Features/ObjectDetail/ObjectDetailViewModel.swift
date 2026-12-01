import Foundation
import Observation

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

    @ObservationIgnored private let store: any ScanStoring
    @ObservationIgnored private let loader: any MeshLoading
    @ObservationIgnored private let settingsStore: any SettingsStore
    @ObservationIgnored private let fileExists: @Sendable (URL) -> Bool
    @ObservationIgnored private let locale: Locale
    /// Incremented by every `load`; a load whose number is stale must not touch the state.
    @ObservationIgnored private var loadGeneration = 0

    public init(
        scan: ScanMeta,
        store: any ScanStoring,
        loader: any MeshLoading,
        settingsStore: any SettingsStore,
        locale: Locale = .current,
        fileExists: @escaping @Sendable (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    ) {
        self.scan = scan
        self.store = store
        self.loader = loader
        self.settingsStore = settingsStore
        self.locale = locale
        self.fileExists = fileExists
        self.lengthUnit = settingsStore.load().lengthUnit
    }

    // MARK: Loading

    /// Re-reads the length unit and the model. Safe to call again; the newest call wins.
    ///
    /// A model that is already shown stays on screen while it is re-read, unless `force`
    /// is set (use it after the model was rebuilt, so the old one is not shown meanwhile).
    public func load(force: Bool = false) async {
        loadGeneration += 1
        let generation = loadGeneration
        lengthUnit = settingsStore.load().lengthUnit

        let folder = store.folderURL(id: scan.id, kind: scan.kind)
        let modelURL = ObjectScanLayout.modelURL(in: folder)
        guard fileExists(modelURL) else {
            mesh = nil
            let hasImages = fileExists(ObjectScanLayout.imagesDirectory(in: folder))
            state = .missing(hasImages: hasImages)
            return
        }

        if force {
            state = .loading
        } else if case .loaded = state {
            // Keep showing the current model while it is re-read.
        } else {
            state = .loading
        }
        let loader = self.loader
        do {
            // Parsing a USDZ can take a moment; keep it off the main actor.
            let loaded = try await Task.detached { try loader.loadMesh(from: modelURL) }.value
            guard generation == loadGeneration else { return }
            mesh = loaded
            state = .loaded(.usdz(modelURL))
        } catch {
            guard generation == loadGeneration else { return }
            mesh = nil
            state = .failed(Self.message(for: error))
        }
    }

    /// Shows a 5 cm cube instead of a scan. The UI offers this in debug builds only.
    public func useSampleCube() {
        loadGeneration += 1
        mesh = Mesh.cube(edge: 0.05)
        state = .loaded(.sampleCube)
    }

    /// Call after the model was rebuilt or an export changed `meta.files`.
    public func scanDidChange(_ meta: ScanMeta) {
        scan = meta
    }

    // MARK: Dimensions

    /// Bounding box in metres (+Y up).
    public var dimensions: BoundingBox? { mesh?.boundingBox }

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
            locale: locale
        )
    }

    private static func message(for error: any Error) -> String {
        if let localized = error as? any LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
