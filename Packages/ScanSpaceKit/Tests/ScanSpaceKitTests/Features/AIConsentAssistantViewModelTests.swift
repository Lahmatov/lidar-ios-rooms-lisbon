import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("LayoutAssistantViewModel AI consent")
struct AIConsentAssistantViewModelTests {
    typealias Support = AssistantVMTestSupport

    let env = AssistantVMEnvironment()

    func storedPlan() -> FurnitureLayout {
        FurnitureLayout(name: "Plan", placements: [Support.placement(1, item: env.sofa, x: 1, z: 1)])
    }

    func proposalPlacements() -> [FurniturePlacement] {
        [Support.placement(20, item: env.table, x: 5, z: 1)]
    }

    /// An assistant whose store holds `consent`.
    func makeAssistant(consent: AIDataSharingConsent) async -> LayoutAssistantViewModel {
        env.settingsStore.saveAIDataSharingConsent(consent)
        let editor = await env.loadedEditor(layouts: [storedPlan()])
        return env.makeAssistant(editor: editor)
    }

    // MARK: send()

    @Test func sendWithoutConsentOnlyRaisesTheFlag() async {
        let vm = await makeAssistant(consent: .notAsked)
        vm.draftText = "Arrange it"

        vm.send()

        let phase = vm.phase
        #expect(vm.isAwaitingAIConsent)
        #expect(phase == .idle)
        #expect(vm.messages.isEmpty)
        #expect(vm.draftText == "Arrange it")
        #expect(env.service.snapshot.proposalRequests.isEmpty)
    }

    @Test func allowStoresConsentAndSendsExactlyOneRequest() async {
        let vm = await makeAssistant(consent: .notAsked)
        env.service.enqueue(Support.outcome(proposalPlacements()))
        vm.draftText = "Arrange it"
        vm.send()

        vm.allowAIDataSharing()
        await vm.waitUntilIdle()

        let consent = env.settingsStore.loadAIDataSharingConsent()
        #expect(consent.isGranted)
        #expect(!vm.isAwaitingAIConsent)
        #expect(env.service.snapshot.proposalRequests.count == 1)
        #expect(vm.messages.first?.text == "Arrange it")
    }

    @Test func declineStoresDeclinedAndMakesNoCall() async {
        let vm = await makeAssistant(consent: .notAsked)
        vm.draftText = "Arrange it"
        vm.send()

        vm.declineAIDataSharing()
        await vm.waitUntilIdle()

        let consent = env.settingsStore.loadAIDataSharingConsent()
        #expect(consent == .declined)
        #expect(!vm.isAwaitingAIConsent)
        #expect(env.service.snapshot.proposalRequests.isEmpty)
        #expect(vm.messages.isEmpty)
    }

    @Test func sendAfterDeclineAsksAgain() async {
        let vm = await makeAssistant(consent: .notAsked)
        vm.draftText = "Arrange it"
        vm.send()
        vm.declineAIDataSharing()

        vm.send()

        #expect(vm.isAwaitingAIConsent)
        #expect(env.service.snapshot.proposalRequests.isEmpty)
    }

    @Test func allowAndDeclineWithoutAQuestionChangeNothing() async {
        let vm = await makeAssistant(consent: .notAsked)

        vm.allowAIDataSharing()
        vm.declineAIDataSharing()

        let consent = env.settingsStore.loadAIDataSharingConsent()
        #expect(consent == .notAsked)
        #expect(!vm.isAwaitingAIConsent)
    }

    @Test func aWithdrawnConsentBlocksTheNextSend() async {
        let vm = await makeAssistant(consent: .grant(at: Date(timeIntervalSinceReferenceDate: 800_000_000)))
        env.settingsStore.saveAIDataSharingConsent(.declined)
        vm.draftText = "Arrange it"

        vm.send()

        #expect(vm.isAwaitingAIConsent)
        #expect(env.service.snapshot.proposalRequests.isEmpty)
    }

    @Test(arguments: [AIDataSharingConsent.currentTextVersion + 1, 0])
    func anOutdatedGrantAsksAgain(version: Int) async {
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let vm = await makeAssistant(consent: .granted(version: version, date: date))
        vm.draftText = "Arrange it"

        vm.send()

        #expect(vm.isAwaitingAIConsent)
        #expect(env.service.snapshot.proposalRequests.isEmpty)
    }

    @Test func aGrantedConsentSendsWithoutAsking() async {
        let vm = await makeAssistant(consent: .grant(at: Date(timeIntervalSinceReferenceDate: 800_000_000)))
        env.service.enqueue(Support.outcome(proposalPlacements()))
        vm.draftText = "Arrange it"

        vm.send()
        await vm.waitUntilIdle()

        #expect(!vm.isAwaitingAIConsent)
        #expect(env.service.snapshot.proposalRequests.count == 1)
    }

    // MARK: critique()

    @Test func critiqueWithoutConsentOnlyRaisesTheFlag() async {
        let vm = await makeAssistant(consent: .notAsked)

        vm.critique()

        let phase = vm.phase
        #expect(vm.isAwaitingAIConsent)
        #expect(phase == .idle)
        #expect(vm.messages.isEmpty)
        #expect(env.service.snapshot.critiqueRequests.isEmpty)
    }

    @Test func allowCarriesOnWithTheCritique() async {
        let vm = await makeAssistant(consent: .notAsked)
        env.service.enqueue(Support.critique("Fine."))
        vm.critique()

        vm.allowAIDataSharing()
        await vm.waitUntilIdle()

        let consent = env.settingsStore.loadAIDataSharingConsent()
        #expect(consent.isGranted)
        #expect(env.service.snapshot.critiqueRequests.count == 1)
        #expect(env.service.snapshot.proposalRequests.isEmpty)
    }

    @Test func declineDropsTheCritique() async {
        let vm = await makeAssistant(consent: .notAsked)
        vm.critique()

        vm.declineAIDataSharing()
        await vm.waitUntilIdle()

        let consent = env.settingsStore.loadAIDataSharingConsent()
        #expect(consent == .declined)
        #expect(env.service.snapshot.critiqueRequests.isEmpty)
        #expect(vm.messages.isEmpty)
    }

    // MARK: Backstop

    @Test func aConsentRequiredErrorBecomesAChatFailure() async {
        let vm = await makeAssistant(consent: .grant(at: Date(timeIntervalSinceReferenceDate: 800_000_000)))
        env.service.enqueueProposalError(ClaudeError.consentRequired)
        vm.draftText = "Arrange it"

        vm.send()
        await vm.waitUntilIdle()

        let failure = vm.messages.last
        #expect(failure?.kind == .failure(pointsToSettings: false))
        #expect(!vm.isAwaitingAIConsent)
    }
}
