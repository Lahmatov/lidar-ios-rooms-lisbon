import Foundation
import ModelIO
import SceneKit
import SceneKit.ModelIO
import simd
import UIKit
import ScanSpaceKit

// NOTE: SceneKit is soft-deprecated in the iOS 26 SDK (see ModelViewer); it is still the
// only Apple API here that both reads USDZ / OBJ with materials and writes USDZ.

/// `FurnitureModelImporting` with ModelIO, SceneKit and GLTFKit2 (`GLTFSceneLoader`).
///
/// - `loadMesh`: USDZ / OBJ through `ModelIOMeshLoader`; GLB / glTF through GLTFKit2 →
///   `SCNScene` → every geometry's triangles with its world transform.
/// - `writeTransformedModel`: loads the file as an `SCNScene`, puts all top-level nodes
///   under one node carrying the transform and exports USDZ, keeping materials.
/// - `writeModel`: one geometry with computed normals and one material in the colour.
///
/// Every call is synchronous and blocking; `FurnitureModelBuilder` runs them through
/// `BlockingWork.run`. Stateless, so it is `Sendable` and can be created anywhere.
struct SceneKitFurnitureModelImporter: FurnitureModelImporting {
    let supportedFileExtensions: [String] = FurnitureModelLimits.importableFileExtensions
    private let maxTriangles: Int
    private let maxVertices: Int

    init() {
        self.init(maxTriangles: Mesh.maxTriangles, maxVertices: Mesh.maxVertices)
    }

    /// Test seam: smaller limits than `Mesh.maxTriangles` / `Mesh.maxVertices`.
    init(maxTriangles: Int, maxVertices: Int) {
        self.maxTriangles = maxTriangles
        self.maxVertices = maxVertices
    }

    // MARK: Loading

    func loadMesh(from url: URL) throws -> Mesh {
        let name = url.lastPathComponent
        guard supportedFileExtensions.contains(url.pathExtension.lowercased()) else {
            throw MeshError.unsupportedFile(name)
        }
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            throw MeshError.loadFailed("“\(name)” does not exist.")
        }
        guard GLTFSceneLoader.handles(url) else {
            return try ModelIOMeshLoader().loadMesh(from: url)
        }
        let scene = try GLTFSceneLoader.loadScene(from: url)
        var flattener = SceneMeshFlattener(name: name, maxTriangles: maxTriangles, maxVertices: maxVertices)
        return try flattener.mesh(from: scene)
    }

    // MARK: Writing

    func writeTransformedModel(from sourceURL: URL, transform: simd_float4x4, to outputURL: URL) throws {
        let scene = try SceneKitModelFiles.loadScene(from: sourceURL)
        let container = SCNNode()
        container.name = "ScanSpaceNormalized"
        container.simdTransform = transform
        // `childNodes` is a copy, so re-parenting while iterating is safe.
        for child in scene.rootNode.childNodes {
            child.removeFromParentNode()
            container.addChildNode(child)
        }
        scene.rootNode.addChildNode(container)
        try SceneKitModelFiles.export(scene, to: outputURL)
    }

    func writeModel(_ mesh: Mesh, color: FurnitureColor, to outputURL: URL) throws {
        do {
            try mesh.validate()
        } catch {
            throw FurnitureModelError.writeFailed("The simplified model has no usable geometry.")
        }
        let smooth = mesh.withComputedVertexNormals()
        let vertices = smooth.positions.map { SCNVector3($0.x, $0.y, $0.z) }
        let normals = smooth.normals.map { SCNVector3($0.x, $0.y, $0.z) }
        let element = SCNGeometryElement(indices: smooth.indices, primitiveType: .triangles)
        let geometry = SCNGeometry(
            sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)],
            elements: [element]
        )
        let material = SCNMaterial()
        // NOTE: physically based materials map to UsdPreviewSurface in the USDZ export;
        // check on a device that the colour survives the round trip into RealityKit.
        material.lightingModel = .physicallyBased
        material.diffuse.contents = UIColor(
            red: CGFloat(color.red),
            green: CGFloat(color.green),
            blue: CGFloat(color.blue),
            alpha: 1
        )
        material.roughness.contents = NSNumber(value: 0.85)
        material.metalness.contents = NSNumber(value: 0)
        geometry.materials = [material]

        let node = SCNNode(geometry: geometry)
        node.name = "ScanSpaceSimplified"
        let scene = SCNScene()
        scene.rootNode.addChildNode(node)
        try SceneKitModelFiles.export(scene, to: outputURL)
    }
}

// MARK: - Scene files

