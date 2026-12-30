import Foundation
import SwiftUI
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// The pure parts of the Phase 7 shell: sections, the minute clock, the performance
/// overlay texts, catalog thumbnail keys and the Settings pages.
@MainActor
@Suite("DesignShell")
struct DesignShellTests {
    // MARK: Sections

    @Test("the sections keep the taskbar order and unique ids")
    func sectionOrder() {
        #expect(AppSection.allCases.map(\.title) == ["Objects", "Rooms", "Catalog", "Settings"])
        #expect(Set(AppSection.allCases.map(\.id)).count == AppSection.allCases.count)
        #expect(AppSection.initial == .objects)
    }

    @Test("a section is built the first time it is selected and stays built")
    func sectionsBuiltOnDemand() {
        var built: Set<AppSection> = [.objects]
        #expect(!built.contains(.catalog))
        built = AppSection.built(built, selected: .catalog)
        #expect(built == [.objects, .catalog])
        built = AppSection.built(built, selected: .objects)
        #expect(built == [.objects, .catalog])
        #expect(!built.contains(.settings))
    }

    // MARK: Clock

    @Test("the minute schedule ticks on every full minute, never per second")
    func minuteScheduleEntries() {
        // 1_699_999_980 is a full minute; the start is 20 s into the minute.
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let entries = Array(RetroMinuteSchedule().entries(from: start, mode: .normal).prefix(4))
        #expect(entries.count == 4)
        #expect(entries[0] == start)
        #expect(entries[1].timeIntervalSince(entries[0]) == 40)
        #expect(entries[2].timeIntervalSince(entries[1]) == 60)
        #expect(entries[3].timeIntervalSince(entries[2]) == 60)
        #expect(entries[1].timeIntervalSince1970.truncatingRemainder(dividingBy: 60) == 0)
    }

    @Test("on a full minute the next tick is a whole minute away")
    func minuteScheduleOnBoundary() {
        let start = Date(timeIntervalSince1970: 1_699_999_980)
        let entries = Array(RetroMinuteSchedule().entries(from: start, mode: .normal).prefix(2))
        #expect(entries[1].timeIntervalSince(entries[0]) == 60)
    }

    // MARK: Performance overlay

    private func makeSample(_ name: PerformanceSpanName, milliseconds: Double, end: TimeInterval = 10) -> PerformanceSample {
        PerformanceSample(name: name, durationSeconds: milliseconds / 1_000, endUptime: end, count: nil)
    }

    @Test("an empty snapshot shows placeholders")
    func overlayEmpty() {
        let summary = PerformanceOverlaySummary(snapshot: .empty)
        #expect(summary.frameRateText == "-- fps")
        #expect(summary.hitchCountText == "Hitches: 0")
        #expect(summary.lastHitchText == "Last hitch: none")
        #expect(summary.operations.isEmpty)
        #expect(summary.accessibilityValue.contains("No operations recorded"))
    }

    @Test("the overlay lists the slowest operation per name, at most three")
    func overlayOperations() {
        let snapshot = PerformanceSnapshot(
            recent: [
                makeSample(.catalogLoad, milliseconds: 40),
                makeSample(.catalogLoad, milliseconds: 90),
                makeSample(.scanListLoad, milliseconds: 20),
                makeSample(.roomOpen, milliseconds: 300),
                makeSample(.meshLoad, milliseconds: 5),
            ],
            framesPerSecond: 59.6,
            lowestFramesPerSecond: 31.2,
            uptime: 20
        )
        let summary = PerformanceOverlaySummary(snapshot: snapshot)
        #expect(summary.operations.map(\.name) == ["room.open", "catalog.load", "scans.list"])
        #expect(summary.operations.map(\.milliseconds) == ["300.0", "90.0", "20.0"])
        #expect(summary.frameRateText == "60 fps (low 31)")
    }

    @Test("the last hitch shows its length and age")
    func overlayHitch() {
        let hitch = PerformanceHitch(durationSeconds: 0.212, endUptime: 16)
        let snapshot = PerformanceSnapshot(hitchCount: 3, lastHitch: hitch, worstHitch: hitch, uptime: 20)
        let summary = PerformanceOverlaySummary(snapshot: snapshot)
        #expect(summary.hitchCountText == "Hitches: 3")
        #expect(summary.lastHitchText == "Last hitch: 212 ms, 4 s ago")
    }

