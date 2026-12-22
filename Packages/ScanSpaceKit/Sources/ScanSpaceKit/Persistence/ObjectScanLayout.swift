import Foundation

/// File layout inside an object scan folder (`Documents/Objects/<uuid>/`):
///
/// ```
/// meta.json
/// Images/          photos taken by ObjectCaptureSession (HEIC)
/// Checkpoint/      ObjectCaptureSession / PhotogrammetrySession checkpoint data; deleted
///                  once the model is built
/// model.usdz       reconstructed, textured model (metres, +Y up)
/// thumbnail.jpg    preview for the scan list
/// exports/         STL / OBJ files for 3D printing (millimetres, +Z up)
/// ```
///
/// Only top-level names end up in `meta.files` (`ScanStore.syncFileList`), so the
/// directories appear there as `Images`, `Checkpoint` and `exports`.
public enum ObjectScanLayout {
    public static let imagesDirectoryName = "Images"
    public static let checkpointDirectoryName = "Checkpoint"
    public static let modelFileName = "model.usdz"
    public static let thumbnailFileName = "thumbnail.jpg"
    public static let exportsDirectoryName = "exports"

    public static func imagesDirectory(in scanFolder: URL) -> URL {
        scanFolder.appending(path: imagesDirectoryName, directoryHint: .isDirectory)
    }

    /// `true` if the folder holds at least one visible file. The capture creates the folder
    /// before the first photo, so its existence alone says nothing. A missing folder counts
    /// as empty.
    public static func containsPhotos(in imagesDirectory: URL) -> Bool {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: imagesDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        return !contents.isEmpty
    }

    public static func checkpointDirectory(in scanFolder: URL) -> URL {
        scanFolder.appending(path: checkpointDirectoryName, directoryHint: .isDirectory)
    }

    public static func modelURL(in scanFolder: URL) -> URL {
        scanFolder.appending(path: modelFileName, directoryHint: .notDirectory)
    }

    public static func thumbnailURL(in scanFolder: URL) -> URL {
        scanFolder.appending(path: thumbnailFileName, directoryHint: .notDirectory)
    }

    public static func exportsDirectory(in scanFolder: URL) -> URL {
        scanFolder.appending(path: exportsDirectoryName, directoryHint: .isDirectory)
    }

    /// File name for an export, e.g. `Coffee mug.stl`, `Coffee mug-150pct-flat.obj`.
    ///
    /// Path separators and characters that are invalid on common file systems are
    /// replaced by `-`; a blank result falls back to `model`. The name part is shortened
    /// (on a character boundary) so the whole file name stays within
    /// `maxExportFileNameBytes` UTF-8 bytes, well below the 255-byte file-system limit.
    /// The same scan name and options always give the same file name, so re-exporting
    /// overwrites the old file.
    public static func exportFileName(scanName: String, options: ExportOptions) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        let sanitizedScalars = scanName.unicodeScalars.map { forbidden.contains($0) ? "-" : Character($0) }
        var base = String(sanitizedScalars).trimmingCharacters(in: .whitespaces)
        // A leading dot would hide the file in Files/Finder.
        while base.hasPrefix(".") { base.removeFirst() }

        var tail = ""
        if options.scalePercent != 100 { tail += "-\(options.scalePercent)pct" }
        if options.isFlatBaseEnabled { tail += "-flat" }
        tail += ".\(options.format.fileExtension)"

        let budget = maxExportFileNameBytes - tail.utf8.count
        while base.utf8.count > budget { base.removeLast() }
        base = base.trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = "model" }
        return base + tail
    }

    /// Upper bound for `exportFileName` in UTF-8 bytes.
    public static let maxExportFileNameBytes = 200
}
