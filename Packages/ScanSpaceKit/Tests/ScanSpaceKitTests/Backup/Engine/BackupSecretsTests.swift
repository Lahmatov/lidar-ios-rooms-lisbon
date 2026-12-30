import Foundation
import Testing
@testable import ScanSpaceKit

/// The API key and the AI consent never reach an archive, and an import never changes the
/// consent (docs/adr/0007, decision 5).
@Suite("Backup secrets")
struct BackupSecretsTests {
    private static let fakeKey = "sk-test-0123456789-not-a-real-key"

    @Test(arguments: [BackupScope.everything, .scan(id: BackupTestIDs.room, kind: .room)])
    func noArchiveHoldsTheKeyOrTheConsent(scope: BackupScope) async throws {
        // The key exists on the device; the exporter has no parameter to receive it.
        let secrets = InMemorySecretStore(values: [.claudeAPIKey: Self.fakeKey])
        let device = try BackupTestDevice(
            settings: BackupTestDevice.customSettings, consent: .grant(at: TestDates.jan1)
        )
        try device.populate()
        let archive = try await device.backup(scope)

        let storedKey = try secrets.string(for: .claudeAPIKey)
        #expect(storedKey == Self.fakeKey)
        let text = String(decoding: try Data(contentsOf: archive), as: UTF8.self).lowercased()
        #expect(text.contains("manifest.json"))
        for word in [Self.fakeKey, "aiDataSharingConsent", "consent", "api-key", "apikey"] {
            let isPresent = text.contains(word.lowercased())
            #expect(!isPresent, "The archive holds “\(word)”.")
        }
    }

    @Test func theSettingsFileHasExactlyItsSixKeys() throws {
        let snapshot = BackupSettingsSnapshot(settings: BackupTestDevice.customSettings)
        let data = try BackupSettingsCodec.encode(snapshot)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == [
            "schemaVersion", "lengthUnit", "graphicsQuality", "layoutValidator", "layoutEditor", "customAIModel",
        ])
    }

    @Test func anImportNeitherGrantsNorWithdrawsConsent() async throws {
        let consents: [AIDataSharingConsent] = [.notAsked, .declined, .grant(at: TestDates.jan1)]
        for (exported, existing) in zip(consents, consents.reversed()) {
            let source = try BackupTestDevice(consent: exported)
            try source.addObject(changedAt: TestDates.jan1)
            let archive = try await source.backup()
            let target = try BackupTestDevice(consent: existing)
            let importer = target.importer()
            _ = try await importer.commit(
                try await importer.prepareImport(archiveAt: archive, mode: .replaceAll) { _ in }
            )
            let consent = target.settings.loadAIDataSharingConsent()
            #expect(consent == existing)
        }
    }
}
