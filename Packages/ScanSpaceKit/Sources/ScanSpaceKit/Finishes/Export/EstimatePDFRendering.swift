import Foundation

/// Draws a laid-out estimate into a PDF file. The app implements it with UIKit; tests
/// use a fake.
public protocol EstimatePDFRendering: Sendable {
    /// Writes `document` to `url`, one PDF page per document page. Synchronous and
    /// blocking: call it through `BlockingWork.run`.
    func renderPDF(_ document: EstimatePDFDocument, to url: URL) throws
}

/// Names, places and removes the exported files.
///
/// Every export gets a folder of its own in the temporary directory, so the file can have
/// a readable name for the share sheet and two exports never write to the same file:
/// `ScanSpace-estimate-<uuid>/ScanSpace-estimate-Living room.pdf`.
public enum EstimateExportFiles {
    /// Starts the names of the folders and of the files in them.
    public static let prefix = "ScanSpace-estimate-"
    /// Folders older than this are leftovers of a process that ended before it cleaned up.
    public static let staleAge: TimeInterval = 5 * 60
    /// Upper bound for a file name in UTF-8 bytes, below the file system's 255.
    public static let maxFileNameBytes = 200

    /// `ScanSpace-estimate-<scan name>.<extension>`. Path separators, control characters
    /// and characters other systems refuse become "-"; a blank name becomes "room".
    public static func fileName(scanName: String, fileExtension: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        let scalars = scanName.unicodeScalars.map { forbidden.contains($0) ? "-" : Character($0) }
        var base = String(scalars).trimmingCharacters(in: .whitespaces)
        let tail = ".\(fileExtension)"
        let budget = maxFileNameBytes - prefix.utf8.count - tail.utf8.count
        while !base.isEmpty, base.utf8.count > budget { base.removeLast() }
        base = base.trimmingCharacters(in: .whitespaces)
        return prefix + (base.isEmpty ? "room" : base) + tail
    }

    /// A new folder URL in `directory`; the folder is not created.
    static func makeFolderURL(in directory: URL) -> URL {
        directory.appending(path: prefix + UUID().uuidString, directoryHint: .isDirectory)
    }

    /// Deletes exports that a killed or crashed process left in the temporary directory.
    /// Younger folders are kept: they may still be shared. Blocking; call it through
    /// `BlockingWork.run`.
    public static func removeStaleFiles(
        in directory: URL = FileManager.default.temporaryDirectory,
        now: Date = Date()
    ) {
        let fileManager = FileManager.default
        let entries = (try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: []
        )) ?? []
        for entry in entries where entry.lastPathComponent.hasPrefix(prefix) {
            let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey])
            guard let modified = values?.contentModificationDate, now.timeIntervalSince(modified) > staleAge else {
                continue
            }
            try? fileManager.removeItem(at: entry)
        }
    }
}
