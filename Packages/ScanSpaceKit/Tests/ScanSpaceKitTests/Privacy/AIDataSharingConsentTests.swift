import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("AIDataSharingConsent")
struct AIDataSharingConsentTests {
    private static let wholeSecondDate = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func decode(_ json: String) throws -> AIDataSharingConsent {
        try JSONDecoder().decode(AIDataSharingConsent.self, from: Data(json.utf8))
    }

    @Test("notAsked and declined are not granted")
    func notGrantedStates() {
        let notAsked = AIDataSharingConsent.notAsked
        let declined = AIDataSharingConsent.declined

        #expect(!notAsked.isGranted)
        #expect(!declined.isGranted)
        #expect(!notAsked.isOutdated)
        #expect(!declined.isOutdated)
    }

    @Test("grant(at:) is granted for the current text version with a whole-second date")
    func grantIsCurrent() {
        let consent = AIDataSharingConsent.grant(at: Date(timeIntervalSinceReferenceDate: 800_000_000.75))

        #expect(consent.isGranted)
        #expect(!consent.isOutdated)
        #expect(consent == .granted(version: AIDataSharingConsent.currentTextVersion, date: Self.wholeSecondDate))
        let seconds = consent.grantDate?.timeIntervalSinceReferenceDate ?? -1
        #expect(seconds == seconds.rounded(.down))
    }

    @Test("a grant for another text version is not granted and is outdated", arguments: [-1, 1])
    func otherVersion(offset: Int) {
        let consent = AIDataSharingConsent.granted(
            version: AIDataSharingConsent.currentTextVersion + offset, date: Self.wholeSecondDate
        )

        #expect(!consent.isGranted)
        #expect(consent.isOutdated)
    }

    @Test("isGranted(forTextVersion:) compares the version exactly")
    func versionCheck() {
        let consent = AIDataSharingConsent.granted(version: 3, date: Self.wholeSecondDate)

        #expect(consent.isGranted(forTextVersion: 3))
        #expect(!consent.isGranted(forTextVersion: 2))
        #expect(!AIDataSharingConsent.declined.isGranted(forTextVersion: 3))
    }

    @Test("grantDate is nil unless granted")
    func grantDate() {
        #expect(AIDataSharingConsent.notAsked.grantDate == nil)
        #expect(AIDataSharingConsent.declined.grantDate == nil)
        #expect(AIDataSharingConsent.grant(at: Self.wholeSecondDate).grantDate == Self.wholeSecondDate)
    }

    @Test("all three states survive a JSON round trip")
    func roundTrip() throws {
        let states: [AIDataSharingConsent] = [.notAsked, .declined, .grant(at: Self.wholeSecondDate)]

        for state in states {
            let data = try JSONEncoder().encode(state)
            let decoded = try JSONDecoder().decode(AIDataSharingConsent.self, from: data)
            #expect(decoded == state)
        }
    }

    @Test("unreadable input decodes as notAsked (fail closed)", arguments: [
        "{}",
        #"{"state":"bogus"}"#,
        #"{"state":"granted"}"#,
        #"{"state":"granted","version":1}"#,
        #"{"state":"granted","date":5}"#,
        #"{"state":"granted","version":"x","date":5}"#,
    ])
    func failsClosed(json: String) throws {
        let decoded = try decode(json)

        #expect(decoded == .notAsked)
        #expect(!decoded.isGranted)
    }

    @Test("a complete granted object decodes")
    func decodesGranted() throws {
        let decoded = try decode(#"{"state":"granted","version":1,"date":800000000}"#)

        #expect(decoded == .granted(version: 1, date: Self.wholeSecondDate))
    }
}