/// Reading and writing whole SceneKit scenes, shared with the thumbnail renderer.
enum SceneKitModelFiles {
    /// - Throws: `FurnitureModelError.unsupportedFile`, `.readFailed`.
    static func loadScene(from url: URL) throws -> SCNScene {
        let name = url.lastPathComponent
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            throw FurnitureModelError.readFailed("“\(name)” does not exist.")
        }
        switch url.pathExtension.lowercased() {
        case "glb", "gltf":
            return try GLTFSceneLoader.loadScene(from: url)
        case "obj":
            // ModelIO reads the .mtl file and its textures next to the OBJ.
            let asset = MDLAsset(url: url)
            asset.loadTextures()
            return SCNScene(mdlAsset: asset)
        case "usdz":
            do {
                // NOTE: SceneKit is assumed not to re-orient Z-up USD files on load, so the
                // transform measured with ModelIO applies unchanged. Verify with a Z-up USDZ.
                return try SCNScene(url: url, options: nil)
            } catch {
                throw FurnitureModelError.readFailed("“\(name)” could not be opened.")
            }
        default:
            throw FurnitureModelError.unsupportedFile(name)
        }
    }

    /// Writes `scene` as USDZ and checks that a non-empty file exists.
    /// - Throws: `FurnitureModelError.writeFailed`.
    static func export(_ scene: SCNScene, to url: URL) throws {
        guard url.pathExtension.lowercased() == "usdz" else {
            throw FurnitureModelError.writeFailed("The model must be saved as USDZ.")
        }
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: url)
        // NOTE: SceneKit picks the format from the extension; USDZ export exists since
        // iOS 13. Whether textures of a loaded USDZ / glTF are embedded in the written
        // archive is not verified: check a textured model on a device.
        let written = scene.write(to: url, options: nil, delegate: nil, progressHandler: nil)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard written, size > 0 else {
            try? fileManager.removeItem(at: url)
            throw FurnitureModelError.writeFailed("SceneKit could not write the USDZ file.")
        }
    }
}

// MARK: - Flattening

/// Collects the triangles of every geometry in a scene into one `Mesh`, with each node's
/// world transform applied. Checks the running totals against the limits before reading
/// a buffer, and never reads past a buffer whose counts are inconsistent.
struct SceneMeshFlattener {
    let name: String
    let maxTriangles: Int
    let maxVertices: Int
    private(set) var positions: [SIMD3<Float>] = []
    private(set) var indices: [UInt32] = []

    init(name: String, maxTriangles: Int, maxVertices: Int) {
        self.name = name
        self.maxTriangles = maxTriangles
        self.maxVertices = maxVertices
    }

    private var tooLarge: MeshError { MeshError.loadFailed("The model is too large to open or export.") }

    /// - Throws: `MeshError.empty`, `.loadFailed` (too large, invalid positions).
    mutating func mesh(from scene: SCNScene) throws -> Mesh {
        positions = []
        indices = []
        var stack = [scene.rootNode]
        while let node = stack.popLast() {
            // Reversed so siblings are visited in file order.
            stack.append(contentsOf: node.childNodes.reversed())
            if let geometry = node.geometry {
                try append(geometry, transform: node.simdWorldTransform)
            }
        }
        let mesh = Mesh(positions: positions, indices: indices)
        guard !mesh.isEmpty else { throw MeshError.empty }
        guard positions.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else {
            throw MeshError.loadFailed("“\(name)” contains invalid vertex positions.")
        }
        return mesh
    }

    private mutating func append(_ geometry: SCNGeometry, transform: simd_float4x4) throws {
        guard let source = geometry.sources(for: .vertex).first else { return }
        let vertexCount = source.vectorCount
        guard vertexCount > 0 else { return }
        // `positions.count <= maxVertices` always holds, so the subtraction cannot overflow.
        guard vertexCount <= maxVertices - positions.count else { throw tooLarge }
        guard let local = Self.readPositions(source) else { return }
        let base = positions.count
        guard let baseIndex = UInt32(exactly: base), UInt32(exactly: base + vertexCount) != nil else { throw tooLarge }

        for elementIndex in 0..<geometry.elementCount {
            let element = geometry.element(at: elementIndex)
            let claimed = Self.claimedTriangleCount(of: element)
            guard claimed <= maxTriangles - indices.count / 3 else { throw tooLarge }
            for corner in Self.triangleCorners(of: element, vertexCount: vertexCount) {
                indices.append(baseIndex &+ corner)
            }
        }

        positions.reserveCapacity(base + vertexCount)
        for point in local {
            let world = transform * SIMD4<Float>(point, 1)
            positions.append(SIMD3<Float>(world.x, world.y, world.z))
        }
    }