    @Test("a non-finite frame rate cannot trap the overlay")
    func overlayNonFinite() {
        let snapshot = PerformanceSnapshot(framesPerSecond: .infinity, lowestFramesPerSecond: .nan)
        let summary = PerformanceOverlaySummary(snapshot: snapshot)
        #expect(summary.frameRateText == "? fps (low ?)")
    }

    // MARK: Catalog thumbnails

    private func makeItem(thumbnail: String? = "abc/thumbnail.jpg", model: String? = "abc/model.usdz") -> FurnitureItem {
        FurnitureItem(
            name: "Sofa", category: .sofa, widthCm: 200, depthCm: 90, heightCm: 80, source: .ikea,
            modelPath: model, thumbnailPath: thumbnail
        )
    }

    @Test("the file stamp changes with the path or the revision, not with other fields")
    func thumbnailStamp() {
        let item = makeItem()
        var renamed = item
        renamed.name = "Other"
        let first = CatalogThumbnailKey.fileStamp(for: item, revision: 0)
        #expect(first == CatalogThumbnailKey.fileStamp(for: renamed, revision: 0))
        #expect(first != CatalogThumbnailKey.fileStamp(for: item, revision: 1))
        #expect(first != CatalogThumbnailKey.fileStamp(for: makeItem(thumbnail: "xyz/thumbnail.jpg"), revision: 0))
    }

    @Test("an item without a thumbnail file has no file key but always a parametric one")
    func thumbnailKeys() {
        let item = makeItem(thumbnail: nil, model: nil)
        #expect(CatalogThumbnailKey.fileKey(for: item, fileURL: nil, revision: 0, points: 56, displayScale: 3) == nil)
        let key = CatalogThumbnailKey.parametricKey(for: item, points: 56, displayScale: 3)
        #expect(key.pixelSize == 192)
        #expect(key.isStoredOnDisk)
    }

    @Test("the file key uses the URL path and a bucketed pixel size")
    func thumbnailFileKey() throws {
        let url = URL(fileURLWithPath: "/tmp/catalog/abc/thumbnail.jpg")
        let key = try #require(
            CatalogThumbnailKey.fileKey(for: makeItem(), fileURL: url, revision: 2, points: 56, displayScale: 3)
        )
        guard case .file(let path, let stamp) = key.source else {
            Issue.record("expected a file source")
            return
        }
        #expect(path == url.path)
        #expect(stamp == CatalogThumbnailKey.fileStamp(for: makeItem(), revision: 2))
        #expect(key.pixelSize == 192)
    }

    @Test("larger Dynamic Type sizes share a bucket instead of creating a key per size")
    func thumbnailBuckets() {
        let item = makeItem()
        let small = CatalogThumbnailKey.parametricKey(for: item, points: 56, displayScale: 3)
        let slightlyLarger = CatalogThumbnailKey.parametricKey(for: item, points: 60, displayScale: 3)
        #expect(small == slightlyLarger)
    }

    // MARK: Catalog status text

    @Test("the status bar counts items", arguments: [
        (0, 0, "0 items"), (1, 1, "1 item"), (12, 12, "12 items"), (3, 12, "3 of 12 items"), (5, 2, "5 items"),
    ])
    func statusCount(shown: Int, total: Int, expected: String) {
        #expect(CatalogStatusText.itemCount(shown: shown, total: total) == expected)
    }

    // MARK: Settings

    @Test("the Settings pages are General, Backup, AI, Layout checks, Diagnostics and About")
    func settingsTabs() {
        let titles = SettingsTab.allCases.map(\.title)
        #expect(titles == ["General", "Backup", "AI", "Layout checks", "Diagnostics", "About"])
        #expect(SettingsDiagnosticsText.debugNote.contains("ScanSpace Release"))
    }

    // MARK: Gallery

    @Test("the gallery prints palette colours as six hex digits")
    func galleryHex() {
        #expect(RetroGalleryScreen.hexText(RetroPalette.titleBarStart) == "#000080")
        #expect(RetroGalleryScreen.hexText(RetroPalette.darkShadow) == "#000000")
        #expect(RetroGalleryScreen.hexText(RetroPalette.face) == "#C0C0C0")
    }
}
