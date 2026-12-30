import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("ExportOptions")
struct ExportOptionsTests {
    struct ScaleCase: Sendable, CustomTestStringConvertible {
        var scale: Double
        var clamped: Double
        var percent: Int
        var testDescription: String { "\(scale) → \(clamped) (\(percent)%)" }
    }

    static let scaleCases: [ScaleCase] = [
        ScaleCase(scale: 1, clamped: 1, percent: 100),
        ScaleCase(scale: 1.25, clamped: 1.25, percent: 125),
        ScaleCase(scale: 1.5, clamped: 1.5, percent: 150),
        ScaleCase(scale: 0.5, clamped: 0.5, percent: 50),
        ScaleCase(scale: 2, clamped: 2, percent: 200),
        ScaleCase(scale: 0.1, clamped: 0.5, percent: 50),
        ScaleCase(scale: -1, clamped: 0.5, percent: 50),
        ScaleCase(scale: 3, clamped: 2, percent: 200),
        ScaleCase(scale: .nan, clamped: 1, percent: 100),
        ScaleCase(scale: .infinity, clamped: 1, percent: 100),
    ]

    @Test(arguments: ExportOptionsTests.scaleCases)
    func scaleIsClampedAndRounded(_ testCase: ScaleCase) {
        let options = ExportOptions(scale: testCase.scale)
        #expect(options.clampedScale == testCase.clamped)
        #expect(options.scalePercent == testCase.percent)
    }

    @Test func scaleRangeIsFiftyToTwoHundredPercent() {
        #expect(ExportOptions.scaleRange == 0.5...2.0)
    }

    @Test func flatBaseIsEnabledOnlyWithAHeight() {
        #expect(!ExportOptions().isFlatBaseEnabled)
        #expect(ExportOptions(flatBaseHeight: 0).isFlatBaseEnabled)
        #expect(ExportOptions(flatBaseHeight: 0.002).isFlatBaseEnabled)
    }

    @Test(arguments: [
        (MeshExportFormat.stl, "stl", "STL"),
        (MeshExportFormat.obj, "obj", "OBJ"),
    ])
    func formatNames(format: MeshExportFormat, fileExtension: String, displayName: String) {
        #expect(format.fileExtension == fileExtension)
        #expect(format.displayName == displayName)
        #expect(format.id == fileExtension)
    }
}
