import Foundation
import Testing
@testable import ScanSpaceKit

/// Archives that must be refused as a whole. Every one leaves Documents byte for byte as
/// it was and no staging folder behind.
@Suite("Backup import of hostile archives")
struct BackupImportHostileTests {
    /// One rule each. The archive is a good one with exactly one thing wrong.
    enum Attack: String, CaseIterable, Sendable {
        case pathTraversal, absolutePath, unknownTopLevel, duplicateThroughCase, fileAsFolder
        case lowerCaseFolder, hiddenFile, catalogStranger
        case listedButAbsent, presentButNotListed, wrongSize, wrongChecksum
        case newerFormat, noManifest, damagedManifest

        /// `true` when reading the directory and the manifest is enough to refuse it.
        var isFoundByInspect: Bool { self != .wrongChecksum }

        func matches(_ error: BackupError?) -> Bool {
            switch self {
            case .pathTraversal: return error == .unsafeEntry(.parentTraversal)
            case .absolutePath: return error == .unsafeEntry(.absolutePath)
            case .unknownTopLevel: return error == .unsafeEntry(.unknownTopLevel)
            case .duplicateThroughCase: return error == .unsafeEntry(.caseCollision)
            case .fileAsFolder: return error == .unsafeEntry(.fileDirectoryConflict)
            case .lowerCaseFolder, .catalogStranger: return error == .unsafeEntry(.notAllowedHere)
            case .hiddenFile: return error == .unsafeEntry(.hiddenFile)
            case .listedButAbsent, .presentButNotListed, .wrongSize:
                if case .manifestMismatch? = error { return true }
                return false
            case .wrongChecksum: return error == .checksumMismatch("meta.json")
            case .newerFormat: return error == .unsupportedVersion(BackupFormat.currentVersion + 1)
            case .noManifest, .damagedManifest:
                if case .notABackup? = error { return true }
                return false
            }
        }
    }

    private static let id = BackupTestIDs.make(7)
    private static var folder: String { "Objects/" + id.uuidString }

    private func archive(for attack: Attack, in directory: URL) throws -> URL {
        let good = try BackupArchiveForge.metaFile(Self.id)
        var forge = BackupArchiveForge(files: [good])
        let evil = Data("evil".utf8)
        switch attack {
        case .pathTraversal:
            forge.files.append((path: "Objects/../../evil.txt", data: evil))
        case .absolutePath:
            forge.files.append((path: "/tmp/evil.txt", data: evil))
        case .unknownTopLevel:
            forge.files.append((path: "__MACOSX/evil.txt", data: evil))
        case .duplicateThroughCase:
            forge.files.append((path: Self.folder + "/a.jpg", data: evil))
            forge.files.append((path: Self.folder + "/A.jpg", data: evil))
        case .fileAsFolder:
            forge.files.append((path: Self.folder + "/a", data: evil))
            forge.files.append((path: Self.folder + "/a/b.jpg", data: evil))
        case .lowerCaseFolder:
            forge.files.append((path: "Rooms/" + Self.id.uuidString.lowercased() + "/a.jpg", data: evil))
        case .hiddenFile:
            forge.files.append((path: Self.folder + "/.evil", data: evil))
        case .catalogStranger:
            forge.files.append((path: "Catalog/" + Self.id.uuidString + "/evil.bin", data: evil))
        case .listedButAbsent:
            forge.editManifest = { manifest in
                let sha = String(repeating: "0", count: 64)
                manifest.files.append(BackupFileEntry(
                    path: Self.folder + "/missing.jpg", size: 1, sha256: sha, modifiedAt: TestDates.jan1
                ))
            }
        case .presentButNotListed:
            forge.files.append((path: Self.folder + "/extra.jpg", data: evil))
            forge.editManifest = { manifest in manifest.files.removeAll { $0.path.hasSuffix("extra.jpg") } }
        case .wrongSize:
            forge.editManifest = { manifest in manifest.files[0].size += 1 }
        case .wrongChecksum:
            forge.editManifest = { manifest in manifest.files[0].sha256 = String(repeating: "a", count: 64) }
        case .newerFormat:
            forge.editManifest = { manifest in manifest.formatVersion = BackupFormat.currentVersion + 1 }
        case .noManifest:
            forge.hasManifest = false
        case .damagedManifest:
            forge.files.append((path: "manifest.json", data: evil))
            forge.hasManifest = false
        }
        return try forge.write(in: directory)
    }

