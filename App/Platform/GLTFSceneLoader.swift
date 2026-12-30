import Foundation
@preconcurrency import GLTFKit2
import SceneKit
import ScanSpaceKit

/// Loads GLB / glTF files into a SceneKit scene with GLTFKit2. This is the only file that
/// imports GLTFKit2, so replacing the dependency touches nothing else.
///
/// Synchronous and blocking; callers run it through `BlockingWork.run`.
enum GLTFSceneLoader {
    /// Lower-cased extensions this loader handles.
    static let fileExtensions: Set<String> = ["glb", "gltf"]

    /// The glTF extension for Draco mesh compression, which GLTFKit2 only decodes with
    /// an extra plugin that ScanSpace does not ship.
    static let dracoExtension = "KHR_draco_mesh_compression"

    /// Largest JSON chunk read for the Draco check, in bytes.
    private static let maxJSONBytes = 64 * 1024 * 1024

    static func handles(_ url: URL) -> Bool {
        fileExtensions.contains(url.pathExtension.lowercased())
    }

    /// - Throws: `FurnitureModelError.readFailed` (not a local file, Draco compression,
    ///   GLTFKit2 parse error).
    static func loadScene(from url: URL) throws -> SCNScene {
        let name = url.lastPathComponent
        guard url.isFileURL else {
            throw FurnitureModelError.readFailed("“\(name)” is not a file on this iPhone.")
        }
        if usesDraco(url) {
            throw FurnitureModelError.readFailed(
                "“\(name)” uses Draco mesh compression, which ScanSpace can't read. Export it again without Draco compression."
            )
        }
        let asset: GLTFAsset
        do {
            // Verified from the GLTFKit2 0.5.15 headers:
            // +[GLTFAsset assetWithURL:options:error:] (synchronous).
            asset = try GLTFAsset(url: url, options: [:])
        } catch {
            throw FurnitureModelError.readFailed("“\(name)” is not a valid glTF file.")
        }
        // Verified from the 0.5.15 headers: +[SCNScene sceneWithGLTFAsset:].
        return SCNScene(gltfAsset: asset)
    }

    // MARK: - Draco check

    /// `true` when the file's JSON lists Draco in `extensionsRequired`. (A file that only
    /// lists it in `extensionsUsed` carries uncompressed fallback data GLTFKit2 can read.)
    /// Reads only the JSON (the first GLB chunk, or the whole .gltf). Unreadable files
    /// return `false`, so GLTFKit2 reports the real error.
    static func usesDraco(_ url: URL) -> Bool {
        guard let json = jsonData(of: url),
              let object = try? JSONSerialization.jsonObject(with: json),
              let root = object as? [String: Any]
        else { return false }
        let required = root["extensionsRequired"] as? [String] ?? []
        return required.contains(dracoExtension)
    }

    /// The JSON part of a .gltf or .glb file, or `nil`.
    static func jsonData(of url: URL) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        if url.pathExtension.lowercased() == "gltf" {
            guard let data = try? handle.read(upToCount: maxJSONBytes + 1), data.count <= maxJSONBytes else {
                return nil
            }
            return data
        }
        // GLB: 12-byte header ("glTF", version, length), then chunk 0 = JSON
        // (UInt32 length, UInt32 type "JSON"), all little-endian.
        guard let header = try? handle.read(upToCount: 20), header.count == 20 else { return nil }
        let bytes = [UInt8](header)
        func uint32(at offset: Int) -> UInt32 {
            UInt32(bytes[offset])
                | UInt32(bytes[offset + 1]) << 8
                | UInt32(bytes[offset + 2]) << 16
                | UInt32(bytes[offset + 3]) << 24
        }
        let magic: UInt32 = 0x4654_6C67 // "glTF"
        let jsonChunk: UInt32 = 0x4E4F_534A // "JSON"
        guard uint32(at: 0) == magic, uint32(at: 16) == jsonChunk else { return nil }
        let length = Int(uint32(at: 12))
        guard length > 0, length <= maxJSONBytes,
              let json = try? handle.read(upToCount: length), json.count == length
        else { return nil }
        return json
    }
}
