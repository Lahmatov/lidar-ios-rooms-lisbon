import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("IKEAImportViewModel AI consent")
struct AIConsentImportViewModelTests {
    static let validLink = "https://www.ikea.com/pt/pt/p/malm-bed-frame-high-s49175159/"
    static let draft = IKEAProductDraft(name: "Malm", category: .bed, widthCm: 160, depthCm: 209, heightCm: 38)

    let store = FurnitureFakeCatalogStore()
    let settings = InMemorySettingsStore()
    let importer = FurnitureFakeProductImporter()

    func makeViewModel() -> IKEAImportViewModel {
        importer.setResult(.success(Self.draft))
        let services = FurnitureTestSupport.services(catalogStore: store, productImporter: importer)
        let vm = IKEAImportViewModel(furniture: services, settingsStore: settings, locale: Locale(identifier: "en_US"))
        vm.linkText = Self.validLink
        return vm
    }

    @Test func fetchWithoutConsentOnlyRaisesTheFlag() async {
        let vm = makeViewModel()

        await vm.fetch()

        #expect(vm.isAwaitingAIConsent)
        #expect(vm.phase == .idle)
        #expect(importer.queries.isEmpty)
    }

    @Test func invalidInputNeverAsksForConsent() async {
        let vm = makeViewModel()
        vm.linkText = "not a link"

        await vm.fetch()

        #expect(!vm.isAwaitingAIConsent)
        #expect(vm.inputError != nil)
        #expect(importer.queries.isEmpty)
    }

    @Test func allowStoresConsentAndFetchesOnce() async {
        let vm = makeViewModel()
        await vm.fetch()

        vm.allowAIDataSharing()
        // The fetch that "Allow" started, awaited to its end: no polling.
        _ = await vm.consentFetchTask?.value

        let consent = settings.loadAIDataSharingConsent()
        #expect(vm.phase == .draft)
        #expect(consent.isGranted)
        #expect(!vm.isAwaitingAIConsent)
        #expect(importer.queries.count == 1)
    }

    @Test func cancelRightAfterAllowSendsNothing() async {
        let vm = makeViewModel()
        await vm.fetch()

        // The sheet goes away before the fetch that "Allow" started has begun.
        vm.allowAIDataSharing()
        let pending = vm.consentFetchTask
        vm.cancel()
        _ = await pending?.value

        let consent = settings.loadAIDataSharingConsent()
        #expect(pending != nil)
        #expect(vm.consentFetchTask == nil)
        #expect(importer.queries.isEmpty)
        #expect(vm.phase == .idle)
        #expect(consent.isGranted)
    }

    @Test func enterManuallyRightAfterAllowKeepsTheManualDraft() async {
        let vm = makeViewModel()
        await vm.fetch()

        vm.allowAIDataSharing()
        let pending = vm.consentFetchTask
        vm.enterManually()
        _ = await pending?.value

        #expect(vm.phase == .draft)
        #expect(importer.queries.isEmpty)
    }

    @Test func declineStoresDeclinedAndMakesNoCall() async {
        let vm = makeViewModel()
        await vm.fetch()

        vm.declineAIDataSharing()

        let consent = settings.loadAIDataSharingConsent()
        #expect(consent == .declined)
        #expect(!vm.isAwaitingAIConsent)
        #expect(vm.phase == .idle)
        #expect(importer.queries.isEmpty)
    }

    @Test func fetchAfterDeclineAsksAgain() async {
        let vm = makeViewModel()
        await vm.fetch()
        vm.declineAIDataSharing()

        await vm.fetch()

        #expect(vm.isAwaitingAIConsent)
        #expect(importer.queries.isEmpty)
    }

    @Test func allowAndDeclineWithoutAQuestionChangeNothing() {
        let vm = makeViewModel()

        vm.allowAIDataSharing()
        vm.declineAIDataSharing()

        let consent = settings.loadAIDataSharingConsent()
        #expect(consent == .notAsked)
        #expect(importer.queries.isEmpty)
    }

    @Test func aWithdrawnConsentBlocksTheNextFetch() async {
        let vm = makeViewModel()
        settings.saveAIDataSharingConsent(.grant(at: Date(timeIntervalSinceReferenceDate: 800_000_000)))
        settings.saveAIDataSharingConsent(.declined)

        await vm.fetch()

        #expect(vm.isAwaitingAIConsent)
        #expect(importer.queries.isEmpty)
    }

    @Test(arguments: [AIDataSharingConsent.currentTextVersion + 1, 0])
    func anOutdatedGrantAsksAgain(version: Int) async {
        let vm = makeViewModel()
        settings.saveAIDataSharingConsent(
            .granted(version: version, date: Date(timeIntervalSinceReferenceDate: 800_000_000))
        )

        await vm.fetch()

        #expect(vm.isAwaitingAIConsent)
        #expect(importer.queries.isEmpty)
    }

    @Test func cancelClearsTheFlagAndKeepsTheStoredAnswer() async {
        let vm = makeViewModel()
        await vm.fetch()

        vm.cancel()

        let consent = settings.loadAIDataSharingConsent()
        #expect(!vm.isAwaitingAIConsent)
        #expect(consent == .notAsked)
    }

    @Test func resetClearsTheFlag() async {
        let vm = makeViewModel()
        await vm.fetch()

        vm.reset()

        #expect(!vm.isAwaitingAIConsent)
    }

    @Test func enterManuallyNeedsNoConsent() {
        let vm = makeViewModel()

        vm.enterManually()

        #expect(vm.phase == .draft)
        #expect(!vm.isAwaitingAIConsent)
        #expect(importer.queries.isEmpty)
    }

    @Test func aConsentRequiredErrorIsAFailureWithoutASettingsHint() async {
        let vm = makeViewModel()
        settings.saveAIDataSharingConsent(.grant(at: Date(timeIntervalSinceReferenceDate: 800_000_000)))
        importer.setResult(.failure(ClaudeError.consentRequired))

        await vm.fetch()

        guard case .failed(let failure) = vm.phase else {
            Issue.record("Expected a failed phase")
            return
        }
        #expect(!failure.pointsToSettings)
        #expect(!vm.isAwaitingAIConsent)
    }

    @Test func failureHintReadsAsOptional() {
        let hint = IKEAImportViewModel.Failure(message: "x", pointsToSettings: true).hint ?? ""
        let lowered = hint.lowercased()
        #expect(lowered.contains("optional"))
        for word in ["locked", "premium", "unlock", "upgrade"] {
            #expect(!lowered.contains(word))
        }
    }
}
