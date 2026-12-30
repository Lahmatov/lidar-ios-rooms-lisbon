import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("BackupContentRules")
struct BackupContentRulesTests {
    private func includes(_ path: String, _ kind: ScanKind) -> Bool {
        let components = path.split(separator: "/").map(String.init)
        return BackupContentRules.includesScanFile(components: components, kind: kind)
    }

    @Test(arguments: [
        "meta.json", "model.usdz", "thumbnail.jpg", "Images/IMG_0001.HEIC", "exports/Mug-150pct.stl",
    ])
    func filesOfAnObjectScanAreIncluded(path: String) {
        #expect(includes(path, .object))
    }

    @Test(arguments: [
        "meta.json", "floorplan.json", "room.usdz", "layouts/Layout 1.json", ".layout-draft.json",
    ])
    func filesOfARoomScanAreIncluded(path: String) {
        #expect(includes(path, .room))
    }

    @Test func theCaptureCheckpointStaysOut() {
        #expect(!includes("Checkpoint/state.bin", .object))
        #expect(!includes("Checkpoint/a/b.bin", .object))
        // Only at the top of the scan folder.
        #expect(includes("exports/Checkpoint", .object))
    }

    @Test func unfinishedModelsStayOut() {
        #expect(!includes("model.partial.usdz", .object))
        #expect(!includes("exports/model.partial.usdz", .object))
    }

    @Test func hiddenFilesStayOut() {
        #expect(!includes(".DS_Store", .object))
        #expect(!includes("Images/.DS_Store", .object))
        #expect(!includes(".cache/file.bin", .room))
        #expect(!includes(".\u{301}x", .object))
    }

    @Test func theLayoutDraftCountsOnlyAtTheTopOfARoom() {
        #expect(!includes(".layout-draft.json", .object))
        #expect(!includes("layouts/.layout-draft.json", .room))
        #expect(!includes(".layout-draft.json/x", .room))
    }

    @Test func noComponentsAreNoFile() {
        #expect(!BackupContentRules.includesScanFile(components: [], kind: .room))
    }

    /// What the exporter includes the importer must accept, or a backup can't be restored.
    @Test(arguments: ScanKind.allCases)
    func includedFilesHaveAnAcceptedPath(kind: ScanKind) throws {
        let files = ["meta.json", "a/b/c.json", ".layout-draft.json", ".hidden", "a/.hidden", ".\u{301}x"]
        for file in files {
            let path = kind.directoryName + "/0A1B2C3D-0000-4000-8000-00000000000F/" + file
            let isAccepted = (try? BackupArchivePath(path)) != nil
            #expect(includes(file, kind) == isAccepted, "\(file)")
        }
    }

    @Test func scanKindsAreFoundByTheirFolder() {
        #expect(BackupFormat.scanKind(forTopLevelName: "Objects") == .object)
        #expect(BackupFormat.scanKind(forTopLevelName: "Rooms") == .room)
        #expect(BackupFormat.scanKind(forTopLevelName: "Catalog") == nil)
    }
}