    /// Positions of a float vertex source, or `nil` when its layout is not readable.
    static func readPositions(_ source: SCNGeometrySource) -> [SIMD3<Float>]? {
        let count = source.vectorCount
        let bytesPerComponent = source.bytesPerComponent
        let offset = source.dataOffset
        guard source.usesFloatComponents,
              source.componentsPerVector >= 3,
              bytesPerComponent == MemoryLayout<Float>.size || bytesPerComponent == MemoryLayout<Double>.size,
              offset >= 0
        else { return nil }
        let packed = source.componentsPerVector * bytesPerComponent
        let stride = source.dataStride > 0 ? source.dataStride : packed
        // NOTE: GLTFKit2 is assumed to build its sources from `Data`; a source backed by
        // an MTLBuffer would have empty `data` and is skipped here.
        let data = source.data
        let (span, spanOverflow) = stride.multipliedReportingOverflow(by: count - 1)
        guard !spanOverflow, offset + span + 3 * bytesPerComponent <= data.count else { return nil }

        return data.withUnsafeBytes { raw -> [SIMD3<Float>] in
            var result: [SIMD3<Float>] = []
            result.reserveCapacity(count)
            for vertex in 0..<count {
                let start = offset + vertex * stride
                if bytesPerComponent == MemoryLayout<Float>.size {
                    let x = raw.loadUnaligned(fromByteOffset: start, as: Float.self)
                    let y = raw.loadUnaligned(fromByteOffset: start + 4, as: Float.self)
                    let z = raw.loadUnaligned(fromByteOffset: start + 8, as: Float.self)
                    result.append(SIMD3<Float>(x, y, z))
                } else {
                    let x = raw.loadUnaligned(fromByteOffset: start, as: Double.self)
                    let y = raw.loadUnaligned(fromByteOffset: start + 8, as: Double.self)
                    let z = raw.loadUnaligned(fromByteOffset: start + 16, as: Double.self)
                    result.append(SIMD3<Float>(Float(x), Float(y), Float(z)))
                }
            }
            return result
        }
    }

    static func claimedTriangleCount(of element: SCNGeometryElement) -> Int {
        switch element.primitiveType {
        case .triangles, .triangleStrip: Swift.max(0, element.primitiveCount)
        default: 0
        }
    }

    /// Triangle corners (3 per triangle, local vertex indices) of a triangle list or strip.
    /// Triangles with an index `>= vertexCount` are skipped; points, lines and polygons
    /// are ignored.
    static func triangleCorners(of element: SCNGeometryElement, vertexCount: Int) -> [UInt32] {
        let primitiveCount = element.primitiveCount
        guard primitiveCount > 0 else { return [] }
        let indexCount: Int
        switch element.primitiveType {
        case .triangles: indexCount = primitiveCount * 3
        case .triangleStrip: indexCount = primitiveCount + 2
        default:
            // NOTE: glTF files are triangle lists or strips; `.polygon` (OBJ-style faces)
            // only reaches this code through GLTFKit2, which triangulates.
            return []
        }
        guard let raw = readIndices(element, count: indexCount) else { return [] }

        var corners: [UInt32] = []
        corners.reserveCapacity(primitiveCount * 3)
        let isList = element.primitiveType == .triangles
        for triangle in 0..<primitiveCount {
            // Odd strip triangles swap two corners to keep the winding.
            let (a, b, c) = if isList {
                (raw[triangle * 3], raw[triangle * 3 + 1], raw[triangle * 3 + 2])
            } else if triangle % 2 == 0 {
                (raw[triangle], raw[triangle + 1], raw[triangle + 2])
            } else {
                (raw[triangle + 1], raw[triangle], raw[triangle + 2])
            }
            guard a < vertexCount, b < vertexCount, c < vertexCount else { continue }
            corners.append(UInt32(truncatingIfNeeded: a))
            corners.append(UInt32(truncatingIfNeeded: b))
            corners.append(UInt32(truncatingIfNeeded: c))
        }
        return corners
    }

    /// `count` indices of 1, 2 or 4 bytes, or `nil` when the buffer is too short.
    private static func readIndices(_ element: SCNGeometryElement, count: Int) -> [Int]? {
        let bytesPerIndex = element.bytesPerIndex
        guard [1, 2, 4].contains(bytesPerIndex) else { return nil }
        let data = element.data
        let (byteCount, overflow) = count.multipliedReportingOverflow(by: bytesPerIndex)
        guard !overflow, byteCount <= data.count else { return nil }
        return data.withUnsafeBytes { raw -> [Int] in
            (0..<count).map { index in
                let offset = index * bytesPerIndex
                switch bytesPerIndex {
                case 1: return Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt8.self))
                case 2: return Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                default: return Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                }
            }
        }
    }
}
