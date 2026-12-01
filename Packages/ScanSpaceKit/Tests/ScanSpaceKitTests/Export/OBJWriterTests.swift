import Foundation
import simd
import Testing
@testable import ScanSpaceKit

@Suite("OBJWriter")
struct OBJWriterTests {
    private func objLines(of mesh: Mesh) -> [Substring] {
        let text = String(decoding: OBJWriter.data(for: mesh), as: UTF8.self)
        #expect(text.hasSuffix("\n"))
        return text.split(separator: "\n")
    }

    @Test func cubeHasHeaderVertexAndFaceLines() {
        let lines = objLines(of: .cube())
        #expect(lines.first == Substring(OBJWriter.headerLine))
        #expect(lines.count == 1 + 8 + 12)
        #expect(lines.filter { $0.hasPrefix("v ") }.count == 8)
        #expect(lines.filter { $0.hasPrefix("f ") }.count == 12)
        #expect(!lines.contains { $0.hasPrefix("vn") || $0.hasPrefix("vt") || $0.hasPrefix("mtllib") })
    }

    @Test func faceIndicesAreOneBasedAndInRange() throws {
        let cube = Mesh.cube()
        let faces = objLines(of: cube).filter { $0.hasPrefix("f ") }
        var parsed: [UInt32] = []
        for face in faces {
            let fields = face.split(separator: " ").dropFirst()
            try #require(fields.count == 3)
            for field in fields {
                let index = try #require(Int(field))
                #expect((1...cube.vertexCount).contains(index))
                parsed.append(UInt32(index - 1))
            }
        }
        #expect(parsed == cube.indices)
    }

    @Test func vertexCoordinatesRoundTripAndUseDotDecimalSeparator() throws {
        let cube = Mesh.cube(edge: 0.123, center: SIMD3(-4, 5.5, 1e-5))
        let vertexLines = objLines(of: cube).filter { $0.hasPrefix("v ") }
        #expect(!vertexLines.contains { $0.contains(",") })
        var parsed: [SIMD3<Float>] = []
        for line in vertexLines {
            let fields = line.split(separator: " ").dropFirst().map { Float(String($0)) }
            try #require(fields.count == 3)
            let x = try #require(fields[0])
            let y = try #require(fields[1])
            let z = try #require(fields[2])
            parsed.append(SIMD3(x, y, z))
        }
        #expect(parsed == cube.positions)
    }

    @Test func emptyMeshIsHeaderOnly() {
        #expect(objLines(of: .empty) == [Substring(OBJWriter.headerLine)])
    }

    @Test func trianglesWithInvalidIndicesAreSkipped() {
        let mesh = Mesh(positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)], indices: [0, 1, 2, 0, 1, 9])
        let faces = objLines(of: mesh).filter { $0.hasPrefix("f ") }
        #expect(faces == ["f 1 2 3"])
    }
}
