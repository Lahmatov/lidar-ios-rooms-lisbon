import Foundation
import simd

/// Light levels of the 3D scenes (layout, item preview, thumbnails), as plain numbers so
/// the exposure can be checked without a renderer.
///
/// The scenes are drawn without tone mapping, so a surface that receives more light than
/// "1" is clipped to flat white, and white walls and white furniture then lose their edges
/// and shadows. The levels are chosen so an upward surface in full key light receives just
/// under 1: it shows about its own colour, and everything else is darker.
///
/// Intensities are in SceneKit's units: 1,000 lights a surface facing the light with 1.
/// The environment's factor multiplies an image whose brightest part is about 1.
public struct Scene3DLighting: Equatable, Sendable {
    public var keyIntensity: Double
    public var ambientIntensity: Double
    public var environmentIntensity: Double
    /// From the subject towards the key light (any length).
    public var keyDirection: SIMD3<Double>

    public init(
        keyIntensity: Double,
        ambientIntensity: Double,
        environmentIntensity: Double,
        keyDirection: SIMD3<Double>
    ) {
        self.keyIntensity = keyIntensity
        self.ambientIntensity = ambientIntensity
        self.environmentIntensity = environmentIntensity
        self.keyDirection = keyDirection
    }

    /// The key light comes from the front-right and above, like a window light.
    // NOTE: Calculated, not measured. Compare white walls and white furniture on a device
    // with the 2D plan's colours.
    public static let standard = Scene3DLighting(
        keyIntensity: 600,
        ambientIntensity: 120,
        environmentIntensity: 0.4,
        keyDirection: SIMD3<Double>(0.45, 1, 0.65)
    )

    static let fullIntensity: Double = 1000

    /// The most light a matt surface facing `normal` receives (1 shows its own colour,
    /// more is clipped for white), with or without the key light.
    public func light(onSurfaceFacing normal: SIMD3<Double>, isInKeyLight: Bool) -> Double {
        let fill: Double = ambientIntensity / Self.fullIntensity + environmentIntensity
        guard isInKeyLight else { return fill }
        let cosine: Double = simd_dot(simd_normalize(normal), simd_normalize(keyDirection))
        return fill + keyIntensity / Self.fullIntensity * Swift.max(cosine, 0)
    }
}
