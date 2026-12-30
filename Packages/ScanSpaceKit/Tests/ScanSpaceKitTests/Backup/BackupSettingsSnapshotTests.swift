import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("BackupSettingsSnapshot")
struct BackupSettingsSnapshotTests {
    private func decode(_ json: String) throws -> BackupSettingsSnapshot {
        try BackupSettingsCodec.decode(Data(json.utf8))
    }

    @Test func roundTrips() throws {
        let snapshot = BackupSettingsSnapshot(settings: BackupTestDevice.customSettings)
        let decoded = try BackupSettingsCodec.decode(try BackupSettingsCodec.encode(snapshot))
        #expect(decoded == snapshot)
        #expect(decoded.applied(to: .default) == BackupTestDevice.customSettings)
    }

    @Test func theDefaultModelIsNotPinned() throws {
        let snapshot = BackupSettingsSnapshot(settings: .default)
        #expect(snapshot.customAIModel == nil)
        let json = String(decoding: try BackupSettingsCodec.encode(snapshot), as: UTF8.self)
        #expect(!json.contains("customAIModel"))

        var custom = AppSettings.default
        custom.claudeModel = "claude-custom-1"
        #expect(snapshot.applied(to: custom).claudeModel == AppSettings.defaultClaudeModel)
    }

    @Test func thePerformanceOverlayStaysAsItIs() {
        var source = AppSettings.default
        source.showsPerformanceOverlay = true
        var target = AppSettings.default
        target.showsPerformanceOverlay = false
        let applied = BackupSettingsSnapshot(settings: source).applied(to: target)
        #expect(!applied.showsPerformanceOverlay)
    }

    @Test func missingAndUnknownValuesFallBackToDefaults() throws {
        let empty = try decode("{}")
        #expect(empty == BackupSettingsSnapshot(settings: .default))

        let odd = try decode(#"{"schemaVersion":1,"lengthUnit":"furlong","graphicsQuality":7,"layoutEditor":[]}"#)
        #expect(odd == BackupSettingsSnapshot(settings: .default))

        let partial = try decode(#"{"schemaVersion":1,"lengthUnit":"mm","somethingNew":true}"#)
        #expect(partial.lengthUnit == .mm)
        #expect(partial.graphicsQuality == .fast)
    }

    @Test func aHostileModelNameIsCutOrDropped() throws {
        let long = try decode(#"{"customAIModel":"\#(String(repeating: "m", count: 5_000))"}"#)
        #expect(long.customAIModel?.count == BackupSettingsSnapshot.maxModelNameLength)
        let multiline = try decode(#"{"customAIModel":"claude\nX-Header: 1"}"#)
        #expect(multiline.customAIModel == nil)
        let blank = try decode(#"{"customAIModel":"   "}"#)
        #expect(blank.customAIModel == nil)
        let standard = try decode(#"{"customAIModel":"\#(AppSettings.defaultClaudeModel)"}"#)
        #expect(standard.customAIModel == nil)
    }

    @Test func otherFilesAreRefused() {
        #expect(throws: BackupError.self) { try decode("not json") }
        #expect(throws: BackupError.self) { try decode("[1, 2]") }
        #expect(throws: BackupError.self) { try decode(#"{"schemaVersion":2}"#) }
        #expect(throws: BackupError.self) { try decode(#"{"schemaVersion":0}"#) }
        let tooLarge = Data(count: BackupLimits.maxSettingsBytes + 1)
        #expect(throws: BackupError.limitExceeded("Its settings file is too large.")) {
            try BackupSettingsCodec.decode(tooLarge)
        }
    }
}
