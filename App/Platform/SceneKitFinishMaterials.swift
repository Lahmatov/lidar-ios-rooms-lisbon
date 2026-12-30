import SceneKit
import UIKit
import ScanSpaceKit

/// SceneKit materials for the chosen finishes (Phase 8, docs/adr/0005): plain colours, or
/// a small repeating image with the real size of the tiles or boards. Same lighting model
/// as every other plan surface. Get them from `SceneKitResourceRegistry.material(for:)`
/// with a key made here; never change one that was handed out.
@MainActor
enum SceneKitFinishMaterials {
    /// Texture coordinates of floors and ceilings are plan metres, so one material fits
    /// every room.
    static let metreCoordinates = SIMD2<Double>(1, 1)
    private static let anisotropy: CGFloat = 8

    /// The registry key of `look`.
    /// - Parameters:
    ///   - size: metres covered by texture coordinates 0...1: the width and height of a
    ///     wall piece, `metreCoordinates` for floors and ceilings.
    ///   - showsPattern: `false` in Fast mode: a plain colour without a texture, shared by
    ///     every surface of that colour whatever its size.
    static func key(
        for look: Scene3DSurfaceLook, size: SIMD2<Double>, isDoubleSided: Bool, showsPattern: Bool
    ) -> SceneKitResourceRegistry.MaterialKey {
        guard showsPattern, FinishPatternLayout(look.pattern) != nil else {
            return .finish(SurfaceFinish(color: look.color, roughness: look.roughness), isDoubleSided: isDoubleSided)
        }
        let quantised = SceneKitResourceRegistry.quantised(SIMD3<Double>(size.x, size.y, 1))
        return .pattern(look, size: SIMD2<Double>(quantised.x, quantised.y), isDoubleSided: isDoubleSided)
    }

    /// A new material showing `image`, the repeating cell of `layout`, on a surface whose
    /// texture coordinates 0...1 cover `size` metres.
    static func patternMaterial(
        for look: Scene3DSurfaceLook, layout: FinishPatternLayout, image: UIImage, size: SIMD2<Double>
    ) -> SCNMaterial {
        let finish = SurfaceFinish(color: look.color, roughness: look.roughness)
        let material = ParametricSceneKitMaterials.material(for: finish)
        let diffuse = material.diffuse
        diffuse.contents = image
        diffuse.wrapS = .repeat
        diffuse.wrapT = .repeat
        diffuse.minificationFilter = .linear
        diffuse.magnificationFilter = .linear
        // Mip maps, else the joints flicker when seen from far away.
        diffuse.mipFilter = .linear
        diffuse.maxAnisotropy = anisotropy
        diffuse.contentsTransform = textureTransform(size: size, cell: layout.cellSize, isDiagonal: layout.isDiagonal)
        return material
    }

    /// Maps texture coordinates to pattern cells: scaled to metres (`size`), turned by 45
    /// degrees when `isDiagonal`, then divided by the cell size.
    // NOTE: Assumes SceneKit's row-vector convention (translation in m41...m43), i.e.
    // u' = u * m11 + v * m21 and v' = u * m12 + v * m22. Only the diagonal patterns depend
    // on it; check on device that diagonal tiles are square, not skewed.
    static func textureTransform(
        size: SIMD2<Double>, cell: SIMD2<Double>, isDiagonal: Bool
    ) -> SCNMatrix4 {
        let angle: Double = isDiagonal ? Double.pi / 4 : 0
        let cosine = cos(angle)
        let sine = sin(angle)
        var transform = SCNMatrix4Identity
        transform.m11 = Float(size.x * cosine / cell.x)
        transform.m21 = Float(size.y * sine / cell.x)
        transform.m12 = Float(-size.x * sine / cell.y)
        transform.m22 = Float(size.y * cosine / cell.y)
        return transform
    }
}
