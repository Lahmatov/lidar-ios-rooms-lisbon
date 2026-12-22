import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("ObjectScanLayout")
struct ObjectScanLayoutTests {
    struct NameCase: Sendable, CustomTestStringConvertible {
        var name: String
        var options: ExportOptions
        var expected: String
        var testDescription: String { expected }
    }

    static let nameCases: [NameCase] = [
        NameCase(name: "Mug", options: ExportOptions(), expected: "Mug.stl"),
        NameCase(name: "Mug", options: ExportOptions(scale: 1.5), expected: "Mug-150pct.stl"),
        NameCase(name: "Mug", options: ExportOptions(flatBaseHeight: 0.002), expected: "Mug-flat.stl"),
        NameCase(name: "Mug", options: ExportOptions(format: .obj, scale: 1.5, flatBaseHeight: 0.002), expected: "Mug-150pct-flat.obj"),
        NameCase(name: "Mug", options: ExportOptions(format: .obj), expected: "Mug.obj"),
        NameCase(name: "a/b:c", options: ExportOptions(), expected: "a-b-c.stl"),
        NameCase(name: "..hidden", options: ExportOptions(), expected: "hidden.stl"),
        NameCase(name: "   ", options: ExportOptions(), expected: "model.stl"),
        NameCase(name: "", options: ExportOptions(scale: 0.5), expected: "model-50pct.stl"),
    ]

    @Test(arguments: ObjectScanLayoutTests.nameCases)
    func exportFileName(_ testCase: NameCase) {
        #expect(ObjectScanLayout.exportFileName(scanName: testCase.name, options: testCase.options) == testCase.expected)
    }

    @Test(arguments: ["a", "é", "🏺"])
    func longNamesAreShortenedToTheByteLimit(_ unit: String) {
        let name = String(repeating: unit, count: 300)
        let options = ExportOptions(format: .obj, scale: 1.5, flatBaseHeight: 0.002)
        let fileName = ObjectScanLayout.exportFileName(scanName: name, options: options)
        #expect(fileName.utf8.count <= ObjectScanLayout.maxExportFileNameBytes)
        #expect(fileName.hasSuffix("-150pct-flat.obj"))
        // Cut on a character boundary: only whole copies of `unit` remain before the suffix.
        let base = fileName.dropLast("-150pct-flat.obj".count)
        #expect(!base.isEmpty)
        #expect(base.allSatisfy { String($0) == unit })
    }

    @Test func urlHelpersStayInsideTheScanFolder() {
        let folder = URL(filePath: "/tmp/scan", directoryHint: .isDirectory)
        #expect(ObjectScanLayout.imagesDirectory(in: folder).lastPathComponent == "Images")
        #expect(ObjectScanLayout.checkpointDirectory(in: folder).lastPathComponent == "Checkpoint")
        #expect(ObjectScanLayout.modelURL(in: folder).lastPathComponent == "model.usdz")
        #expect(ObjectScanLayout.thumbnailURL(in: folder).lastPathComponent == "thumbnail.jpg")
        #expect(ObjectScanLayout.exportsDirectory(in: folder).lastPathComponent == "exports")
        for url in [
            ObjectScanLayout.imagesDirectory(in: folder),
            ObjectScanLayout.modelURL(in: folder),
            ObjectScanLayout.exportsDirectory(in: folder),
        ] {
            #expect(url.deletingLastPathComponent().path(percentEncoded: false).hasPrefix("/tmp/scan"))
            #expect(url.deletingLastPathComponent().lastPathComponent == "scan")
        }
    }

    @Test func photosAreVisibleFilesNotJustTheFolder() throws {
        let temporary = try TemporaryDirectory()
        let images = ObjectScanLayout.imagesDirectory(in: temporary.url)
        #expect(!ObjectScanLayout.containsPhotos(in: images), "missing folder")

        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try Data().write(to: images.appending(path: ".DS_Store"))
        #expect(!ObjectScanLayout.containsPhotos(in: images), "only a hidden file")

        try Data([1]).write(to: images.appending(path: "IMG_0001.HEIC"))
        #expect(ObjectScanLayout.containsPhotos(in: images))
    }
}
