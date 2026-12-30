import Testing
@testable import ScanSpaceKit

@Suite("PerformanceSpanName")
struct PerformanceSpanNameTests {
    @Test func keepsAllowedCharacters() {
        let name = PerformanceSpanName(rawValue: "room.open_v2-A")
        #expect(name.rawValue == "room.open_v2-A")
        #expect(name.description == "room.open_v2-A")
    }

    @Test func dropsSlashesSpacesAndNonASCII() {
        #expect(PerformanceSpanName(rawValue: "a/b c").rawValue == "abc")
        #expect(PerformanceSpanName(rawValue: "Größe 😀").rawValue == "Gre")
        #expect(PerformanceSpanName(rawValue: "/Users/me/Scan Kitchen.usdz").rawValue == "UsersmeScanKitchen.usdz")
    }

    @Test func emptyOrFullyStrippedBecomesUnnamed() {
        #expect(PerformanceSpanName(rawValue: "").rawValue == "unnamed")
        #expect(PerformanceSpanName(rawValue: " / ").rawValue == "unnamed")
        #expect(PerformanceSpanName(rawValue: "😀").rawValue == "unnamed")
    }

    @Test func cutsToMaximumLength() {
        let long = String(repeating: "a", count: 60)
        let name = PerformanceSpanName(rawValue: long)
        #expect(name.rawValue.count == PerformanceSpanName.maximumLength)
        #expect(PerformanceSpanName.maximumLength == 48)
        let exact = String(repeating: "b", count: 48)
        #expect(PerformanceSpanName(rawValue: exact).rawValue == exact)
    }

    @Test func keyLikeNamesAreRedacted() {
        #expect(PerformanceSpanName(rawValue: "sk-ant-api03-abcdef").rawValue == "unnamed")
        #expect(PerformanceSpanName(rawValue: "SK-ANT-xyz").rawValue == "unnamed")
        // Characters dropped by the filter cannot hide the marker.
        #expect(PerformanceSpanName(rawValue: "sk- ant-xyz").rawValue == "unnamed")
    }

    @Test func stringLiteralAndRawValueAgree() {
        let literal: PerformanceSpanName = "room open"
        #expect(literal == PerformanceSpanName(rawValue: "room open"))
        #expect(literal.rawValue == "roomopen")
    }

    @Test func ordersByRawValue() {
        let first: PerformanceSpanName = "alpha"
        let second: PerformanceSpanName = "beta"
        #expect(first < second)
        #expect(!(second < first))
        #expect([second, first].sorted() == [first, second])
    }

    @Test func builtInNamesAreAlreadySanitised() {
        let names: [PerformanceSpanName] = [
            .appLaunch, .scanListLoad, .scanDelete, .catalogLoad, .catalogFilter, .catalogSave,
            .roomOpen, .floorPlanLoad, .planLayout, .scene3DOpen, .scene3DUpdate, .modelLoad,
            .parametricBuild, .thumbnailRender, .thumbnailDecode, .layoutLoad, .layoutSave,
            .layoutValidation, .aiRoundTrip, .aiProposal, .meshLoad, .meshExport,
            .floorPlanProcessing, .settingsSave,
            .finishesLoad, .finishesSave, .estimateBuild, .estimateExport, .scene3DFinishes,
            .planEditLoad, .planEditSave, .planEditCommit, .planEditDrag, .planEditPropagate,
            .backupExport, .backupInspect, .backupPrepare, .backupCommit,
            .arSessionStart, .arContentBuild, .arAlignment, .arPhoto,
        ]
        #expect(Set(names).count == names.count)
        for name in names {
            #expect(PerformanceSpanName(rawValue: name.rawValue) == name, "\(name.rawValue) changes when sanitised")
            #expect(name.rawValue != "unnamed")
        }
    }
}
