import Foundation

/// The session's life: permission, events, options, pausing, closing and the photo.
extension ARTryOnViewModel {
    // MARK: Start and events

    /// Checks the camera permission and starts the session. Only the first call counts.
    public func start() async {
        guard !didRequestStart, !isClosed else { return }
        didRequestStart = true
        guard let session, support.isSupported else {
            phase = .unsupported
            return
        }
        let isAllowed = await isCameraAllowed()
        // The screen may have been closed while the system asked.
        guard !isClosed else { return }
        guard isAllowed else {
            phase = .cameraDenied
            return
        }
        run(session)
    }

    private func isCameraAllowed() async -> Bool {
        switch cameraAuthorizer.access {
        case .granted: return true
        case .denied: return false
        case .undetermined: return await cameraAuthorizer.requestAccess()
        }
    }

    private func run(_ session: any ARTryOnSessionControlling) {
        // Subscribe before starting so no early event is missed.
        let stream = session.events()
        eventsTask = Task { [weak self] in
            for await event in stream {
                // A cancelled task may still receive buffered events; drop them.
                guard let self, !Task.isCancelled else { return }
                self.handle(event)
            }
        }
        activeOptions = effectiveOptions
        do {
            try session.start(options: activeOptions)
            isRunning = true
            phase = .findingFloor
            syncInteraction()
        } catch {
            fail(Self.message(for: error))
        }
    }

    func handle(_ event: ARTryOnSessionEvent) {
        guard isRunning else { return }
        switch event {
        case .trackingChanged(let quality):
            if tracking != quality { tracking = quality }
        case .floorDetected:
            hasFoundFloor = true
            if phase == .findingFloor { phase = .ready }
        case .interrupted:
            phase = .interrupted
        case .interruptionEnded:
            // The room is found again through `.limited(.relocalizing)`, which has its
            // own advice; what was placed is kept meanwhile.
            if phase == .interrupted { phase = hasFoundFloor ? .ready : .findingFloor }
        case .failed(let message):
            fail(message)
        case .thermalChanged(let level):
            if thermal != level { thermal = level }
            applyOptions()
        case .floorTapped(let hit):
            floorWasTapped(hit)
        case .itemTapped(let id):
            select(itemID: id)
        case .itemMoved(let id, let pose):
            itemWasMoved(id, to: pose)
        }
        syncInteraction()
    }

    /// Tells the session what touches do, when that changed.
    func syncInteraction() {
        guard isRunning else { return }
        let wanted = interaction
        guard sentInteraction != wanted else { return }
        sentInteraction = wanted
        session?.setInteraction(wanted)
    }

    private func fail(_ message: String) {
        isRunning = false
        phase = .failed(message)
        stopSession()
    }

    static func message(for error: any Error) -> String {
        (error as? any LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    // MARK: Occlusion and heat

    /// Occlusion can be switched on: the device has LiDAR and is not too warm.
    public var canUseOcclusion: Bool {
        support.supportsSceneReconstruction && !thermal.reducesEffects
    }

    /// Real objects hide the furniture behind them right now.
    public var isOcclusionOn: Bool { wantsOcclusion && canUseOcclusion }

    /// Why the switch cannot be turned on; `nil` when it can.
    public var occlusionUnavailableReason: String? {
        guard support.supportsSceneReconstruction else { return ARTryOnTexts.occlusionNeedsLiDAR }
        return thermal.reducesEffects ? ARTryOnTexts.occlusionOffHeat : nil
    }

    /// One line while heat reduces the effects; `nil` on a device that has none to reduce.
    public var thermalNote: String? {
        support.supportsSceneReconstruction && thermal.reducesEffects ? ARTryOnTexts.thermalNote : nil
    }

    /// Off is always possible, on only when `canUseOcclusion`.
    public func setOcclusion(_ isOn: Bool) {
        guard !isOn || canUseOcclusion else { return }
        if wantsOcclusion != isOn { wantsOcclusion = isOn }
        applyOptions()
    }

    private var effectiveOptions: ARTryOnSessionOptions {
        ARTryOnSessionOptions.effective(
            wantsOcclusion: wantsOcclusion,
            supportsSceneReconstruction: support.supportsSceneReconstruction,
            thermal: thermal
        )
    }

    /// Sends the options when they changed. A paused session ignores updates, so they
    /// wait for `sceneBecameActive()`.
    private func applyOptions() {
        let options = effectiveOptions
        guard isRunning, !isPaused, options != activeOptions else { return }
        activeOptions = options
        session?.update(options: options)
    }

    // MARK: Leaving and closing

    /// The app is no longer in front: the camera pauses.
    public func sceneBecameInactive() {
        guard isRunning, !isPaused else { return }
        isPaused = true
        session?.pause()
    }

    public func sceneBecameActive() {
        guard isRunning, isPaused else { return }
        isPaused = false
        session?.resume()
        applyOptions()
    }

    /// The screen goes away: stops the session for good. Safe at any time, also twice.
    public func close() {
        guard !isClosed else { return }
        isClosed = true
        isRunning = false
        pendingPhoto = nil
        stopSession()
    }

    private func stopSession() {
        guard !didStop else { return }
        didStop = true
        eventsTask?.cancel()
        eventsTask = nil
        session?.stop()
    }

    // MARK: Photo

    public var canTakePhoto: Bool { phase == .ready && isRunning && !isTakingPhoto }

    /// Takes a photo of the camera view with the furniture and holds it in memory. The
    /// session leaves the outline and the floor marks out of it.
    public func takePhoto() async {
        guard canTakePhoto, let session else { return }
        clearNotice()
        isTakingPhoto = true
        defer { isTakingPhoto = false }
        do {
            let data = try await session.capturePhoto()
            // Closed or failed meanwhile: the photo is dropped.
            guard isRunning else { return }
            pendingPhoto = data
        } catch {
            guard isRunning else { return }
            show(Self.message(for: error))
        }
    }

    public func discardPhoto() {
        pendingPhoto = nil
    }
}
