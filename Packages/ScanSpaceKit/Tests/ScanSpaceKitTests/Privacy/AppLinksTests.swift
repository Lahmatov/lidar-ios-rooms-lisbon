import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("AppLinks and PrivacyNotes")
struct AppLinksTests {
    @Test("https addresses are accepted", arguments: [
        "https://scanspace.app/privacy",
        "  https://scanspace.app/privacy  ",
        "HTTPS://scanspace.app/privacy",
    ])
    func accepted(text: String) {
        let url = AppLinks.httpsURL(from: text)

        #expect(url != nil)
        #expect(url?.host() == "scanspace.app")
    }

    @Test("everything else is rejected", arguments: [
        "", "   ", "http://scanspace.app/privacy", "ftp://x.y", "scanspace.app/privacy", "https://", "https:",
        "not a url", "https://user:pw@scanspace.app/", "javascript:alert(1)",
        "https://example.com/scanspace/privacy", "https://www.example.org/",
        "https://yourname.example/scanspace/privacy",
    ])
    func rejected(text: String) {
        #expect(AppLinks.httpsURL(from: text) == nil)
    }

    @Test("parsePrivacyPolicyURL reads a string and ignores other values")
    func parse() {
        #expect(AppLinks.parsePrivacyPolicyURL("https://scanspace.app/privacy") != nil)
        #expect(AppLinks.parsePrivacyPolicyURL(nil) == nil)
        #expect(AppLinks.parsePrivacyPolicyURL(42) == nil)
    }

    @Test("the privacy notes are not empty")
    func notes() {
        #expect(!PrivacyNotes.summary.isEmpty)
        #expect(!PrivacyNotes.measurementsAreApproximate.isEmpty)
    }
}
