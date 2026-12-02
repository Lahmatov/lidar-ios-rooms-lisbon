import CoreGraphics
import Foundation
import ImageIO
import Metal
import SceneKit
import simd
import UIKit
import UniformTypeIdentifiers
import ScanSpaceKit

/// `FurnitureThumbnailRendering` with an off-screen `SCNRenderer`: the stored model seen
/// from the front-right and slightly above, on a light neutral background, written as a
/// JPEG atomically (temp file next to the target, then replace).
///
/// Actor hops are explicit: the USDZ is parsed on a GCD thread (`BlockingWork.run`), the
/// scene is rendered on the main actor (SceneKit rendering objects are safest there), and
/// the JPEG is encoded and written on a GCD thread again.
struct SceneKitFurnitureThumbnailRenderer: FurnitureThumbnailRendering {
    /// Vertical field of view of the thumbnail camera, in degrees.
    static let fieldOfViewDegrees: Float = 30
    /// Direction from the model towards the camera: right (+X), up, front (+Z).
    static let viewDirection = simd_normalize(SIMD3<Float>(0.75, 0.5, 1))
    /// Extra room around the model's bounding sphere.
    static let framingMargin: Float = 1.12
    static let jpegQuality = 0.85

    init() {}

    func renderThumbnail(ofModelAt modelURL: URL, to outputURL: URL, maxPixelSize: Int) async throws {
        guard maxPixelSize > 0 else {
            throw FurnitureModelError.writeFailed("The thumbnail size must be positive.")
        }
        let loaded = try await BlockingWork.run {
            try SceneHandoff(scene: SceneKitModelFiles.loadScene(from: modelURL))
        }
        try Task.checkCancellation()
        let rendered = try await MainActor.run {
            try Self.render(loaded, pixelSize: maxPixelSize)
        }
        try Task.checkCancellation()
        try await BlockingWork.run {
            let image = try Self.downscaled(rendered.image, maxPixelSize: maxPixelSize)
            try Self.writeJPEG(image, to: outputURL)
        }
    }

    // MARK: - Rendering (main actor)

    @MainActor
    private static func render(_ handoff: SceneHandoff, pixelSize: Int) throws -> ImageHandoff {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw FurnitureModelError.writeFailed("This device can't render 3D previews.")
        }
        let scene = handoff.scene
        scene.background.contents = UIColor(white: 0.94, alpha: 1)

        let bounds = scene.rootNode.boundingBox
        let minimum = SIMD3<Float>(bounds.min.x, bounds.min.y, bounds.min.z)
        let maximum = SIMD3<Float>(bounds.max.x, bounds.max.y, bounds.max.z)
        let center = (minimum + maximum) * 0.5
        var radius = simd_length(maximum - minimum) * 0.5
        if !radius.isFinite || radius <= 0 { radius = 0.5 }

        let camera = SCNCamera()
        camera.fieldOfView = CGFloat(fieldOfViewDegrees)
        camera.zNear = Double(radius) * 0.01
        camera.zFar = Double(radius) * 20
        let halfAngle = fieldOfViewDegrees * .pi / 360
        let distance = radius / sin(halfAngle) * framingMargin
        let cameraNode = SCNNode()
        cameraNode.camera = camera
        cameraNode.simdPosition = center + viewDirection * distance
        cameraNode.simdLook(at: center)
        scene.rootNode.addChildNode(cameraNode)
        addLights(to: scene, center: center, radius: radius)

        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = cameraNode
        renderer.autoenablesDefaultLighting = false
        // NOTE: The snapshot size is assumed to be in pixels (no screen scale); larger
        // results are downscaled before writing.
        let size = CGSize(width: pixelSize, height: pixelSize)
        let image = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
        guard let cgImage = image.cgImage else {
            throw FurnitureModelError.writeFailed("The preview could not be rendered.")
        }
        return ImageHandoff(image: cgImage)
    }

    @MainActor
    private static func addLights(to scene: SCNScene, center: SIMD3<Float>, radius: Float) {
        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 450
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        let key = SCNLight()
        key.type = .directional
        key.intensity = 900
        let keyNode = SCNNode()
        keyNode.light = key
        let keyDirection = simd_normalize(SIMD3<Float>(0.4, 1, 0.8))
        keyNode.simdPosition = center + keyDirection * (radius * 4)
        keyNode.simdLook(at: center)
        scene.rootNode.addChildNode(keyNode)
    }

    // MARK: - Image output (GCD thread)

    /// `image` scaled down so its longest edge is at most `maxPixelSize`.
    static func downscaled(_ image: CGImage, maxPixelSize: Int) throws -> CGImage {
        let longest = Swift.max(image.width, image.height)
        guard longest > maxPixelSize else { return image }
        let scale = Double(maxPixelSize) / Double(longest)
        let width = Swift.max(1, Int((Double(image.width) * scale).rounded(.down)))
        let height = Swift.max(1, Int((Double(image.height) * scale).rounded(.down)))
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            throw FurnitureModelError.writeFailed("The preview could not be scaled.")
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let scaled = context.makeImage() else {
            throw FurnitureModelError.writeFailed("The preview could not be scaled.")
        }
        return scaled
    }

    /// Writes `image` as JPEG to a temp file next to `outputURL`, then moves it in place,
    /// so a failed write never leaves a broken thumbnail.
    static func writeJPEG(_ image: CGImage, to outputURL: URL) throws {
        let fileManager = FileManager.default
        let directory = outputURL.deletingLastPathComponent()
        let temporaryURL = directory.appending(
            path: ".thumbnail-\(UUID().uuidString).jpg",
            directoryHint: .notDirectory
        )
        defer { try? fileManager.removeItem(at: temporaryURL) }

        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw FurnitureModelError.writeFailed("Couldn't create the preview folder.")
        }
        guard let destination = CGImageDestinationCreateWithURL(
            temporaryURL as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw FurnitureModelError.writeFailed("Couldn't create the preview file.")
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: jpegQuality]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw FurnitureModelError.writeFailed("Couldn't write the preview.")
        }
        do {
            // NOTE: replaceItemAt on an existing file is atomic on Apple platforms (same
            // assumption as ImageIOThumbnailGenerator).
            if fileManager.fileExists(atPath: outputURL.path(percentEncoded: false)) {
                _ = try fileManager.replaceItemAt(outputURL, withItemAt: temporaryURL)
            } else {
                try fileManager.moveItem(at: temporaryURL, to: outputURL)
            }
        } catch {
            throw FurnitureModelError.writeFailed("Couldn't save the preview.")
        }
    }
}

/// Hands a freshly loaded scene from the loading thread to the main actor. The loader
/// keeps no reference, so the scene is never used from two threads at once.
private struct SceneHandoff: @unchecked Sendable {
    let scene: SCNScene
}

/// Hands the rendered image back to a GCD thread for encoding. `CGImage` is immutable.
private struct ImageHandoff: @unchecked Sendable {
    let image: CGImage
}
