import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("RoomScanLayout")
struct RoomScanLayoutTests {
    private let folder = URL(filePath: "/tmp/ScanSpaceRoomLayout", directoryHint: .isDirectory)

    @Test("file names")
    func fileNames() {
        #expect(RoomScanLayout.modelFileName == "room.usdz")
        #expect(RoomScanLayout.capturedDataFileName == "room.json")
        #expect(RoomScanLayout.floorPlanFileName == "floorplan.json")
    }

    @Test("URLs are files inside the scan folder")
    func urls() {
        let urls = [
            (RoomScanLayout.modelURL(in: folder), "room.usdz"),
            (RoomScanLayout.capturedDataURL(in: folder), "room.json"),
            (RoomScanLayout.floorPlanURL(in: folder), "floorplan.json"),
        ]

        for (url, name) in urls {
            #expect(url.lastPathComponent == name)
            // Not compared as a whole path: a directory URL's path may end in "/".
            #expect(url.deletingLastPathComponent().lastPathComponent == "ScanSpaceRoomLayout")
            #expect(url.deletingLastPathComponent().path(percentEncoded: false).hasPrefix("/tmp/ScanSpaceRoomLayout"))
        }
    }
}
