import Foundation
import simd
import Testing
@testable import ScanSpaceKit

@Suite("STLWriter")
struct STLWriterTests {
    @Test func cubeHasExactBinarySize() throws {
        let data = STLWriter.binaryData(for: .cube())
        #expect(data.count == 84 + 50 * 12)
        let parsed = try #require(MeshTestSupport.parseBinarySTL(data))
        #expect(parsed.count == 12)
    }

    @Test func headerIsPaddedAndDoesNotStartWithSolid() {
        let bytes = [UInt8](STLWriter.binaryData(for: .cube()))
        let header = Array(bytes[0..<80])
        let text = Array(STLWriter.headerText.utf8)
        #expect(Array(header[0..<text.count]) == text)
        #expect(header[text.count...].allSatisfy { $0 == 0 })
        #expect(String(decoding: header[0..<5], as: UTF8.self).lowercased() != "solid")
    }

    @Test func normalsAreUnitLengthAndOutward() throws {
        let cube = Mesh.cube(edge: 0.05, center: SIMD3(1, 2, 3))
        let parsed = try #require(MeshTestSupport.parseBinarySTL(STLWriter.binaryData(for: cube)))
        let center = SIMD3<Float>(1, 2, 3)
        for triangle in 0..<Int(parsed.count) {
            let normal = parsed.normals[triangle]
            let centroid = (parsed.vertices[3 * triangle] + parsed.vertices[3 * triangle + 1] + parsed.vertices[3 * triangle + 2]) / 3
            #expect(MeshTestSupport.approxEqual(simd_length(normal), 1))
            #expect(simd_dot(normal, centroid - center) > 0)
        }
    }

    @Test func verticesRoundTripExactly() throws {
        let cube = Mesh.cube(edge: 0.123, center: SIMD3(-4, 5.5, 0.25))
        let parsed = try #require(MeshTestSupport.parseBinarySTL(STLWriter.binaryData(for: cube)))
        let expected = cube.indices.map { cube.positions[Int($0)] }
        #expect(parsed.vertices == expected)
    }

    @Test func attributeByteCountIsZero() {
        let bytes = [UInt8](STLWriter.binaryData(for: .cube()))
        for triangle in 0..<12 {
            let attribute = 84 + 50 * triangle + 48
            #expect(bytes[attribute] == 0 && bytes[attribute + 1] == 0)
        }
    }

    /// Literal bytes, independent of `MeshTestSupport.parseBinarySTL` (which shares the
    /// writer's byte logic), so an endianness or bit-pattern mistake can't hide.
    @Test func singleTriangleRecordHasExactBytes() {
        let mesh = Mesh(
            positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)],
            indices: [0, 1, 2]
        )
        let bytes = [UInt8](STLWriter.binaryData(for: mesh))
        #expect(bytes.count == 84 + 50)
        #expect(Array(bytes[80..<84]) == [0x01, 0x00, 0x00, 0x00])

        let zero: [UInt8] = [0x00, 0x00, 0x00, 0x00]
        let one: [UInt8] = [0x00, 0x00, 0x80, 0x3F] // 1.0 as little-endian Float32
        // Concatenated with flatMap, not a long `+` chain, to keep type-checking fast.
        let parts: [[UInt8]] = [
            zero, zero, one,    // normal (0, 0, 1)
            zero, zero, zero,   // vertex (0, 0, 0)
            one, zero, zero,    // vertex (1, 0, 0)
            zero, one, zero,    // vertex (0, 1, 0)
            [0x00, 0x00],       // attribute byte count
        ]
        let expectedRecord = parts.flatMap { $0 }
        #expect(Array(bytes[84...]) == expectedRecord)
    }

    @Test func countIsLittleEndian() {
        let mesh = Mesh(
            positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)],
            indices: (0..<258).flatMap { _ in [UInt32(0), 1, 2] }
        )
        let bytes = [UInt8](STLWriter.binaryData(for: mesh))
        // 258 = 0x0102
        #expect(Array(bytes[80..<84]) == [0x02, 0x01, 0x00, 0x00])
        #expect(bytes.count == 84 + 50 * 258)
    }

    @Test func emptyMeshIsHeaderOnly() throws {
        let data = STLWriter.binaryData(for: .empty)
        #expect(data.count == 84)
        let parsed = try #require(MeshTestSupport.parseBinarySTL(data))
        #expect(parsed.count == 0)
    }

    @Test func degenerateAndInvalidTrianglesGetZeroNormalsButKeepTheirRecord() throws {
        let mesh = Mesh(
            positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(2, 0, 0)],
            indices: [0, 1, 2, 0, 1, 7]
        )
        let parsed = try #require(MeshTestSupport.parseBinarySTL(STLWriter.binaryData(for: mesh)))
        #expect(parsed.count == 2)
        #expect(parsed.normals == [.zero, .zero])
        #expect(Array(parsed.vertices[0..<3]) == mesh.positions)
        #expect(Array(parsed.vertices[3..<6]) == [.zero, .zero, .zero])
    }
}
