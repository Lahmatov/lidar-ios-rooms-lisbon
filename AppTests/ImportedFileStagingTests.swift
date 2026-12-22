import Foundation
import Testing
@testable import ScanSpace

/// Runs the real file copies in a private temp folder (hosted in the app, Simulator).
@Suite("ImportedFileStaging")
struct ImportedFileStagingTests {
    let root: URL
    let stagingDirectory: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "ScanSpaceTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        stagingDirectory = root.appending(path: "staging", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
    }

    // MARK: Helpers

    private func removeRoot() {
        try? FileManager.default.removeItem(at: root)
    }

    private func writeFile(named name: String, bytes: Int) throws -> URL {
        let url = root.appending(path: name, directoryHint: .notDirectory)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    private func stagedEntries() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: stagingDirectory.path(percentEncoded: false))
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    /// Makes `url` look as if it was last changed `seconds` ago.
    private func age(_ url: URL, bySeconds seconds: TimeInterval) throws {
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-seconds)],
            ofItemAtPath: url.path(percentEncoded: false)
        )
    }

    // MARK: Staging

    @Test("a picked file is copied into its own folder and can be removed again")
    func stagesAndRemoves() async throws {
        defer { removeRoot() }
        let source = try writeFile(named: "chair.usdz", bytes: 64)

        let staged = try await ImportedFileStaging.stage(source, maxBytes: 1_024, in: stagingDirectory)

        #expect(staged.fileURL.lastPathComponent == "chair.usdz")
        #expect(staged.folderURL.lastPathComponent.hasPrefix(ImportedFileStaging.folderPrefix))
        #expect(try Data(contentsOf: staged.fileURL).count == 64)

        ImportedFileStaging.remove(staged)
        #expect(!exists(staged.folderURL))
    }

    @Test("a file above the limit is rejected and nothing stays behind")
    func rejectsLargeFile() async throws {
        defer { removeRoot() }
        let source = try writeFile(named: "big.usdz", bytes: 2_048)

        await #expect(throws: ImportedFileStagingError.self) {
            try await ImportedFileStaging.stage(source, maxBytes: 1_024, in: stagingDirectory)
        }
        #expect(try stagedEntries().isEmpty)
    }

    @Test("a folder with a supported extension is rejected and nothing is copied")
    func rejectsFolder() async throws {
        defer { removeRoot() }
        let package = root.appending(path: "package.usdz", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 16).write(to: package.appending(path: "inner.bin"))

        await #expect(throws: ImportedFileStagingError.copyFailed(fileExtension: "usdz")) {
            try await ImportedFileStaging.stage(package, maxBytes: 1_024, in: stagingDirectory)
        }
        #expect(try stagedEntries().isEmpty)
    }

    @Test("a missing file is reported as a copy failure")
    func rejectsMissingFile() async throws {
        defer { removeRoot() }
        let missing = root.appending(path: "nope.glb", directoryHint: .notDirectory)

        await #expect(throws: ImportedFileStagingError.copyFailed(fileExtension: "glb")) {
            try await ImportedFileStaging.stage(missing, maxBytes: 1_024, in: stagingDirectory)
        }
        #expect(try stagedEntries().isEmpty)
    }

    // MARK: Sweeping

    @Test("the sweep removes old import leftovers and keeps fresh and unrelated entries")
    func sweepsStaleEntries() throws {
        defer { removeRoot() }
        let fileManager = FileManager.default
        let oldFolder = stagingDirectory.appending(path: "ModelImport-old", directoryHint: .isDirectory)
        let freshFolder = stagingDirectory.appending(path: "ModelImport-fresh", directoryHint: .isDirectory)
        let unrelated = stagingDirectory.appending(path: "Other-old", directoryHint: .isDirectory)
        for folder in [oldFolder, freshFolder, unrelated] {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: 1, count: 8).write(to: folder.appending(path: "model.usdz"))
        }
        let oldModel = stagingDirectory.appending(path: "ScanSpace-model-old.usdz", directoryHint: .notDirectory)
        let oldThumbnail = stagingDirectory.appending(path: "ScanSpace-thumbnail-old.jpg", directoryHint: .notDirectory)
        try Data(repeating: 2, count: 8).write(to: oldModel)
        try Data(repeating: 3, count: 8).write(to: oldThumbnail)
        let stale = ImportedFileStaging.staleAge + 60
        for url in [oldFolder, unrelated, oldModel, oldThumbnail] {
            try age(url, bySeconds: stale)
        }

        ImportedFileStaging.removeStaleFiles(in: stagingDirectory)

        #expect(!exists(oldFolder))
        #expect(!exists(oldModel))
        #expect(!exists(oldThumbnail))
        #expect(exists(freshFolder))
        #expect(exists(unrelated))
    }
}
