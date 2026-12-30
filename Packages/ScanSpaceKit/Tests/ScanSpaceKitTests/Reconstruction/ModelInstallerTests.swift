import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("ModelInstaller")
struct ModelInstallerTests {
    let temp: TemporaryDirectory
    let fileManager = FileManager.default

    init() throws {
        temp = try TemporaryDirectory()
    }

    var outputURL: URL { temp.url.appending(path: "model.usdz", directoryHint: .notDirectory) }
    var partialURL: URL { ModelInstaller.partialURL(for: outputURL) }

    private func exists(_ url: URL) -> Bool {
        fileManager.fileExists(atPath: url.path(percentEncoded: false))
    }

    private func contents(_ url: URL) throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    // MARK: partialURL

    @Test func partialURLSitsNextToTheModel() {
        let folder = URL(filePath: "/scans/ABC", directoryHint: .isDirectory)
        let output = folder.appending(path: "model.usdz", directoryHint: .notDirectory)
        let partial = ModelInstaller.partialURL(for: output)

        #expect(partial.lastPathComponent == "model.partial.usdz")
        #expect(partial == folder.appending(path: "model.partial.usdz", directoryHint: .notDirectory))
    }

    @Test(arguments: [
        ("model.partial.usdz", true),
        ("other.partial.usdz", true),
        ("model.usdz", false),
        ("partial.usdz", false),
        ("thumbnail.jpg", false),
        ("model.partial.usdz.txt", false),
    ])
    func recognisesPartialFileNames(name: String, expected: Bool) {
        #expect(ModelInstaller.isPartialFileName(name) == expected)
    }

    @Test func partialFileNameOfTheModelIsRecognised() {
        #expect(ModelInstaller.isPartialFileName(ModelInstaller.partialURL(for: outputURL).lastPathComponent))
    }

    // MARK: install

    @Test func installMovesPartialIntoPlaceWhenNoModelExists() throws {
        try Data("new".utf8).write(to: partialURL)

        try ModelInstaller.install(partial: partialURL, to: outputURL)

        #expect(try contents(outputURL) == "new")
        #expect(!exists(partialURL))
    }

    @Test func installReplacesAnExistingModel() throws {
        try Data("old".utf8).write(to: outputURL)
        try Data("new".utf8).write(to: partialURL)

        try ModelInstaller.install(partial: partialURL, to: outputURL)

        #expect(try contents(outputURL) == "new")
        #expect(!exists(partialURL))
        let leftovers = try fileManager.contentsOfDirectory(atPath: temp.url.path(percentEncoded: false))
        #expect(leftovers == ["model.usdz"], "No backup or temporary files are left behind")
    }

    @Test func missingPartialThrowsOutputMissingAndKeepsTheOldModel() throws {
        try Data("old".utf8).write(to: outputURL)

        #expect(throws: ReconstructionError.outputMissing) {
            try ModelInstaller.install(partial: partialURL, to: outputURL)
        }
        #expect(try contents(outputURL) == "old")
    }

    @Test func missingPartialWithoutModelThrowsOutputMissing() {
        #expect(throws: ReconstructionError.outputMissing) {
            try ModelInstaller.install(partial: partialURL, to: outputURL)
        }
        #expect(!exists(outputURL))
    }

    @Test func fileSystemFailureIsReportedAsFailed() throws {
        try Data("new".utf8).write(to: partialURL)
        // The destination folder does not exist, so the move fails.
        let unreachable = temp.url
            .appending(path: "missing-folder", directoryHint: .isDirectory)
            .appending(path: "model.usdz", directoryHint: .notDirectory)

        let error = #expect(throws: ReconstructionError.self) {
            try ModelInstaller.install(partial: partialURL, to: unreachable)
        }
        guard case .failed(let message)? = error else {
            Issue.record("Expected .failed, got \(String(describing: error))")
            return
        }
        #expect(message.hasPrefix("Couldn't save the new model."))
        #expect(exists(partialURL), "The caller decides whether to delete the partial file")
    }

    // MARK: removeIfPresent

    @Test func removeIfPresentDeletesTheFileAndIgnoresMissingOnes() throws {
        try Data("partial".utf8).write(to: partialURL)

        ModelInstaller.removeIfPresent(partialURL)
        #expect(!exists(partialURL))

        // Second call: nothing to delete, must not crash or throw.
        ModelInstaller.removeIfPresent(partialURL)
        #expect(!exists(partialURL))
    }
}
