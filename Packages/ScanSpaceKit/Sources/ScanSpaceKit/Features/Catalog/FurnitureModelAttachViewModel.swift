import Foundation
import Observation

extension ModelAxis {
    /// The order "Rotate upright" steps through: the file's own up first, then the other
    /// five axes, so six taps come back to where they started.
    static let uprightCycle: [ModelAxis] = [
        .positiveY, .positiveZ, .negativeZ, .positiveX, .negativeX, .negativeY
    ]

    /// The next axis in `uprightCycle`.
    public var nextInUprightCycle: ModelAxis {
        guard let index = Self.uprightCycle.firstIndex(of: self) else { return .positiveY }
        return Self.uprightCycle[(index + 1) % Self.uprightCycle.count]
    }
}

extension ModelOrientation {
    /// This orientation with the "up" axis advanced one step; `front` is kept.
    public func rotatedUpright() -> ModelOrientation {
        ModelOrientation(up: up.nextInUprightCycle, front: front)
    }
}

/// User-facing text for failures of the model pipeline, shared by both 3D-model sheets.
public enum ModelUIMessage {
    public static let gltfHint = "A .gltf file that refers to separate .bin or texture files can't be loaded from a single picked file. Use a GLB (or USDZ) file instead."

    public static func text(for error: any Error, sourceExtension: String? = nil) -> String {
        var text = error.localizedDescription
        if sourceExtension?.lowercased() == "gltf", error is FurnitureModelError || error is MeshError {
            text += " " + gltfHint
        }
        return text
    }
}

/// Drives "Attach own 3D model": the user picks a file (staged by the app), chooses what
/// is up and which side is the front, and the model is stored for the catalog item.
///
/// All 3D work goes through `FurnitureModelBuilding`; nothing here knows about SceneKit.
@MainActor
@Observable
public final class FurnitureModelAttachViewModel {
    public enum Phase: Equatable, Sendable {
        /// No file chosen yet.
        case idle
        case measuring
        case ready
        case building
        case saved
        /// User-facing message. The sheet offers a retry.
        case failed(String)
    }

    public let item: FurnitureItem
    public private(set) var phase: Phase = .idle
    public private(set) var sourceURL: URL?
    public private(set) var orientation: ModelOrientation = .identity
    /// Size (source units read as metres) and triangle count in the current orientation.
    public var measurement: FurnitureModelMeasurement? { sourceMeasurement?.turned(to: orientation) }
    public private(set) var savedItem: FurnitureItem?
    public private(set) var lengthUnit: LengthUnit

    /// The picked file as it is stored (`.identity`). Reading a large file takes seconds, so
    /// it is measured once per file and every orientation is derived from this.
    private var sourceMeasurement: FurnitureModelMeasurement?

    @ObservationIgnored private let furniture: FurnitureServices
    @ObservationIgnored private let settingsStore: any SettingsStore
    @ObservationIgnored private let locale: Locale
    /// Incremented by every measurement request; an older result must not be applied.
    @ObservationIgnored private var measureGeneration = 0
    @ObservationIgnored private var measureTask: Task<Void, Never>?

    public init(
        item: FurnitureItem,
        furniture: FurnitureServices,
        settingsStore: any SettingsStore,
        locale: Locale = .current
    ) {
        self.item = item
        self.furniture = furniture
        self.settingsStore = settingsStore
        self.locale = locale
        self.lengthUnit = settingsStore.load().lengthUnit
    }

    // MARK: Derived

    public var supportedFileExtensions: [String] { furniture.modelBuilder.supportedFileExtensions }

    /// `true` when an attach can start now.
    public var canAttach: Bool {
        guard sourceURL != nil, measurement != nil else { return false }
        switch phase {
        case .ready, .failed: return true
        case .idle, .measuring, .building, .saved: return false
        }
    }

    public var isBusy: Bool { phase == .measuring || phase == .building }

    /// Whether the stored model will be simplified (and lose its textures).
    public var willSimplify: Bool {
        (measurement?.triangleCount ?? 0) > FurnitureModelLimits.defaultTriangleBudget
    }

    public var simplifyNote: String? {
        guard willSimplify, let count = measurement?.triangleCount else { return nil }
        let budget = FurnitureModelLimits.defaultTriangleBudget
        return "This model has \(count.formatted(.number.locale(locale))) triangles. It will be simplified to about \(budget.formatted(.number.locale(locale))) and will lose its textures."
    }

    /// Tells the user that the model is fitted to the item's stored dimensions.
    public var stretchNote: String {
        let size = item.size
        let width = format(centimetres: size.widthCm)
        let depth = format(centimetres: size.depthCm)
        let height = format(centimetres: size.heightCm)
        return "The model will be stretched to this item's size: \(width) × \(depth) × \(height) (W × D × H)."
    }

