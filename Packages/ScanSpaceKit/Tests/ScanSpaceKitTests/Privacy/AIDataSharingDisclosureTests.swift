import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("AIDataSharingDisclosure")
struct AIDataSharingDisclosureTests {
    private typealias Disclosure = AIDataSharingDisclosure

    private func joined(_ section: Disclosure.Section) -> String {
        section.items.joined(separator: " ").lowercased()
    }

    @Test("the introduction and the direct-connection note name the provider")
    func namesProvider() {
        let inIntroduction = Disclosure.introduction.contains(Disclosure.providerName)
        let inConnection = Disclosure.directConnection.contains(Disclosure.providerName)

        #expect(Disclosure.providerName == "Anthropic")
        #expect(inIntroduction)
        #expect(inConnection)
    }

    @Test("there are two sections")
    func sectionCount() {
        #expect(Disclosure.sections.count == 2)
    }

    @Test("the assistant section lists everything the assistant sends", arguments: [
        "floor plan", "walls", "doors", "windows", "furniture", "layout", "request",
    ])
    func assistantItems(term: String) {
        let text = joined(Disclosure.assistantSection)
        let found = text.contains(term)

        #expect(found)
    }

    @Test("the import section mentions link and article number", arguments: ["link", "article number"])
    func importItems(term: String) {
        let text = joined(Disclosure.productImportSection)
        let found = text.contains(term)

        #expect(found)
    }

    @Test("neverSent mentions photos, camera and 3D scans", arguments: ["photos", "camera", "3d scans"])
    func neverSent(term: String) {
        let found = Disclosure.neverSent.lowercased().contains(term)

        #expect(found)
    }

    @Test("button titles are fixed")
    func titles() {
        #expect(Disclosure.allowTitle == "Allow")
        #expect(Disclosure.declineTitle == "Not now")
    }

    @Test("the four situations have distinct status texts and the granted one shows the date")
    func statusTexts() {
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let outdated = AIDataSharingConsent.granted(version: AIDataSharingConsent.currentTextVersion + 1, date: date)
        let notAsked = Disclosure.statusText(for: .notAsked)
        let declined = Disclosure.statusText(for: .declined)
        let granted = Disclosure.statusText(for: .grant(at: date), formattedDate: "16 Dec 2026")
        let old = Disclosure.statusText(for: outdated, formattedDate: "16 Dec 2026")

        #expect(Set([notAsked, declined, granted, old]).count == 4)
        let showsDate = granted.contains("16 Dec 2026")
        #expect(showsDate)
        let outdatedShowsDate = old.contains("16 Dec 2026")
        #expect(!outdatedShowsDate)
    }

    @Test("a granted status without a date is still readable")
    func grantedWithoutDate() {
        let text = Disclosure.statusText(for: .grant(at: Date(timeIntervalSinceReferenceDate: 800_000_000)))

        #expect(!text.isEmpty)
    }
}
