#if !targetEnvironment(simulator)
import Foundation
import RealityKit
import ScanSpaceKit
import os

/// The furniture and the marks in the camera view: one wrapper entity per item id under
/// the world anchor, with the rendering rule and the diffing of `FloorPlanFurnitureLayer`.
///
/// - Attached model > procedural model > box. The procedural model stands in until the
///   file is loaded, then the content is swapped inside the same wrapper.
/// - An item that looks the same keeps its entity and only gets its pose.
/// - The pose reaches RealityKit only through `ARTryOnEntityFactory.apply(_:to:)`.
extension LiveARTryOnSession {
    /// One shown item. `item.pose` is where it stands now, also during a gesture.
    struct ItemEntry {
        var item: ARTryOnItem
        let wrapper: Entity
        /// Identifies this build, so late results for a replaced entry are ignored.
        let token: UUID
        /// The model, procedural model or box shown now; `nil` for the few milliseconds
        /// until the procedural model is built.
        var content: Entity?
        var showsAttachedModel = false
        var loadTask: Task<Void, Never>?
    }

    private static let contentLog = Logger(subsystem: "ScanSpace", category: "ARTryOn")

    // MARK: Items

    func setItems(_ items: [ARTryOnItem]) {
        guard runState != .stopped else { return }
        var remaining = entries
        var next: [UUID: ItemEntry] = [:]
        var added: [UUID] = []
        for item in items where next[item.id] == nil && item.isDrawable {
            let previous = remaining.removeValue(forKey: item.id)
            var shown = item
            if let previous, liveGesture?.itemID == item.id { shown.pose = previous.item.pose }
            if var kept = previous, kept.item.looksTheSame(as: item) {
                kept.item = shown
                ARTryOnEntityFactory.apply(shown.pose, to: kept.wrapper)
                next[item.id] = kept
                continue
            }
            if let previous { discard(previous) }
            next[item.id] = makeEntry(for: shown)
            added.append(item.id)
        }
        for entry in remaining.values {
            discard(entry)
            if liveGesture?.itemID == entry.item.id { liveGesture = nil }
        }
        entries = next
        updateOutline()
        guard !added.isEmpty else { return }
        buildPlaceholders(for: added)
        for id in added { startLoadingModel(for: id) }
    }

    func setPose(_ pose: FurniturePose3D, forItemID id: UUID) {
        // The finger wins: the end of the gesture reports the final pose.
        guard liveGesture?.itemID != id else { return }
        movePose(ofItem: id, to: pose)
    }

    /// Moves one shown item without telling anyone (buttons and gesture ticks).
    func movePose(ofItem id: UUID, to pose: FurniturePose3D) {
        guard pose.isFinite, let wrapper = entries[id]?.wrapper else { return }
        entries[id]?.item.pose = pose
        ARTryOnEntityFactory.apply(pose, to: wrapper)
    }

    /// Everything goes (the session stopped).
    func removeAllContent() {
        buildTasks.values.forEach { $0.cancel() }
        buildTasks = [:]
        entries.values.forEach(discard)
        entries = [:]
        modelLoader.removeAll()
        proceduralPrototypes.removeAll()
        selectedItemID = nil
        updateOutline()
        markers = []
        removeChildren(of: markersRoot)
        removeChildren(of: root)
        root.removeFromParent()
    }

    private func makeEntry(for item: ARTryOnItem) -> ItemEntry {
        let wrapper = ARTryOnEntityFactory.makeWrapper(id: item.id, size: item.size)
        ARTryOnEntityFactory.apply(item.pose, to: wrapper)
        root.addChild(wrapper)
        return ItemEntry(item: item, wrapper: wrapper, token: UUID())
    }

    private func discard(_ entry: ItemEntry) {
        entry.loadTask?.cancel()
        entry.wrapper.removeFromParent()
    }

    private func removeChildren(of entity: Entity) {
        for child in Array(entity.children) { child.removeFromParent() }
    }

    private func show(_ content: Entity, in id: UUID) {
        guard let entry = entries[id] else { return }
        entry.content?.removeFromParent()
        entry.wrapper.addChild(content)
        entries[id]?.content = content
    }

    // MARK: Procedural models