    @Test(arguments: Attack.allCases)
    func isRefusedAndNothingChanges(attack: Attack) async throws {
        let device = try BackupTestDevice()
        try device.populate()
        let before = try device.tree()
        let url = try archive(for: attack, in: device.locations.temporaryURL)
        let importer = device.importer()

        let inspectError = await backupFailure { try await importer.inspect(archiveAt: url) }
        if attack.isFoundByInspect {
            #expect(attack.matches(inspectError), "inspect: \(String(describing: inspectError))")
        } else {
            #expect(inspectError == nil)
        }
        for mode in BackupImportMode.allCases {
            let error = await backupFailure {
                try await importer.prepareImport(archiveAt: url, mode: mode) { _ in }
            }
            #expect(attack.matches(error), "\(mode): \(String(describing: error))")
        }

        let after = try device.tree()
        #expect(after == before)
        #expect(device.isWorkFolderClean)
        #expect(!importer.hasInterruptedImport)
    }

    @Test func theForgeAloneMakesAGoodArchive() async throws {
        let device = try BackupTestDevice()
        let good = try BackupArchiveForge.metaFile(Self.id)
        let url = try BackupArchiveForge(files: [good]).write(in: device.locations.temporaryURL)
        let importer = device.importer()
        let plan = try await importer.commit(try await importer.prepareImport(archiveAt: url, mode: .merge) { _ in })
        #expect(plan.scansAdded == 1)
        let names = try device.scans.list(.object).map(\.name)
        #expect(names == ["Forged"])
    }

    @Test func aFileThatIsNoArchiveIsRefused() async throws {
        let device = try BackupTestDevice()
        let url = device.locations.temporaryURL.appending(path: "photo.zip", directoryHint: .notDirectory)
        try Data("this is not a ZIP file at all, only some text".utf8).write(to: url)
        let importer = device.importer()
        let error = await backupFailure { try await importer.inspect(archiveAt: url) }
        #expect(error != nil)
        #expect(device.isWorkFolderClean)
    }

    /// A date the file system could not store must neither crash nor fail the import.
    @Test func impossibleDatesAreCut() async throws {
        let device = try BackupTestDevice()
        let good = try BackupArchiveForge.metaFile(Self.id)
        var forge = BackupArchiveForge(files: [good])
        forge.modifiedAt = Date(timeIntervalSince1970: 250_000_000_000)
        let url = try forge.write(in: device.locations.temporaryURL)
        let importer = device.importer()
        _ = try await importer.commit(try await importer.prepareImport(archiveAt: url, mode: .merge) { _ in })

        let dates = try BackupTestTree.dates(in: device.folder(.object, Self.id))
        #expect(dates["meta.json"] == BackupImportStaging.latestDate)
    }

    @Test func aThumbnailOutsideTheScanFolderMakesTheScanUnreadable() async throws {
        let device = try BackupTestDevice()
        let meta = ScanMeta(
            id: Self.id, kind: .object, name: "Evil", createdAt: TestDates.jan1, thumbnailFile: "../../secret.jpg"
        )
        let data = try ScanMeta.makeEncoder().encode(meta)
        let url = try BackupArchiveForge(files: [(path: Self.folder + "/meta.json", data: data)])
            .write(in: device.locations.temporaryURL)
        let importer = device.importer()
        let error = await backupFailure { try await importer.prepareImport(archiveAt: url, mode: .merge) { _ in } }
        guard case .invalidContent? = error else {
            Issue.record("Expected invalidContent, got \(String(describing: error))")
            return
        }
        #expect(device.isWorkFolderClean)
    }
}
