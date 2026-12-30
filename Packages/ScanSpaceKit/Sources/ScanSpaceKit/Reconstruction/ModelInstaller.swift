import Foundation

/// File handling around a reconstruction's output, kept free of RealityKit so it can be
/// unit tested.
///
/// The photogrammetry session writes to `model.partial.usdz` next to the final
/// `model.usdz`. Only a complete file is moved into place, so a cancelled or failed run
/// (or the app being killed) never destroys a working model or leaves a half-written
/// `model.usdz`. Because both files share a folder, the final swap is a rename on the
/// same volume.
public enum ModelInstaller {
    /// Suffix of in-progress model files. `ScanStore` keeps such files out of `meta.files`.
    public static let partialFileSuffix = ".partial.usdz"

    /// `<folder>/model.usdz` → `<folder>/model.partial.usdz`.
    public static func partialURL(for outputURL: URL) -> URL {
        let baseName = outputURL.deletingPathExtension().lastPathComponent
        return outputURL.deletingLastPathComponent()
            .appending(path: baseName + partialFileSuffix, directoryHint: .notDirectory)
    }

    /// `true` for names produced by `partialURL(for:)`, e.g. `model.partial.usdz`.
    public static func isPartialFileName(_ name: String) -> Bool {
        name.hasSuffix(partialFileSuffix) && name.count > partialFileSuffix.count
    }

    /// Moves the finished model at `partial` to `output`, atomically replacing an older
    /// model if there is one.
    ///
    /// - Throws: `ReconstructionError.outputMissing` if `partial` does not exist (the old
    ///   model is left untouched), `ReconstructionError.failed` if the file system refuses
    ///   the move. On failure `partial` is not deleted; that is up to the caller.
    public static func install(partial: URL, to output: URL) throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: partial.path(percentEncoded: false)) else {
            throw ReconstructionError.outputMissing
        }
        do {
            if fileManager.fileExists(atPath: output.path(percentEncoded: false)) {
                _ = try fileManager.replaceItemAt(output, withItemAt: partial)
            } else {
                try fileManager.moveItem(at: partial, to: output)
            }
        } catch {
            throw ReconstructionError.failed("Couldn't save the new model. \(error.localizedDescription)")
        }
    }

    /// Deletes `url` if it exists. Errors (including "no such file") are ignored.
    public static func removeIfPresent(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }
}
