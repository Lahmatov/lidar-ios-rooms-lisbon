#if !targetEnvironment(simulator)
import Foundation
import RealityKit
import ScanSpaceKit
import os

/// Attached catalog models (`<catalog>/<itemId>/model.usdz`) for the AR try-on. Every
/// file is loaded once per session and handed out as clones that share meshes and
/// textures; a file that failed is not read again. The RealityKit counterpart of
/// `FurnitureModelNodeCache`; the session's catalog does not change while it runs, so a
/// file is known by its path alone.
@MainActor
final class ARTryOnModelLoader {
    private static let log = Logger(subsystem: "ScanSpace", category: "ARTryOn")

    private let performance: any PerformanceRecording
    private var prototypes = LRUCache<URL, Entity>(countLimit: 32)
    private var failures: Set<URL> = []
    private var inFlight: [URL: Task<Entity?, Never>] = [:]

    init(performance: any PerformanceRecording) {
        self.performance = performance
    }

    /// A fresh copy of the model, not fitted yet; `nil` when the path is unsafe, the file
    /// is missing or RealityKit can't read it (the caller keeps the procedural model).
    func entity(forRelativePath relativePath: String, inCatalog catalogDirectory: URL) async -> Entity? {
        guard let url = CatalogLayout.resolve(relativePath: relativePath, inCatalog: catalogDirectory),
              !failures.contains(url)
        else { return nil }
        if let prototype = prototypes.value(forKey: url) { return prototype.clone(recursive: true) }
        let task = inFlight[url] ?? startLoading(url)
        return await task.value?.clone(recursive: true)
    }

    /// Cancels pending loads and forgets every model.
    func removeAll() {
        inFlight.values.forEach { $0.cancel() }
        inFlight = [:]
        prototypes.removeAll()
        failures = []
    }

    private func startLoading(_ url: URL) -> Task<Entity?, Never> {
        let task = Task<Entity?, Never> { [weak self, performance] in
            let span = performance.begin(.modelLoad)
            defer { performance.end(span) }
            do {
                // iOS 18: reads the file off the main actor.
                let entity = try await Entity(contentsOf: url)
                guard !Task.isCancelled, let self else { return nil }
                self.inFlight[url] = nil
                self.prototypes.insert(entity, forKey: url)
                return entity
            } catch {
                guard !Task.isCancelled, let self else { return nil }
                Self.log.error("Couldn't load an attached model: \(error.localizedDescription, privacy: .private)")
                self.inFlight[url] = nil
                self.failures.insert(url)
                return nil
            }
        }
        inFlight[url] = task
        return task
    }
}
#endif
