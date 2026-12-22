import SceneKit
import UIKit
import ScanSpaceKit

// Phase 7 (docs/adr/0003): every SceneKit view applies `Scene3DRenderSettings` and draws
// only when something changed. The settings are plain values from ScanSpaceKit; this file
// maps them onto SceneKit.

extension Scene3DRenderSettings.Antialiasing {
    var sceneKitMode: SCNAntialiasingMode {
        switch self {
        case .none: .none
        case .multisampling2X: .multisampling2X
        case .multisampling4X: .multisampling4X
        }
    }
}

extension SceneKitLightingRig.Shadows {
    /// The shadow set-up of `shadows`; `nil` for `.none` (no light casts shadows).
    /// Hard shadows are one unblurred sample per pixel: the cheapest shadow map.
    init?(_ shadows: Scene3DRenderSettings.Shadows) {
        switch shadows {
        case .none:
            return nil
        case .hard(let mapSide):
            self.init(radius: 0, sampleCount: 1, mapSide: CGFloat(mapSide))
        case .soft(let mapSide, let sampleCount, let radius):
            self.init(radius: CGFloat(radius), sampleCount: sampleCount, mapSide: CGFloat(mapSide))
        }
    }
}

/// Applies render settings to views and cameras.
@MainActor
enum SceneKitViewSettings {
    /// Antialiasing, frame rate and on-demand rendering. Nothing in the app's scenes
    /// animates on its own, so the view does not play; camera moves still redraw.
    static func apply(_ settings: Scene3DRenderSettings, to view: SCNView) {
        view.antialiasingMode = settings.antialiasing.sceneKitMode
        view.preferredFramesPerSecond = settings.preferredFramesPerSecond
        view.rendersContinuously = false
        view.isPlaying = false
    }

    /// No HDR and no bloom in either quality; screen-space ambient occlusion only where
    /// the scene asks for it (the layout scene) and only when the quality has it.
    static func apply(_ settings: Scene3DRenderSettings, to camera: SCNCamera, usesAmbientOcclusion: Bool) {
        camera.wantsHDR = settings.usesHDR
        camera.bloomIntensity = 0
        camera.screenSpaceAmbientOcclusionIntensity = usesAmbientOcclusion
            ? CGFloat(settings.ambientOcclusionIntensity)
            : 0
    }
}

/// An `SCNView` that renders only on change and is paused while it is not in a window
/// or the app is not active. Representables create it instead of a plain `SCNView`,
/// call `apply(_:)` with the environment's quality and `setAppActive(_:)` with the scene
/// phase, and `releaseScene()` in `dismantleUIView`.
final class RenderPausingSCNView: SCNView {
    private(set) var isAppActive = true
    /// The quality whose settings are on the view; `nil` before the first `apply(_:)`.
    private(set) var appliedQuality: GraphicsQuality?
    /// Bumped by every `playTemporarily(for:)`, so only the latest one stops playing.
    private var playGeneration = 0

    /// `true` while nothing should render: no window or the app is in the background.
    var isSuspended: Bool { window == nil || !isAppActive }

    override var scene: SCNScene? {
        didSet { updateSuspension() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateSuspension()
    }

    /// Applies the settings of `quality` when they are not on the view yet.
    /// - Returns: `true` when the settings changed (callers update their scene too).
    @discardableResult
    func apply(_ quality: GraphicsQuality) -> Bool {
        guard quality != appliedQuality else { return false }
        appliedQuality = quality
        SceneKitViewSettings.apply(Scene3DRenderSettings.settings(for: quality), to: self)
        return true
    }

    func setAppActive(_ isActive: Bool) {
        guard isActive != isAppActive else { return }
        isAppActive = isActive
        updateSuspension()
    }

    /// Lets scene time run for `duration` seconds (an animated camera move), then stops
    /// again. A later call extends the time.
    // NOTE: Assumes implicit `SCNTransaction` animations need a playing view to advance
    // while `rendersContinuously` is false. If camera moves animate without it on device,
    // this is merely redundant.
    func playTemporarily(for duration: TimeInterval) {
        playGeneration &+= 1
        let generation = playGeneration
        if !isSuspended { isPlaying = true }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard let self, self.playGeneration == generation else { return }
            self.isPlaying = false
        }
    }

    /// Drops the scene and the camera so their nodes and GPU buffers can be freed.
    func releaseScene() {
        isPlaying = false
        delegate = nil
        pointOfView = nil
        scene = nil
    }

    private func updateSuspension() {
        let suspended = isSuspended
        if let scene, scene.isPaused != suspended { scene.isPaused = suspended }
        if suspended, isPlaying { isPlaying = false }
    }
}
