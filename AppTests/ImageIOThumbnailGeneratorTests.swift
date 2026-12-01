import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ScanSpace

/// Runs the real ImageIO encoder/decoder (hosted in the app, works in the Simulator).
/// Each test gets its own temp folder.
@Suite("ImageIOThumbnailGenerator")
struct ImageIOThumbnailGeneratorTests {
    let root: URL
    let imagesDirectory: URL
    let outputURL: URL
    let generator = ImageIOThumbnailGenerator()

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "ScanSpaceTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        imagesDirectory = root.appending(path: "Images", directoryHint: .isDirectory)
        outputURL = root.appending(path: "thumbnail.jpg", directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
    }

    // MARK: Helpers

    private func removeRoot() {
        try? FileManager.default.removeItem(at: root)
    }

    /// Writes a solid-colour PNG of the given size.
    private func writePNG(named name: String, width: Int, height: Int) throws {
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())

        let url = imagesDirectory.appending(path: name, directoryHint: .notDirectory)
        let destination = try #require(CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    /// Pixel size of the image at `url`.
    private func pixelSize(of url: URL) throws -> (width: Int, height: Int) {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return (image.width, image.height)
    }

    // MARK: Tests

    @Test func writesDownscaledJPEG() throws {
        defer { removeRoot() }
        try writePNG(named: "IMG_0001.png", width: 1200, height: 800)

        try generator.makeThumbnail(fromImagesIn: imagesDirectory, to: outputURL, maxPixelSize: 256)

        #expect(FileManager.default.fileExists(atPath: outputURL.path(percentEncoded: false)))
        let size = try pixelSize(of: outputURL)
        #expect(max(size.width, size.height) <= 256)
        #expect(size.width > size.height, "Aspect ratio is kept")

        let source = try #require(CGImageSourceCreateWithURL(outputURL as CFURL, nil))
        let type = try #require(CGImageSourceGetType(source))
        #expect(type as String == UTType.jpeg.identifier)
    }

    @Test func usesFirstImageByNameAndIgnoresOtherFiles() throws {
        defer { removeRoot() }
        // Portrait first by name, landscape second: the thumbnail must be portrait.
        try writePNG(named: "IMG_2.png", width: 400, height: 800)
        try writePNG(named: "IMG_10.png", width: 1200, height: 800)
        try Data("not an image".utf8).write(to: imagesDirectory.appending(path: "A-notes.txt"))

        try generator.makeThumbnail(fromImagesIn: imagesDirectory, to: outputURL, maxPixelSize: 128)

        let size = try pixelSize(of: outputURL)
        #expect(size.height > size.width)
        #expect(max(size.width, size.height) <= 128)
    }

    @Test func overwritesExistingThumbnail() throws {
        defer { removeRoot() }
        try writePNG(named: "IMG_0001.png", width: 1200, height: 800)
        try Data("old".utf8).write(to: outputURL)

        try generator.makeThumbnail(fromImagesIn: imagesDirectory, to: outputURL, maxPixelSize: 64)

        let size = try pixelSize(of: outputURL)
        #expect(max(size.width, size.height) <= 64)
    }

    @Test func emptyDirectoryThrowsNoImages() throws {
        defer { removeRoot() }
        try Data("x".utf8).write(to: imagesDirectory.appending(path: "readme.txt"))

        do {
            try generator.makeThumbnail(fromImagesIn: imagesDirectory, to: outputURL, maxPixelSize: 256)
            Issue.record("Expected an error")
        } catch {
            // ReconstructionError lives in ScanSpaceKit, which this bundle doesn't import.
            #expect(String(describing: error) == "noImages")
        }
        #expect(!FileManager.default.fileExists(atPath: outputURL.path(percentEncoded: false)))
    }

    @Test func missingDirectoryThrows() {
        defer { removeRoot() }
        let missing = root.appending(path: "Nope", directoryHint: .isDirectory)
        #expect(throws: (any Error).self) {
            try generator.makeThumbnail(fromImagesIn: missing, to: outputURL, maxPixelSize: 256)
        }
    }
}
