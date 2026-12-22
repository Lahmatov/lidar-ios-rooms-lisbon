import Foundation
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// The small pure parts of the scan list screens (texts and row equality).
@MainActor
@Suite("Scan list screens")
struct ScanScreensLogicTests {
    private func scanScreensMake(
        name: String = "Mug",
        files: [String] = [],
        modifiedAt: Date? = nil
    ) -> ScanMeta {
        ScanMeta(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001") ?? UUID(),
            kind: .object,
            name: name,
            createdAt: Date(timeIntervalSince1970: 1_000),
            modifiedAt: modifiedAt,
            files: files
        )
    }

    @Test("file count text is empty without files, singular for one and plural otherwise")
    func fileCountTexts() {
        #expect(ScanRow.fileCountText(fileCount: 0) == nil)
        #expect(ScanRow.fileCountText(fileCount: -1) == nil)
        #expect(ScanRow.fileCountText(fileCount: 1) == "1 file")
        #expect(ScanRow.fileCountText(fileCount: 2) == "2 files")
    }

    @Test("status bar text counts objects and rooms with the right plural")
    func statusTexts() {
        #expect(ScanListStatusText.text(count: 0, kind: .object) == "0 objects")
        #expect(ScanListStatusText.text(count: 1, kind: .object) == "1 object")
        #expect(ScanListStatusText.text(count: 5, kind: .room) == "5 rooms")
        #expect(ScanListStatusText.text(count: 1, kind: .room) == "1 room")
    }

    @Test("rows with the same scan and thumbnail are equal, so SwiftUI can skip them")
    func rowsEqualWhenUnchanged() {
        let scan = scanScreensMake(files: ["a.jpg"])
        let url = URL(fileURLWithPath: "/tmp/a/thumbnail.jpg")
        #expect(ScanRow(scan: scan, thumbnailURL: url) == ScanRow(scan: scan, thumbnailURL: url))
    }

    @Test("a renamed scan, a new thumbnail file or a new modification date makes the row differ")
    func rowsDifferWhenChanged() {
        let scan = scanScreensMake()
        let url = URL(fileURLWithPath: "/tmp/a/thumbnail.jpg")
        let base = ScanRow(scan: scan, thumbnailURL: url)
        #expect(base != ScanRow(scan: scanScreensMake(name: "Vase"), thumbnailURL: url))
        #expect(base != ScanRow(scan: scan, thumbnailURL: nil))
        #expect(base != ScanRow(scan: scanScreensMake(modifiedAt: Date(timeIntervalSince1970: 2_000)), thumbnailURL: url))
    }
}
