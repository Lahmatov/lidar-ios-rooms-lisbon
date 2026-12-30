import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("BackupTexts")
struct BackupTextsTests {
    private let locale = Locale(identifier: "en_US")

    @Test("sizes use decimal units with one fraction digit")
    func sizes() {
        #expect(BackupTexts.sizeText(0, locale: locale) == "0 bytes")
        #expect(BackupTexts.sizeText(1, locale: locale) == "1 byte")
        #expect(BackupTexts.sizeText(1_500, locale: locale) == "1.5 KB")
        #expect(BackupTexts.sizeText(2_000_000, locale: locale) == "2 MB")
        #expect(BackupTexts.sizeText(1_200_000_000, locale: locale) == "1.2 GB")
        #expect(BackupTexts.sizeText(-5, locale: locale) == "0 bytes")
    }

    @Test("the summary line counts in plural")
    func summaryPlural() {
        let line = BackupTexts.summaryLine(BackupFakeData.summary(), locale: locale, timeZone: .gmt)
        #expect(line.hasPrefix("12 rooms, 3 objects, 5 layouts, 40 furniture items, made on "))
        #expect(line.contains("2027"))
        #expect(line.hasSuffix(", 1.2 GB"))
    }

    @Test("the summary line counts in singular and falls back to the 3D models")
    func summarySingular() {
        var summary = BackupFakeData.summary()
        summary.roomScanCount = 1
        summary.objectScanCount = 1
        summary.layoutCount = 1
        summary.catalogItemCount = nil
        summary.furnitureModelCount = 1
        let line = BackupTexts.summaryLine(summary, locale: locale, timeZone: .gmt)
        #expect(line.hasPrefix("1 room, 1 object, 1 layout, 1 furniture model, made on "))
    }

    @Test("plan lines say what will happen and what happened, leaving out zeroes")
    func planLines() {
        let plan = BackupImportPlan(mode: .merge, scansAdded: 1, scansReplaced: 2, scansKept: 3, scansSkipped: 1)
        #expect(BackupTexts.planLines(plan, isDone: false) == [
            "1 scan will be added.",
            "2 scans will be replaced.",
            "3 scans on this iPhone will be kept.",
            "1 scan can't be read and will be skipped.",
        ])
        #expect(BackupTexts.planLines(plan, isDone: true).first == "1 scan added.")
    }

    @Test("plan lines cover replace all, furniture, files and settings")
    func planLinesReplaceAll() {
        let plan = BackupImportPlan(
            mode: .replaceAll, scansRemoved: 2, catalogItemsAdded: 1, catalogItemsKept: 2,
            filesSkipped: 1, replacesSettings: true
        )
        #expect(BackupTexts.planLines(plan, isDone: false) == [
            "2 scans will be removed.",
            "1 furniture item will be added.",
            "2 furniture items on this iPhone will be kept.",
            "1 damaged file will be skipped.",
            "Settings will be replaced.",
        ])
    }

    @Test("an empty plan says there is nothing to import")
    func emptyPlan() {
        #expect(BackupTexts.planLines(BackupImportPlan(mode: .merge), isDone: false) == [BackupTexts.nothingToImport])
    }

    @Test("the fixed texts name what matters")
    func fixedTexts() {
        #expect(BackupTexts.neverIncludedNote.contains("API key"))
        #expect(BackupTexts.neverIncludedNote.contains("AI data-sharing"))
        #expect(BackupTexts.neverIncludedNote.contains("encrypt"))
        #expect(BackupTexts.mergeRule.filter { $0 == "." }.count == 1)
        let message = BackupTexts.replaceAllMessage(BackupFakeData.summary(), locale: locale, timeZone: .gmt)
        #expect(message.contains("can't be undone"))
        #expect(message.contains("furniture"))
    }

    @Test("percent is clamped and whole")
    func percent() {
        #expect(BackupTexts.percent(BackupProgress(phase: .copying, completedBytes: 1, totalBytes: 3)) == 33)
        #expect(BackupTexts.percent(BackupProgress(phase: .preparing)) == 0)
        #expect(BackupTexts.percent(BackupProgress(phase: .copying, completedBytes: 9, totalBytes: 3)) == 100)
    }
}
