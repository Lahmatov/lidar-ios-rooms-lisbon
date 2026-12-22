import Foundation
import Observation

/// Drives "Use as furniture" on an object scan: the scan's `model.usdz` (LiDAR scale,
/// metres) becomes a catalog item under "My furniture".
@MainActor
@Observable
public final class ScannedFurnitureViewModel {
    public enum Phase: Equatable, Sendable {
        case idle
        case measuring
        /// The scan has no `model.usdz` yet; nothing can be saved.
        case missingModel
        case ready
        case saving
        case saved
        /// User-facing message.
        case failed(String)
    }

    public let scan: ScanMeta
    public var name: String
    public var category: FurnitureCategory = .other
    public private(set) var phase: Phase = .idle
    public private(set) var orientation: ModelOrientation = .identity
    /// Real-world size of the scan in the current orientation (centimetres).
    public var measurement: FurnitureModelMeasurement? { sourceMeasurement?.turned(to: orientation) }
    public private(set) var savedItem: FurnitureItem?
    /// Extra information after a save, e.g. that the model was simplified.
    public private(set) var statusMessage: String?
    public private(set) var lengthUnit: LengthUnit

    /// The scan's model as it is stored (`.identity`): measured once, every orientation is
    /// derived from it.
    private var sourceMeasurement: FurnitureModelMeasurement?

    @ObservationIgnored private let store: any ScanStoring
    @ObservationIgnored private let furniture: FurnitureServices
    @ObservationIgnored private let settingsStore: any SettingsStore
    @ObservationIgnored private let fileExists: @Sendable (URL) -> Bool
    @ObservationIgnored private var measureGeneration = 0
    @ObservationIgnored private var measureTask: Task<Void, Never>?

    public init(
        scan: ScanMeta,
        store: any ScanStoring,
        furniture: FurnitureServices,
        settingsStore: any SettingsStore = UserDefaultsSettingsStore(),
        fileExists: @escaping @Sendable (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    ) {
        self.scan = scan
        self.store = store
        self.furniture = furniture
        self.settingsStore = settingsStore
        self.fileExists = fileExists
        self.name = scan.name
        self.lengthUnit = settingsStore.load().lengthUnit
    }

    // MARK: Derived

    public var sourceURL: URL {
        ObjectScanLayout.modelURL(in: store.folderURL(id: scan.id, kind: scan.kind))
    }

    public var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var isNameValid: Bool {
        !trimmedName.isEmpty && trimmedName.count <= FurnitureItem.maxNameLength
    }

    public var canSave: Bool {
        guard isNameValid, measurement != nil else { return false }
        switch phase {
        case .ready, .failed: return true
        case .idle, .measuring, .missingModel, .saving, .saved: return false
        }
    }

    public var isBusy: Bool { phase == .measuring || phase == .saving }

    // MARK: Loading and orientation

    /// Checks that the scan has a model and measures it.
    public func load() async {
        guard fileExists(sourceURL) else {
            invalidateMeasurement()
            sourceMeasurement = nil
            phase = .missingModel
            return
        }
        startMeasuring()
        await waitForMeasurement()
    }

    public func rotateUpright() {
        setOrientation(orientation.rotatedUpright())
    }

    public func setFront(_ front: FurnitureFront) {
        var next = orientation
        next.front = front
        setOrientation(next)
    }

    public func waitForMeasurement() async {
        await measureTask?.value
    }

    public func dismissError() {
        guard case .failed = phase else { return }
        phase = measurement != nil ? .ready : .idle
    }

    private func setOrientation(_ next: ModelOrientation) {
        guard phase != .missingModel, phase != .saving, phase != .saved, next != orientation else { return }
        orientation = next
        // A measurement in flight holds for every orientation.
        guard phase != .measuring else { return }
        guard sourceMeasurement != nil else { return startMeasuring() }
        phase = .ready
    }

    private func invalidateMeasurement() {
        measureGeneration += 1
        measureTask?.cancel()
        measureTask = nil
    }

    private func startMeasuring() {
        invalidateMeasurement()
        let generation = measureGeneration
        let url = sourceURL
        let builder = furniture.modelBuilder
        phase = .measuring
        measureTask = Task { [weak self] in
            let outcome: Result<FurnitureModelMeasurement, any Error>
            do {
                outcome = .success(try await builder.measure(sourceURL: url, orientation: .identity))
            } catch {
                outcome = .failure(error)
            }
            self?.finishMeasuring(outcome, generation: generation)
        }
    }

    private func finishMeasuring(_ outcome: Result<FurnitureModelMeasurement, any Error>, generation: Int) {
        guard generation == measureGeneration else { return }
        switch outcome {
        case .success(let measured):
            sourceMeasurement = measured
            phase = .ready
        case .failure(let error):
            if error is CancellationError { return }
            sourceMeasurement = nil
            phase = .failed(ModelUIMessage.text(for: error))
        }
    }

    // MARK: Save

    /// Builds the model (real-world size, front towards +Z) and adds a new "My furniture"
    /// item. Returns it, or `nil` when it failed or was cancelled.
    @discardableResult
    public func save() async -> FurnitureItem? {
        guard canSave else { return nil }
        invalidateMeasurement()
        phase = .saving
        statusMessage = nil

        let itemID = UUID()
        let color = GenericFurnitureCatalog.defaultColor(for: category)
        let request = FurnitureModelRequest(
            sourceURL: sourceURL,
            orientation: orientation,
            targetSize: nil,
            targetFront: .positiveZ,
            fallbackColor: color
        )
        let result: FurnitureModelResult
        do {
            result = try await furniture.modelBuilder.buildModel(request, forItemID: itemID)
        } catch is CancellationError {
            phase = .ready
            return nil
        } catch {
            phase = .failed(ModelUIMessage.text(for: error))
            return nil
        }

        let item = FurnitureItem(
            id: itemID,
            name: trimmedName,
            category: category,
            widthCm: result.size.widthCm,
            depthCm: result.size.depthCm,
            heightCm: result.size.heightCm,
            front: .positiveZ,
            color: color,
            source: .scanned,
            modelPath: result.modelPath,
            thumbnailPath: result.thumbnailPath,
            isVerified: true
        )
        let catalogStore = furniture.catalogStore
        do {
            let stored = try await BlockingWork.run { try catalogStore.save(item) }
            savedItem = stored
            statusMessage = result.wasSimplified
                ? "Saved. The model was simplified to keep it light, so it is one colour without textures."
                : "Saved."
            phase = .saved
            return stored
        } catch {
            // Best effort: the new files are orphans now. Report the save error, not this one.
            _ = try? await BlockingWork.run { try catalogStore.removeFiles(forItemID: itemID) }
            phase = .failed(ModelUIMessage.text(for: error))
            return nil
        }
    }
}
