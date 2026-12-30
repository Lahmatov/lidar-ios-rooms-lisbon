import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("PerformanceReport item counts")
struct PolishPerformanceReportTests {
    private func polishContext(
        isDebug: Bool = false, counts: PerformanceItemCounts = .unknown
    ) -> PerformanceReportContext {
        PerformanceReportContext(
            appVersion: "2.0.1", buildNumber: "77", isDebugBuild: isDebug, deviceModel: "iPhone18,1",
            systemVersion: "26.1", graphicsQuality: .nice, generatedAt: Date(timeIntervalSince1970: 0),
            itemCounts: counts
        )
    }

    @Test func noItemsLineWhenNothingIsKnown() {
        let text = PerformanceReport.text(snapshot: .empty, context: polishContext())
        #expect(!text.contains("Items:"))
        #expect(PerformanceItemCounts.unknown.isEmpty)
        #expect(PerformanceItemCounts.unknown.reportLine == nil)
    }

    @Test func itemsLineFollowsTheDeviceLine() {
        let counts = PerformanceItemCounts(objectScans: 4, roomScans: 2, catalogItems: 61, placedItems: 38)
        let lines = PerformanceReport.text(snapshot: .empty, context: polishContext(counts: counts))
            .components(separatedBy: "\n")
        let deviceIndex = lines.firstIndex { $0.hasPrefix("Device ") }
        #expect(deviceIndex != nil)
        let itemIndex = deviceIndex.map { $0 + 1 } ?? 0
        #expect(lines[itemIndex] == "Items: 4 object scans, 2 room scans, 61 catalog items, 38 placed")
    }

    @Test func onlyKnownCountsArePrinted() {
        let counts = PerformanceItemCounts(roomScans: 1, placedItems: 9)
        #expect(counts.reportLine == "Items: 1 room scans, 9 placed")
        #expect(!counts.isEmpty)
    }

    @Test func negativeCountsPrintAsZero() {
        let counts = PerformanceItemCounts(objectScans: -5, placedItems: -1)
        #expect(counts.reportLine == "Items: 0 object scans, 0 placed")
    }

    @Test func largestCountTakesTheMaximumOverKeptAndRecentSamples() {
        let kept = [perfSample(.layoutLoad, seconds: 0.2, end: 5, count: 12)]
        let stats = PerformanceSpanStats(
            name: .layoutLoad, count: 3, totalSeconds: 0.5, maxSeconds: 0.2, lastSeconds: 0.1, slowest: kept
        )
        let recent = [
            perfSample(.layoutLoad, seconds: 0.1, end: 6, count: 40),
            perfSample(.layoutLoad, seconds: 0.1, end: 7, count: nil),
            perfSample(.catalogLoad, seconds: 0.1, end: 8, count: 900),
        ]
        let snapshot = PerformanceSnapshot(spans: [stats], recent: recent, uptime: 10)
        #expect(PerformanceItemCounts.largestCount(of: .layoutLoad, in: snapshot) == 40)
        #expect(PerformanceItemCounts.largestCount(of: .catalogLoad, in: snapshot) == 900)
    }

    @Test func largestCountIsNilWithoutACountedSample() {
        let snapshot = PerformanceSnapshot(recent: [perfSample(.layoutLoad, seconds: 0.1, end: 1)], uptime: 2)
        #expect(PerformanceItemCounts.largestCount(of: .layoutLoad, in: snapshot) == nil)
        #expect(PerformanceItemCounts.largestCount(of: .roomOpen, in: .empty) == nil)
    }

    @Test func headerStillNamesBuildDeviceAndQuality() {
        let release = PerformanceReport.text(snapshot: .empty, context: polishContext())
        #expect(release.contains("App 2.0.1 (77), Release build, graphics: \(GraphicsQuality.nice.displayName)"))
        #expect(release.contains("Device iPhone18,1, iOS 26.1"))
        let debug = PerformanceReport.text(snapshot: .empty, context: polishContext(isDebug: true))
        #expect(debug.contains("Debug build"))
    }

    @Test func reportWithCountsHoldsNoPathOrName() {
        let counts = PerformanceItemCounts(objectScans: 3, roomScans: 1, catalogItems: 20, placedItems: 5)
        let text = PerformanceReport.text(snapshot: .empty, context: polishContext(counts: counts))
        #expect(!text.contains("/"))
        #expect(!text.contains("\\"))
        #expect(!text.contains("sk-ant"))
    }
}