    /// Gives the entries `ids` their procedural model or box. Meshes are computed off the
    /// main actor, one batch per `setItems`, and each distinct model once.
    private func buildPlaceholders(for ids: [UUID]) {
        let span = performance.begin(.arContentBuild)
        let pending: [(id: UUID, token: UUID)] = ids.compactMap { id in
            entries[id].map { (id: id, token: $0.token) }
        }
        let wanted = Set(pending.compactMap { entries[$0.id]?.item.parametric })
        let missing = wanted.filter { !proceduralPrototypes.contains($0) }
        guard !missing.isEmpty else {
            showPlaceholders(for: pending)
            performance.end(span, count: pending.count)
            return
        }
        let taskID = UUID()
        buildTasks[taskID] = Task { [weak self] in
            let models = await ARTryOnProceduralModel.makeAll(for: missing)
            guard !Task.isCancelled, let self else { return }
            self.buildTasks[taskID] = nil
            self.keepPrototypes(of: models)
            self.showPlaceholders(for: pending)
            self.performance.end(span, count: pending.count)
        }
    }

    private func keepPrototypes(of models: [ParametricModelRequest: ARTryOnProceduralModel]) {
        for (request, model) in models where !model.buffers.groups.isEmpty {
            do {
                proceduralPrototypes.insert(try ARTryOnEntityFactory.makeProcedural(model), forKey: request)
            } catch {
                // The item is drawn as a box.
                Self.contentLog.error("A procedural mesh was refused: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func showPlaceholders(for pending: [(id: UUID, token: UUID)]) {
        for (id, token) in pending {
            // Replaced, removed, or its attached model was faster.
            guard let entry = entries[id], entry.token == token, !entry.showsAttachedModel else { continue }
            show(placeholder(for: entry.item), in: id)
        }
    }

    private func placeholder(for item: ARTryOnItem) -> Entity {
        if let request = item.parametric, let prototype = proceduralPrototypes.value(forKey: request) {
            return prototype.clone(recursive: true)
        }
        return ARTryOnEntityFactory.makeBox(size: item.size, color: item.color)
    }

    // MARK: Attached models

    private func startLoadingModel(for id: UUID) {
        guard let entry = entries[id], let path = entry.item.modelPath, let catalogDirectory else { return }
        let loader = modelLoader
        let token = entry.token
        entries[id]?.loadTask = Task { [weak self] in
            let model = await loader.entity(forRelativePath: path, inCatalog: catalogDirectory)
            guard !Task.isCancelled, let model, let self else { return }
            self.finishLoading(model, id: id, token: token)
        }
    }

    private func finishLoading(_ model: Entity, id: UUID, token: UUID) {
        guard let entry = entries[id], entry.token == token,
              let content = ARTryOnEntityFactory.fitted(model, to: entry.item.size)
        else { return }
        entries[id]?.showsAttachedModel = true
        entries[id]?.loadTask = nil
        show(content, in: id)
    }

    // MARK: Selection

    func setSelectedItem(_ id: UUID?) {
        guard runState != .stopped, id != selectedItemID else { return }
        selectedItemID = id
        updateOutline()
    }

    /// Puts the outline on the selected item's current wrapper, rebuilt when the wrapper or
    /// the size changed.
    private func updateOutline() {
        let entry = selectedItemID.flatMap { entries[$0] }
        if let entry, let outline, outline.parent === entry.wrapper, outlinedSize == entry.item.size { return }
        outline?.removeFromParent()
        outline = nil
        outlinedSize = nil
        guard let entry else { return }
        let marker = ARTryOnEntityFactory.makeOutline(size: entry.item.size)
        entry.wrapper.addChild(marker)
        outline = marker
        outlinedSize = entry.item.size
    }

    // MARK: Floor marks

    func setMarkers(_ markers: [ARTryOnMarker]) {
        guard runState != .stopped, markers != self.markers else { return }
        self.markers = markers
        removeChildren(of: markersRoot)
        let cameraYaw = cameraPose()?.yawRadians ?? 0
        for marker in markers {
            let position = marker.position
            guard position.x.isFinite, position.y.isFinite, position.z.isFinite else { continue }
            markersRoot.addChild(ARTryOnEntityFactory.makeMarker(marker, cameraYaw: cameraYaw))
        }
    }

    /// Shows or hides what is not furniture (for the photo).
    func setHelpersVisible(_ isVisible: Bool) {
        markersRoot.isEnabled = isVisible
        outline?.isEnabled = isVisible
    }
}
#endif