    // MARK: Source and orientation

    /// Takes a staged local copy of the picked file and measures it. Resets the orientation.
    public func setSource(_ url: URL) async {
        let fileExtension = url.pathExtension.lowercased()
        guard supportedFileExtensions.contains(fileExtension) else {
            invalidateMeasurement()
            sourceURL = nil
            sourceMeasurement = nil
            phase = .failed(FurnitureModelError.unsupportedFile(url.lastPathComponent).localizedDescription)
            return
        }
        sourceURL = url
        orientation = .identity
        sourceMeasurement = nil
        savedItem = nil
        startMeasuring()
        await waitForMeasurement()
    }

    /// Cycles the "up" axis of the source model.
    public func rotateUpright() {
        setOrientation(orientation.rotatedUpright())
    }

    /// Chooses the side of the source model that is its front.
    public func setFront(_ front: FurnitureFront) {
        var next = orientation
        next.front = front
        setOrientation(next)
    }

    /// Waits for the measurement in flight, if any.
    public func waitForMeasurement() async {
        await measureTask?.value
    }

    /// Measures again after a failed measurement; after a failed attach it is a no-op
    /// (call `attach()` again).
    public func retryMeasurement() async {
        guard sourceURL != nil, measurement == nil else { return }
        startMeasuring()
        await waitForMeasurement()
    }

    public func dismissError() {
        guard case .failed = phase else { return }
        phase = (sourceURL != nil && measurement != nil) ? .ready : .idle
    }

    private func setOrientation(_ next: ModelOrientation) {
        guard sourceURL != nil, !isBuildingOrSaved, next != orientation else { return }
        orientation = next
        // A measurement in flight holds for every orientation.
        guard phase != .measuring else { return }
        guard sourceMeasurement != nil else { return startMeasuring() }
        phase = .ready
    }

    private var isBuildingOrSaved: Bool { phase == .building || phase == .saved }

    private func invalidateMeasurement() {
        measureGeneration += 1
        measureTask?.cancel()
        measureTask = nil
    }

    private func startMeasuring() {
        guard let url = sourceURL else { return }
        invalidateMeasurement()
        let generation = measureGeneration
        let builder = furniture.modelBuilder
        phase = .measuring
        measureTask = Task { [weak self] in
            let outcome: Result<FurnitureModelMeasurement, any Error>
            do {
                outcome = .success(try await builder.measure(sourceURL: url, orientation: .identity))
            } catch {
                outcome = .failure(error)
            }
            self?.finishMeasuring(outcome, generation: generation, sourceURL: url)
        }
    }

    private func finishMeasuring(
        _ outcome: Result<FurnitureModelMeasurement, any Error>,
        generation: Int,
        sourceURL url: URL
    ) {
        guard generation == measureGeneration else { return }
        switch outcome {
        case .success(let measured):
            sourceMeasurement = measured
            phase = .ready
        case .failure(let error):
            if error is CancellationError { return }
            sourceMeasurement = nil
            phase = .failed(ModelUIMessage.text(for: error, sourceExtension: url.pathExtension))
        }
    }

    // MARK: Attach

    /// Builds the model, stores it and saves the item (a built-in item becomes a user
    /// override). Returns the saved item, or `nil` when it failed or was cancelled.
    @discardableResult
    public func attach() async -> FurnitureItem? {
        guard canAttach, let sourceURL else { return nil }
        invalidateMeasurement()
        phase = .building

        let request = FurnitureModelRequest(
            sourceURL: sourceURL,
            orientation: orientation,
            targetSize: item.size,
            targetFront: item.front,
            fallbackColor: item.color
        )
        let result: FurnitureModelResult
        do {
            result = try await furniture.modelBuilder.buildModel(request, forItemID: item.id)
        } catch is CancellationError {
            phase = .ready
            return nil
        } catch {
            phase = .failed(ModelUIMessage.text(for: error, sourceExtension: sourceURL.pathExtension))
            return nil
        }

        var updated = item
        updated.modelPath = result.modelPath
        updated.thumbnailPath = result.thumbnailPath
        let store = furniture.catalogStore
        let toSave = updated
        do {
            let stored = try await BlockingWork.run { try store.save(toSave) }
            savedItem = stored
            phase = .saved
            return stored
        } catch {
            if item.modelPath == nil {
                // Best effort: the new files are orphans now. Report the save error, not this one.
                _ = try? await BlockingWork.run { try store.removeFiles(forItemID: toSave.id) }
            }
            phase = .failed(ModelUIMessage.text(for: error))
            return nil
        }
    }

    private func format(centimetres: Double) -> String {
        lengthUnit.format(meters: centimetres / FurnitureItem.centimetresPerMetre, locale: locale)
    }
}
