import Foundation
import ScanSpaceKit

/// A picked file copied into the app's temporary directory.
struct StagedImportedFile: Equatable, Sendable {
    /// Unique folder that holds only this copy; delete it when done.
    let folderURL: URL
    let fileURL: URL
}

enum ImportedFileStagingError: Error, Equatable, LocalizedError {
    case tooLarge(maxMegabytes: Int)
    case copyFailed(fileExtension: String)

    var errorDescription: String? {
        switch self {
        case .tooLarge(let maxMegabytes):
            return "The file is larger than \(maxMegabytes) MB, which is too large to import."
        case .copyFailed(let fileExtension):
            var text = "The file couldn't be opened. If it is stored in iCloud Drive, download it first and try again."
            if fileExtension == "gltf" {
                text += " " + ModelUIMessage.gltfHint
            }
            return text
        }
    }
}

/// Copies a file chosen in the Files picker into a private temporary folder, so the
/// model pipeline can read it without a security scope.
enum ImportedFileStaging {
    static let folderPrefix = "ModelImport-"

    /// Temp entries older than this are leftovers of a process that was killed mid-import.
    static let staleAge: TimeInterval = 5 * 60

    /// Copies `pickedURL` into `directory`. Only a single regular file is accepted (a
    /// folder or package would be copied recursively). The size is checked before the
    /// copy when the file provider reports one, and always on the finished copy, so a copy
    /// above `maxBytes` never stays behind.
    /// - Throws: `ImportedFileStagingError`.
    static func stage(
        _ pickedURL: URL,
        maxBytes: Int = FurnitureModelLimits.maxSourceFileBytes,
        in directory: URL = FileManager.default.temporaryDirectory
    ) async throws -> StagedImportedFile {
        try await BlockingWork.run {
            // NOTE: `false` is not fatal: URLs inside the app's own sandbox need no scope.
            let isScoped = pickedURL.startAccessingSecurityScopedResource()
            defer { if isScoped { pickedURL.stopAccessingSecurityScopedResource() } }

            let fileExtension = pickedURL.pathExtension.lowercased()
            let megabytes = maxBytes / (1024 * 1024)
            // NOTE: a file provider may report neither value; then the copy is checked below.
            let values = try? pickedURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == false {
                throw ImportedFileStagingError.copyFailed(fileExtension: fileExtension)
            }
            if let size = values?.fileSize, size > maxBytes {
                throw ImportedFileStagingError.tooLarge(maxMegabytes: megabytes)
            }

            let fileManager = FileManager.default
            let folder = directory
                .appending(path: folderPrefix + UUID().uuidString, directoryHint: .isDirectory)
            let destination = folder.appending(path: pickedURL.lastPathComponent, directoryHint: .notDirectory)
            do {
                try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
                // NOTE: A file that is still in iCloud (not downloaded) makes this fail; the
                // error text asks the user to download it first.
                try fileManager.copyItem(at: pickedURL, to: destination)
            } catch {
                try? fileManager.removeItem(at: folder)
                throw ImportedFileStagingError.copyFailed(fileExtension: fileExtension)
            }

            // The size before the copy may have been unknown or wrong: check what arrived.
            let attributes = try? fileManager.attributesOfItem(atPath: destination.path(percentEncoded: false))
            guard let attributes, (attributes[.type] as? FileAttributeType) == .typeRegular else {
                try? fileManager.removeItem(at: folder)
                throw ImportedFileStagingError.copyFailed(fileExtension: fileExtension)
            }
            let copiedBytes = (attributes[.size] as? NSNumber)?.int64Value ?? Int64.max
            guard copiedBytes <= Int64(maxBytes) else {
                try? fileManager.removeItem(at: folder)
                throw ImportedFileStagingError.tooLarge(maxMegabytes: megabytes)
            }
            return StagedImportedFile(folderURL: folder, fileURL: destination)
        }
    }

    /// Deletes the staged copy. Safe to call more than once.
    static func remove(_ staged: StagedImportedFile?) {
        guard let staged, staged.folderURL.lastPathComponent.hasPrefix(folderPrefix) else { return }
        try? FileManager.default.removeItem(at: staged.folderURL)
    }

    /// Deletes what a killed or crashed process left in the temp folder: staged copies
    /// (`ModelImport-…`, up to `FurnitureModelLimits.maxSourceFileBytes` each) and the model
    /// builder's temp files. Only entries older than `staleAge` are removed, so nothing a
    /// running import still uses is touched. Blocking; call it through `BlockingWork.run`.
    static func removeStaleFiles(
        in directory: URL = FileManager.default.temporaryDirectory,
        now: Date = Date()
    ) {
        let prefixes = [
            folderPrefix,
            FurnitureModelBuilder.temporaryModelFilePrefix,
            FurnitureModelBuilder.temporaryThumbnailFilePrefix,
        ]
        let fileManager = FileManager.default
        let entries = (try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: []
        )) ?? []
        for entry in entries {
            let name = entry.lastPathComponent
            guard prefixes.contains(where: { name.hasPrefix($0) }) else { continue }
            let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey])
            guard let modified = values?.contentModificationDate,
                  now.timeIntervalSince(modified) > staleAge
            else { continue }
            try? fileManager.removeItem(at: entry)
        }
    }
}
