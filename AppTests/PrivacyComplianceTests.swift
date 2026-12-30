import Foundation
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// RoomAssistantScreensTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// Phase 7.2: the privacy policy key survived the build, and the texts of the new rows.
@MainActor
@Suite("PrivacyCompliance")
struct PrivacyComplianceTests {
    @Test("Info.plist carries the privacy policy address as an https URL")
    func infoPlistHoldsHTTPSAddress() {
        let value = Bundle.main.object(forInfoDictionaryKey: "SCANSPACE_PRIVACY_POLICY_URL") as? String
        let isHTTPS = value?.hasPrefix("https://") ?? false
        #expect(isHTTPS)

        // The link the app shows is this value, parsed. The default in
        // Config/Signing.xcconfig is deliberately the example.com placeholder ("not
        // configured"): it parses to no link and the app shows the bundled summary. An
        // address set in Local.xcconfig must come out as an https link.
        let link = AppLinks.privacyPolicyURL
        let matchesInfoValue = link == AppLinks.parsePrivacyPolicyURL(value)
        let isHTTPSOrAbsent = link.map { $0.scheme?.lowercased() == "https" } ?? true
        #expect(matchesInfoValue)
        #expect(isHTTPSOrAbsent)
    }

    @Test("the status line is the disclosure text, with the date when granted")
    func statusLineIncludesDate() {
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let consent = AIDataSharingConsent.grant(at: date)
        let text = SettingsPrivacyText.status(for: consent, date: consent.grantDate)
        #expect(text.hasPrefix("Allowed on "))
        #expect(SettingsPrivacyText.status(for: .notAsked) == AIDataSharingDisclosure.statusText(for: .notAsked))
    }

    @Test("no-key wording is optional and never sells or locks")
    func wordingIsOptional() {
        let texts = [
            SettingsPrivacyText.optionalNote,
            AssistantMessagePresentation.settingsHint,
        ]
        for text in texts {
            let lowered = text.lowercased()
            for word in ["locked", "premium", "unlock", "upgrade", "buy"] {
                #expect(!lowered.contains(word))
            }
        }
        #expect(SettingsPrivacyText.optionalNote.contains("Settings"))
        #expect(AssistantMessagePresentation.settingsHint.hasPrefix("Add"))
    }
}
