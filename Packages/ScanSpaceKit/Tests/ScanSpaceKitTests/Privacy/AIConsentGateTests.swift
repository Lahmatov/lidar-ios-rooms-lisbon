import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("AIConsentGate")
struct AIConsentGateTests {
    private static let fixedNow = Date(timeIntervalSinceReferenceDate: 800_000_123)

    private func makeGate(_ consent: AIDataSharingConsent) -> (AIConsentGate, InMemorySettingsStore) {
        let store = InMemorySettingsStore(aiDataSharingConsent: consent)
        let gate = AIConsentGate(settingsStore: store, now: { Self.fixedNow })
        return (gate, store)
    }

    @Test("requireConsent throws consentRequired without a current grant", arguments: [
        AIDataSharingConsent.notAsked,
        AIDataSharingConsent.declined,
        AIDataSharingConsent.granted(version: AIDataSharingConsent.currentTextVersion + 1, date: Date(timeIntervalSinceReferenceDate: 1)),
    ])
    func throwsWithoutGrant(consent: AIDataSharingConsent) {
        let (gate, _) = makeGate(consent)

        #expect(throws: ClaudeError.consentRequired) {
            try gate.requireConsent()
        }
        #expect(!gate.isGranted)
    }

    @Test("requireConsent passes for a current grant")
    func passesWithGrant() throws {
        let (gate, _) = makeGate(.grant(at: Self.fixedNow))

        try gate.requireConsent()

        #expect(gate.isGranted)
    }

    @Test("grant stores the current version with the clock's date")
    func grantStores() {
        let (gate, store) = makeGate(.notAsked)

        gate.grant()

        #expect(store.loadAIDataSharingConsent() == .granted(
            version: AIDataSharingConsent.currentTextVersion, date: Self.fixedNow
        ))
        #expect(gate.consent == store.loadAIDataSharingConsent())
    }

    @Test("decline after grant withdraws the consent")
    func withdrawal() {
        let (gate, store) = makeGate(.notAsked)
        gate.grant()

        gate.decline()

        #expect(store.loadAIDataSharingConsent() == .declined)
        #expect(throws: ClaudeError.consentRequired) {
            try gate.requireConsent()
        }
    }
}
