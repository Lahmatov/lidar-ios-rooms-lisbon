import SceneKit
import UIKit
import ScanSpaceKit

/// Physically based SceneKit materials for procedural furniture parts and plan surfaces.
///
/// PBR materials need an environment to reflect, else metals and glossy panels look
/// black: every scene that uses them gets `SceneKitLightingRig.install(in:...)`.
@MainActor
enum ParametricSceneKitMaterials {
    /// A material for `role` in `color`: roughness, metalness and opacity from
    /// `role.surface`. Glass and lamp shades are double-sided and, when transparent, do
    /// not write depth (so what is behind them stays visible).
    static func material(for role: ParametricMaterialRole, color: FurnitureColor) -> SCNMaterial {
        let surface = role.surface
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = uiColor(color)
        material.roughness.contents = NSNumber(value: surface.roughness)
        material.metalness.contents = NSNumber(value: surface.metalness)
        if role == .glass || role == .lampShade {
            material.isDoubleSided = true
        }
        if surface.opacity < 1 {
            material.transparency = CGFloat(Swift.max(surface.opacity, 0))
            material.writesToDepthBuffer = false
        }
        if role == .screen {
            // A faint sheen, so a switched-off television still reads as a screen.
            material.clearCoat.contents = NSNumber(value: 0.4)
        }
        return material
    }

    /// A material for a wall, floor, door or scanned object finish.
    static func material(for finish: SurfaceFinish) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = uiColor(finish.color)
        material.roughness.contents = NSNumber(value: finish.roughness)
        material.metalness.contents = NSNumber(value: 0)
        return material
    }

    /// Window panes: light blue glass, seen from both sides.
    static func windowGlass() -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = UIColor(red: 0.70, green: 0.84, blue: 0.95, alpha: 1)
        material.roughness.contents = NSNumber(value: 0.05)
        material.metalness.contents = NSNumber(value: 0)
        material.transparency = 0.35
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        return material
    }

    static func uiColor(_ color: FurnitureColor, alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat(color.red), green: CGFloat(color.green), blue: CGFloat(color.blue), alpha: alpha)
    }

    // MARK: Environment

    private static var cachedEnvironment: UIImage?

    /// A tiny equirectangular sky-to-floor gradient (64 × 32 px), enough for physically
    /// based materials to pick up soft reflections. Built once.
    static var environmentImage: UIImage {
        if let cachedEnvironment { return cachedEnvironment }
        let image = makeEnvironmentImage()
        cachedEnvironment = image
        return image
    }

    private static func makeEnvironmentImage() -> UIImage {
        let size = CGSize(width: 64, height: 32)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [
                UIColor(red: 0.92, green: 0.95, blue: 1.00, alpha: 1).cgColor,
                UIColor(red: 0.98, green: 0.97, blue: 0.94, alpha: 1).cgColor,
                UIColor(red: 0.55, green: 0.52, blue: 0.48, alpha: 1).cgColor,
            ] as CFArray
            let locations: [CGFloat] = [0, 0.5, 1]
            guard let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations
            ) else { return }
            context.cgContext.drawLinearGradient(
                gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: []
            )
        }
    }
}

/// The one lighting set-up shared by the layout scene, the item preview and the
/// thumbnails: a gradient environment for reflections, a directional key light (with
/// soft shadows where wanted) and a soft ambient fill. Never combine it with
/// `autoenablesDefaultLighting`.
@MainActor
enum SceneKitLightingRig {
    /// Chosen in `Scene3DLighting`, so white surfaces are not clipped.
    static let keyIntensity = CGFloat(Scene3DLighting.standard.keyIntensity)
    static let ambientIntensity = CGFloat(Scene3DLighting.standard.ambientIntensity)
    static let environmentIntensity = CGFloat(Scene3DLighting.standard.environmentIntensity)
    /// For the viewer of photo-textured scans, which has no lights of this rig.
    static let scanViewerEnvironmentIntensity: CGFloat = 1.2
    static let keyDirection = simd_normalize(SIMD3<Float>(Scene3DLighting.standard.keyDirection))
    static let keyLightName = "lighting.key"
    static let ambientLightName = "lighting.ambient"

    /// Built from `Scene3DRenderSettings.shadows` with `init?(_:)`
    /// (`App/Platform/Performance/SceneKitViewSupport.swift`).
    struct Shadows: Equatable {
        /// Blur of the shadow edge, in shadow-map pixels.
        var radius: CGFloat = 4
        var sampleCount = 8
        var mapSide: CGFloat = 2048
        // NOTE: `.deferred` gives softer shadows and is required by `.shadowOnly`
        // materials; `.forward` is the cheap default. Check both on device.
        var mode: SCNShadowMode = .forward
    }

    /// Adds the environment, key and ambient lights to `scene` around a subject centred
    /// at `center` with bounding radius `radius` (metres). `shadows == nil` disables
    /// shadow casting (thumbnails, Fast without shadows). Returns the key light's node:
    /// the only light that can cast shadows (the ambient fill never does).
    @discardableResult
    static func install(
        in scene: SCNScene, center: SIMD3<Float>, radius: Float, shadows: Shadows? = Shadows()
    ) -> SCNNode {
        let safeRadius = safe(radius)
        scene.lightingEnvironment.contents = ParametricSceneKitMaterials.environmentImage
        scene.lightingEnvironment.intensity = environmentIntensity

        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = ambientIntensity
        ambient.color = UIColor(white: 1, alpha: 1)
        let ambientNode = SCNNode()
        ambientNode.name = ambientLightName
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        let key = SCNLight()
        key.type = .directional
        key.intensity = keyIntensity
        key.color = UIColor(red: 1, green: 0.97, blue: 0.92, alpha: 1)
        configureShadows(of: key, shadows: shadows, radius: safeRadius)
        let keyNode = SCNNode()
        keyNode.name = keyLightName
        keyNode.light = key
        keyNode.simdPosition = center + keyDirection * (safeRadius * 4)
        scene.rootNode.addChildNode(keyNode)
        keyNode.simdLook(at: center)
        return keyNode
    }

    /// Turns the key light's shadows on (with the given map, blur and samples) or off.
    /// Also used when the graphics quality changes, so the rig is never installed twice.
    static func configureShadows(of key: SCNLight, shadows: Shadows?, radius: Float) {
        let safeRadius = safe(radius)
        guard let shadows else {
            key.castsShadow = false
            return
        }
        key.castsShadow = true
        key.shadowMode = shadows.mode
        key.shadowRadius = shadows.radius
        key.shadowSampleCount = shadows.sampleCount
        key.shadowMapSize = CGSize(width: shadows.mapSide, height: shadows.mapSide)
        key.shadowColor = UIColor(white: 0, alpha: 0.45)
        key.automaticallyAdjustsShadowProjection = true
        key.maximumShadowDistance = CGFloat(safeRadius * 8)
        key.orthographicScale = CGFloat(safeRadius * 1.2)
    }

    private static func safe(_ radius: Float) -> Float {
        radius.isFinite && radius > 0 ? radius : 1
    }
}
