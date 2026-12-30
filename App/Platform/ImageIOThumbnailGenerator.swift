import Foundation
import ImageIO
import UniformTypeIdentifiers
import ScanSpaceKit

/// `ThumbnailGenerating` with ImageIO: decodes only as much of the first captured
/// photo as the thumbnail needs (works for 48 MP HEIC without loading it fully),
/// applies the EXIF orientation and writes a JPEG.
struct ImageIOThumbnailGenerator: ThumbnailGenerating {
    /// Lower-cased file extensions that are considered photos.
    static let imageExtensions: Set<String> = ["heic", "heif", "jpg", "jpeg", "png"]

    func makeThumbnail(fromImagesIn imagesDirectory: URL, to outputURL: URL, maxPixelSize: Int) throws {
        guard maxPixelSize > 0 else {
            throw ReconstructionError.failed("The thumbnail size must be positive.")
        }
        let imageURL = try Self.firstImage(in: imagesDirectory)

        // Off the main actor (callers use `BlockingWork.run`); the full-size image is never
        // decoded or cached, only the thumbnail.
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, sourceOptions) else {
            throw ReconstructionError.failed("Couldn't read \(imageURL.lastPathComponent).")
        }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            throw ReconstructionError.failed("Couldn't create a thumbnail from \(imageURL.lastPathComponent).")
        }

        let fileManager = FileManager.default
        let directory = outputURL.deletingLastPathComponent()
        // Write next to the target first so a failed write never leaves a broken thumbnail.
        let temporaryURL = directory.appending(path: ".thumbnail-\(UUID().uuidString).jpg", directoryHint: .notDirectory)
        defer { try? fileManager.removeItem(at: temporaryURL) }

        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw ReconstructionError.failed("Couldn't create the thumbnail folder. \(error.localizedDescription)")
        }
        guard let destination = CGImageDestinationCreateWithURL(
            temporaryURL as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw ReconstructionError.failed("Couldn't create the thumbnail file.")
        }
        let destinationOptions: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.8]
        CGImageDestinationAddImage(destination, thumbnail, destinationOptions as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ReconstructionError.failed("Couldn't write the thumbnail.")
        }

        do {
            // Replacing in one step keeps the old thumbnail until the new one is in place.
            // NOTE: replaceItemAt on an existing file is atomic on Apple platforms; not verified here.
            if fileManager.fileExists(atPath: outputURL.path(percentEncoded: false)) {
                _ = try fileManager.replaceItemAt(outputURL, withItemAt: temporaryURL)
            } else {
                try fileManager.moveItem(at: temporaryURL, to: outputURL)
            }
        } catch {
            throw ReconstructionError.failed("Couldn't save the thumbnail. \(error.localizedDescription)")
        }
    }

    /// First photo by file name (Finder-style order, so `IMG_2` sorts before `IMG_10`).
    /// Hidden files and other file types are skipped.
    static func firstImage(in directory: URL) throws -> URL {
        let contents: [URL]
        do {
            contents = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
        } catch {
            throw ReconstructionError.noImages
        }
        let images = contents
            .filter { Self.imageExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard let first = images.first else {
            throw ReconstructionError.noImages
        }
        return first
    }
}
