import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("LayoutAssistantViewModel", .timeLimit(.minutes(1)))
struct LayoutAssistantViewModelTests {
    typealias Support = AssistantVMTestSupport

    let env = AssistantVMEnvironment()
    var sofa: FurnitureItem { env.sofa }
    var table: FurnitureItem { env.table }

    func storedPlan() -> FurnitureLayout {
        FurnitureLayout(name: "Plan", placements: [Support.placement(1, item: sofa, x: 1, z: 1)])
    }

    func proposalPlacements() -> [FurniturePlacement] {
        [Support.placement(20, item: table, x: 5, z: 1), Support.placement(21, item: sofa, x: 2, z: 2)]
    }

    /// A loaded editor (with `layouts` stored) and an assistant on top of it.
    func makeAssistant(
        layouts: [FurnitureLayout] = [],
        locale: Locale = LayoutUITestSupport.posix
    ) async -> (LayoutAssistantViewModel, LayoutEditorViewModel) {
        let editor = await env.loadedEditor(layouts: layouts)
        return (env.makeAssistant(editor: editor, locale: locale), editor)
    }

    /// Sends `text` and waits for the answer.
    func send(_ text: String, to vm: LayoutAssistantViewModel) async {
        vm.draftText = text
        vm.send()
        await vm.waitUntilIdle()
    }

    /// A view model showing a valid preview of `proposalPlacements()`.
    func previewing(layouts: [FurnitureLayout] = []) async -> (LayoutAssistantViewModel, LayoutEditorViewModel) {
        let (vm, editor) = await makeAssistant(layouts: layouts)
        env.service.enqueue(Support.outcome(proposalPlacements()))
        await send("Arrange it", to: vm)
        return (vm, editor)
    }

    // MARK: Sending

    @Test func sendShowsTheRequestAndTheProposal() async {
        let (vm, _) = await makeAssistant()
        env.service.enqueue(Support.outcome(proposalPlacements(), summary: "Sofa by the window."))
        vm.draftText = "  A cosy living room  "
        #expect(vm.canSend)

        vm.send()
        #expect(vm.draftText.isEmpty)
        #expect(vm.isWorking)
        #expect(!vm.canSend)
        await vm.waitUntilIdle()

        #expect(vm.phase == .idle)
        #expect(vm.messages.map(\.kind) == [.request, .proposal])
        #expect(vm.messages.map(\.role) == [.user, .assistant])
        #expect(vm.messages.first?.text == "A cosy living room")
        #expect(vm.messages.last?.text == "Sofa by the window.")
        #expect(vm.preview?.resolved.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(vm.preview?.resolved.first?.item == table)
        #expect(vm.preview?.isValid == true)
    }

    @Test func emptySummaryGetsADefaultSentence() async {
        let (vm, _) = await makeAssistant()
        env.service.enqueue(Support.outcome(proposalPlacements(), summary: ""))

        await send("Arrange it", to: vm)

        #expect(vm.messages.last?.kind == .proposal)
        #expect(vm.messages.last?.text.isEmpty == false)
    }

    @Test func progressIsShownWhileWorking() async {
        let (vm, _) = await makeAssistant()
        env.service.update {
            $0.isGated = true
            $0.progressSteps = [.waitingForModel(round: 1, maxRounds: 4), .validating(round: 1)]
        }
        env.service.enqueue(Support.outcome(proposalPlacements()))

        vm.draftText = "Arrange it"
        vm.send()
        #expect(vm.phase == .working(.preparing))
        await env.service.waitForArrivals()

        #expect(vm.phase == .working(.validating(round: 1)))
        #expect(vm.phase.progress?.statusText == "Checking the layout…")
        env.service.release()
        await vm.waitUntilIdle()
        #expect(vm.phase == .idle)
        #expect(vm.preview != nil)
    }

    @Test func requestCarriesPlanCatalogBaseSettingsAndRecap() async throws {
        var validator = LayoutValidatorSettings.default
        validator.minClearanceMeters = 0.9
        env.settingsStore.save(AppSettings(layoutValidator: validator))
        let (vm, editor) = await makeAssistant(layouts: [storedPlan()])
        env.service.enqueue(Support.outcome(proposalPlacements(), summary: "First."))
        env.service.enqueue(Support.outcome([Support.placement(30, item: table, x: 2, z: 1)], summary: "Second."))

        await send("Arrange it", to: vm)
        await send("Move the table", to: vm)

        let requests = env.service.snapshot.proposalRequests
        try #require(requests.count == 2)
        #expect(requests[0].plan == editor.plan)
        #expect(requests[0].catalog == editor.catalog)
        #expect(requests[0].baseLayout == storedPlan())
        #expect(requests[0].userRequest == "Arrange it")
        #expect(requests[0].settings.minClearanceMeters == 0.9)
        #expect(requests[0].conversation.isEmpty)
        #expect(requests[1].baseLayout?.placements == proposalPlacements())
        #expect(requests[1].baseLayout?.name == "Plan")
        #expect(requests[1].conversation == [
            LayoutAssistantTurn(role: .user, text: "Arrange it"),
            LayoutAssistantTurn(role: .assistant, text: "First."),
        ])
        #expect(vm.preview?.proposal.summary == "Second.")
    }

    @Test func missingAPIKeyFailurePointsToSettings() async {
        let (vm, _) = await makeAssistant()
        env.service.enqueueProposalError(ClaudeError.missingAPIKey)

        await send("Arrange it", to: vm)

        #expect(vm.messages.last?.kind == .failure(pointsToSettings: true))
        #expect(vm.messages.last?.text == ClaudeError.missingAPIKey.errorDescription)
        #expect(vm.phase == .idle)
        #expect(vm.preview == nil)
    }

    @Test func failureKeepsTheEarlierPreview() async {
        let (vm, _) = await previewing()
        env.service.enqueueProposalError(ClaudeError.overloaded)

        await send("Change it", to: vm)

        #expect(vm.messages.last?.kind == .failure(pointsToSettings: false))
        #expect(vm.preview?.proposal.placements == proposalPlacements())
    }

    @Test func cancelStopsTheRequest() async {
        let (vm, _) = await makeAssistant()
        env.service.update { $0.isGated = true }
        env.service.enqueue(Support.outcome(proposalPlacements()))

        vm.draftText = "Arrange it"
        vm.send()
        await env.service.waitForArrivals()
        vm.cancel()

        #expect(vm.phase == .idle)
        await vm.waitUntilIdle()
        #expect(env.service.snapshot.observedCancellations == 1)
        #expect(vm.preview == nil)
        #expect(Support.notices(vm) == ["Cancelled."])
        #expect(vm.messages.allSatisfy { $0.kind != .failure(pointsToSettings: false) })
        env.service.release()
    }

    @Test func staleResultAfterCancelIsIgnored() async {
        let (vm, _) = await makeAssistant()
        env.service.update {
            $0.isGated = true
            $0.ignoresCancellation = true
        }
        env.service.enqueue(Support.outcome(proposalPlacements(), summary: "Old."))
        env.service.enqueue(Support.outcome([Support.placement(30, item: table, x: 2, z: 1)], summary: "New."))

        vm.draftText = "First"
        vm.send()
        await env.service.waitForArrivals(1)
        vm.cancel()
        vm.draftText = "Second"
        #expect(vm.canSend)
        vm.send()
        await env.service.waitForArrivals(2)
        env.service.release()
        await vm.waitUntilIdle()

        // The fake hands out results in call order: the cancelled call got "Old.", which
        // must never be shown; the newer call got "New.".
        let proposals = vm.messages.filter { $0.kind == .proposal }.map(\.text)
        #expect(proposals == ["New."])
        #expect(vm.phase == .idle)
        #expect(vm.preview?.proposal.summary == "New.")
        #expect(vm.preview?.proposal.placements.map(\.id) == [RoomTestIDs.id(30)])
        #expect(Support.notices(vm) == [LayoutAssistantViewModel.cancelledText])
    }

    @Test func cancelWhenIdleDoesNothing() async {
        let (vm, _) = await makeAssistant()

        vm.cancel()

        #expect(vm.messages.isEmpty)
        #expect(vm.phase == .idle)
    }

    @Test func cancellationFromTheServiceIsANoticeNotAFailure() async {
        let (vm, _) = await makeAssistant()
        env.service.enqueueProposalError(CancellationError())

        await send("Arrange it", to: vm)

        #expect(vm.messages.map(\.kind) == [.request, .notice])
        #expect(vm.messages.last?.text == LayoutAssistantViewModel.cancelledText)
        #expect(vm.phase == .idle)
        #expect(vm.preview == nil)
    }

    @Test func cannotSendWhileWorkingOrWithBadText() async {
        let (vm, _) = await makeAssistant()

        vm.draftText = "   \n "
        #expect(!vm.canSend)
        #expect(vm.requestProblem == nil)
        vm.send()
        #expect(vm.messages.isEmpty)

        vm.draftText = String(repeating: "a", count: LayoutAssistantLimits.maxRequestLength + 1)
        #expect(!vm.canSend)
        #expect(vm.requestProblem == LayoutAssistantError.requestTooLong(
            maxLength: LayoutAssistantLimits.maxRequestLength
        ).errorDescription)

        env.service.update { $0.isGated = true }
        env.service.enqueue(Support.outcome(proposalPlacements()))
        vm.draftText = "Arrange it"
        vm.send()
        vm.draftText = "Again"
        #expect(!vm.canSend)
        vm.send()
        await env.service.waitForArrivals()
        env.service.release()
        await vm.waitUntilIdle()
        #expect(env.service.snapshot.proposalRequests.count == 1)
    }

    @Test func cannotSendBeforeTheEditorLoaded() {
        let vm = env.makeAssistant(editor: env.makeEditor())
        vm.draftText = "Arrange it"
        #expect(!vm.canSend)
    }

    @Test func outcomeWithViolationsAddsANotice() async {
        let (vm, _) = await makeAssistant()
        let placements = proposalPlacements()
        env.service.enqueue(Support.outcome(placements, violatingIDs: [RoomTestIDs.id(20)]))

        await send("Arrange it", to: vm)

        #expect(vm.preview?.isValid == false)
        #expect(vm.preview?.violatingPlacementIDs == [RoomTestIDs.id(20)])
        #expect(vm.messages.map(\.kind) == [.request, .proposal, .notice])
        #expect(Support.notices(vm).first?.contains("1 problem") == true)
    }

    @Test func interruptedOutcomeExplainsWhy() async {
        let (vm, _) = await makeAssistant()
        let outcome = Support.outcome(
            proposalPlacements(),
            violatingIDs: [RoomTestIDs.id(20), RoomTestIDs.id(21)],
            termination: .interrupted(.overloaded)
        )
        env.service.enqueue(outcome)

        await send("Arrange it", to: vm)

        let notice = Support.notices(vm).first ?? ""
        #expect(notice.contains("2 problems"))
        #expect(notice.contains(ClaudeError.overloaded.errorDescription ?? "-"))
        #expect(vm.preview != nil)
    }

    @Test func truncatedCatalogAddsANotice() async {
        let (vm, _) = await makeAssistant()
        env.service.enqueue(Support.outcome(proposalPlacements(), isCatalogTruncated: true))

        await send("Arrange it", to: vm)

        #expect(vm.preview?.isValid == true)
        #expect(Support.notices(vm) == [
            "Claude only saw the first \(LayoutAssistantLimits.maxCatalogItems) catalog items.",
        ])
    }

    @Test func noticeCombinesProblemsInterruptionAndTruncation() async {
        let (vm, _) = await makeAssistant()
        let outcome = Support.outcome(
            proposalPlacements(),
            violatingIDs: [RoomTestIDs.id(20)],
            termination: .interrupted(.overloaded),
            isCatalogTruncated: true
        )
        env.service.enqueue(outcome)

        await send("Arrange it", to: vm)

        let notices = Support.notices(vm)
        let notice = notices.first ?? ""
        #expect(notices.count == 1)
        #expect(notice.hasPrefix("1 problem remains."))
        #expect(notice.contains("Claude stopped before fixing everything: "))
        #expect(notice.contains(ClaudeError.overloaded.errorDescription ?? "-"))
        #expect(notice.hasSuffix("Claude only saw the first \(LayoutAssistantLimits.maxCatalogItems) catalog items."))
    }

    @Test func messagesAreCapped() async {
        let (vm, _) = await makeAssistant()
        let exchanges = LayoutAssistantViewModel.maxMessages / 2 + 5
        for index in 0..<exchanges {
            env.service.enqueueProposalError(ClaudeError.overloaded)
            await send("Request \(index)", to: vm)
        }
        let newest = "Request \(exchanges - 1)"

        #expect(vm.messages.count == LayoutAssistantViewModel.maxMessages)
        // The five oldest exchanges (request + failure) were dropped, the newest are kept.
        #expect(vm.messages.first?.kind == .request)
        #expect(vm.messages.first?.text == "Request 5")
        #expect(vm.messages.contains { $0.text == newest })
    }

    // MARK: Requests without an answer

    @Test func aFailedRequestGivesItsTextBackAndStaysOutOfTheRecap() async throws {
        let (vm, _) = await makeAssistant()
        env.service.enqueueProposalError(ClaudeError.network(code: -1009))
        env.service.enqueue(Support.outcome(proposalPlacements(), summary: "First."))
        env.service.enqueue(Support.outcome(proposalPlacements(), summary: "Second."))

        await send("A long description", to: vm)
        #expect(vm.draftText == "A long description")

        vm.send()
        await vm.waitUntilIdle()
        #expect(vm.draftText.isEmpty)
        await send("Move the table", to: vm)

        let requests = env.service.snapshot.proposalRequests
        try #require(requests.count == 3)
        #expect(requests[1].userRequest == "A long description")
        #expect(requests[1].conversation.isEmpty)
        #expect(requests[2].conversation == [
            LayoutAssistantTurn(role: .user, text: "A long description"),
            LayoutAssistantTurn(role: .assistant, text: "First."),
        ])
    }

    @Test func aCancelledRequestGivesItsTextBack() async {
        let (vm, _) = await makeAssistant()
        env.service.update { $0.isGated = true }
        env.service.enqueue(Support.outcome(proposalPlacements()))
        vm.draftText = "Arrange it"
        vm.send()
        await env.service.waitForArrivals()

        vm.cancel()
        env.service.release()
        await vm.waitUntilIdle()

        #expect(vm.draftText == "Arrange it")
        #expect(vm.recap().isEmpty)
    }

    @Test func aFailureKeepsTextTypedMeanwhile() async {
        let (vm, _) = await makeAssistant()
        env.service.update { $0.isGated = true }
        env.service.enqueueProposalError(ClaudeError.network(code: -1009))
        vm.draftText = "Arrange it"
        vm.send()
        await env.service.waitForArrivals()
        vm.draftText = "Something else"

        env.service.release()
        await vm.waitUntilIdle()

        #expect(vm.draftText == "Something else")
    }

    @Test func aRejectedProposalIsMarkedInTheRecap() async throws {
        let (vm, _) = await previewing()
        vm.reject()
        env.service.enqueue(Support.outcome(proposalPlacements()))

        await send("Try again", to: vm)

        let requests = env.service.snapshot.proposalRequests
        try #require(requests.count == 2)
        let proposal = try #require(requests[1].conversation.last)
        #expect(proposal.role == .assistant)
        #expect(proposal.text.hasPrefix("(The user rejected this proposal.) "))
    }

    // MARK: Announcements

    @Test func aProposalWithANoticeIsAnnouncedWithIt() {
        let request = LayoutAssistantMessage(role: .user, kind: .request, text: "Arrange it")
        let proposal = LayoutAssistantMessage(role: .assistant, kind: .proposal, text: "Sofa by the window.")
        let notice = LayoutAssistantMessage(role: .assistant, kind: .notice, text: "1 problem remains.")

        let announcement = LayoutAssistantMessage.announcement(for: [request, proposal, notice], after: request.id)

        #expect(announcement == "Proposal ready. Choose Review proposal. 1 problem remains.")
    }

    @Test func requestsNoticesAndKnownMessagesAreNotAnnounced() {
        let proposal = LayoutAssistantMessage(role: .assistant, kind: .proposal, text: "Sofa.")
        let notice = LayoutAssistantMessage(role: .assistant, kind: .notice, text: "Cancelled.")
        let request = LayoutAssistantMessage(role: .user, kind: .request, text: "Again")

        #expect(LayoutAssistantMessage.announcement(for: [request], after: nil) == nil)
        #expect(LayoutAssistantMessage.announcement(for: [proposal, notice], after: proposal.id) == nil)
        #expect(LayoutAssistantMessage.announcement(for: [proposal], after: proposal.id) == nil)
        #expect(LayoutAssistantMessage.announcement(for: [], after: nil) == nil)
    }

    // MARK: Decisions

    @Test func acceptOnAnEmptyRoomAppliesWithoutConfirmation() async {
        let (vm, editor) = await previewing()

        await vm.accept()

        #expect(vm.confirmation == nil)
        #expect(vm.preview == nil)
        #expect(!vm.isApplying)
        #expect(env.storedLayout(LayoutLimits.defaultLayoutName)?.placements.map(\.id)
            == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(editor.layout?.name == LayoutLimits.defaultLayoutName)
        #expect(vm.messages.last?.kind == .notice)
        #expect(vm.messages.last?.text == LayoutEditorViewModel.appliedStatus(LayoutLimits.defaultLayoutName))
    }

    @Test func acceptOnAnEmptyStoredLayoutAppliesWithoutConfirmation() async {
        let (vm, editor) = await previewing(layouts: [FurnitureLayout(name: "Empty")])

        await vm.accept()

        #expect(vm.confirmation == nil)
        #expect(vm.preview == nil)
        #expect(env.storedLayout("Empty")?.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(editor.layout?.name == "Empty")
        #expect(vm.messages.last?.text == LayoutEditorViewModel.appliedStatus("Empty"))
    }

    @Test func acceptOnAFilledLayoutAsksFirstAndWritesNothing() async {
        let (vm, editor) = await previewing(layouts: [storedPlan()])

        await vm.accept()

        #expect(vm.confirmation == .replaceLayout(name: "Plan", placementCount: 1))
        #expect(env.saveCount == 0)
        #expect(vm.preview != nil)

        await vm.confirm()

        #expect(vm.confirmation == nil)
        #expect(vm.preview == nil)
        #expect(env.storedLayout("Plan")?.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(editor.layout?.placements.count == 2)
        #expect(vm.messages.last?.kind == .notice)
        #expect(vm.messages.last?.text == LayoutEditorViewModel.appliedStatus("Plan"))
    }

    @Test func cancelConfirmationLeavesTheStoreUntouched() async {
        let (vm, editor) = await previewing(layouts: [storedPlan()])
        await vm.accept()

        vm.cancelConfirmation()
        await editor.waitForPendingWrites()

        #expect(vm.confirmation == nil)
        #expect(vm.preview != nil)
        #expect(env.saveCount == 0)
        #expect(env.storedLayout("Plan") == storedPlan())
        await vm.confirm()
        #expect(env.saveCount == 0)
    }

    @Test func acceptWithOnlyADraftAsksToDiscardIt() async {
        let (vm, editor) = await previewing()
        editor.loadDraft([Support.placement(30, item: table, x: 2, z: 1)])

        await vm.accept()

        #expect(vm.confirmation == .discardUnsavedChanges(name: LayoutLimits.defaultLayoutName))
        await vm.confirm()
        #expect(!editor.hasUnsavedDraft)
        #expect(env.storedLayout(LayoutLimits.defaultLayoutName)?.placements.count == 2)
    }

    @Test func failedAcceptKeepsThePreviewAndShowsTheError() async {
        let (vm, _) = await previewing()
        env.layoutStore.update { $0.saveError = .writeFailed("Disk full.") }

        await vm.accept()

        #expect(vm.preview != nil)
        #expect(vm.messages.last?.kind == .failure(pointsToSettings: false))
        #expect(vm.messages.last?.text == LayoutError.writeFailed("Disk full.").errorDescription)
    }

    @Test func acceptAsNewKeepsTheOldLayoutFile() async {
        let (vm, editor) = await previewing(layouts: [storedPlan()])
        #expect(vm.suggestedNewLayoutName == LayoutLimits.defaultLayoutName)

        #expect(await vm.acceptAsNewLayout(named: "Idea"))

        #expect(env.storedLayout("Plan") == storedPlan())
        #expect(env.storedLayout("Idea")?.placements.count == 2)
        #expect(editor.layout?.name == "Idea")
        #expect(vm.preview == nil)
        #expect(vm.messages.last?.kind == .notice)
        #expect(vm.messages.last?.text == LayoutEditorViewModel.savedAsNewStatus("Idea"))
    }

    @Test func failedAcceptAsNewKeepsThePreviewAndShowsTheError() async {
        let (vm, editor) = await previewing(layouts: [storedPlan()])
        env.layoutStore.update { $0.saveError = .writeFailed("Disk full.") }

        #expect(!(await vm.acceptAsNewLayout(named: "Idea")))

        #expect(vm.preview != nil)
        #expect(!vm.isApplying)
        #expect(vm.messages.last?.kind == .failure(pointsToSettings: false))
        #expect(vm.messages.last?.text == LayoutError.writeFailed("Disk full.").errorDescription)
        #expect(editor.layout == storedPlan())
        #expect(env.storedLayout("Idea") == nil)
    }

    @Test func decisionsWaitWhileARequestIsRunning() async {
        let (vm, editor) = await previewing(layouts: [storedPlan()])
        env.service.update { $0.isGated = true }
        env.service.enqueue(Support.outcome(proposalPlacements(), summary: "Later."))
        vm.draftText = "Change it"
        vm.send()
        // The first arrival was the request that made the preview.
        await env.service.waitForArrivals(2)
        let messageCount = vm.messages.count

        await vm.accept()
        vm.reject()
        await vm.tweakManually()
        #expect(!(await vm.acceptAsNewLayout(named: "Idea")))

        #expect(vm.isWorking)
        #expect(vm.confirmation == nil)
        #expect(vm.preview != nil)
        #expect(vm.messages.count == messageCount)
        #expect(!editor.hasUnsavedDraft)
        #expect(editor.layout == storedPlan())
        #expect(env.saveCount == 0)

        env.service.release()
        await vm.waitUntilIdle()
        #expect(vm.preview?.proposal.summary == "Later.")
    }

    @Test func rejectDropsThePreview() async {
        let (vm, _) = await previewing(layouts: [storedPlan()])

        vm.reject()

        #expect(vm.preview == nil)
        #expect(vm.messages.last?.kind == .notice)
        #expect(env.saveCount == 0)
    }

    @Test func tweakManuallyOpensADraftWithoutWriting() async {
        let (vm, editor) = await previewing(layouts: [storedPlan()])

        await vm.tweakManually()
        await editor.waitForPendingWrites()

        #expect(editor.hasUnsavedDraft)
        #expect(editor.layout?.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(vm.preview == nil)
        #expect(vm.messages.last?.kind == .notice)
        #expect(env.saveCount == 0)
    }

    @Test func tweakManuallyOverADraftAsksFirst() async {
        let (vm, editor) = await previewing(layouts: [storedPlan()])
        editor.loadDraft([Support.placement(30, item: table, x: 2, z: 1)])

        await vm.tweakManually()
        #expect(vm.confirmation == .discardUnsavedChanges(name: "Plan"))
        #expect(editor.layout?.placements.map(\.id) == [RoomTestIDs.id(30)])

        await vm.confirm()
        #expect(editor.layout?.placements.map(\.id) == [RoomTestIDs.id(20), RoomTestIDs.id(21)])
        #expect(editor.unsavedDraft?.savedLayout == storedPlan())
        #expect(env.saveCount == 0)
        #expect(vm.confirmation == nil)
        #expect(vm.preview == nil)
        #expect(vm.messages.last?.text == LayoutAssistantViewModel.draftOpenedText)
    }

    @Test func tweakManuallyThatCannotOpenADraftKeepsThePreview() async {
        let (vm, editor) = await previewing()
        // The editor refuses draft changes while a layout operation is running.
        editor.isManagingLayouts = true

        await vm.tweakManually()

        #expect(!editor.hasUnsavedDraft)
        #expect(vm.preview != nil)
        #expect(vm.messages.last?.kind == .failure(pointsToSettings: false))
        #expect(vm.messages.last?.text == LayoutAssistantViewModel.applyFailedText)
    }

    // MARK: Critique

    @Test func critiqueDetectsRussian() async throws {
        let (vm, editor) = await makeAssistant(layouts: [storedPlan()])
        env.service.enqueue(Support.critique("## Хорошо", language: .russian))
        #expect(vm.canCritique)

        vm.draftText = "Удобно ли стоит диван?"
        vm.critique()
        await vm.waitUntilIdle()

        let request = try #require(env.service.snapshot.critiqueRequests.first)
        #expect(request.language == .russian)
        #expect(request.focus == "Удобно ли стоит диван?")
        #expect(request.layout == editor.layout)
        #expect(vm.messages.map(\.kind) == [.request, .critique])
        #expect(vm.messages.last?.text == "## Хорошо")
        #expect(vm.draftText.isEmpty)
    }

    @Test func critiqueFocusIsTrimmed() async throws {
        let (vm, _) = await makeAssistant(layouts: [storedPlan()])
        env.service.enqueue(Support.critique("Fine."))

        vm.draftText = "  Is the sofa ok?\n"
        vm.critique()
        await vm.waitUntilIdle()

        let request = try #require(env.service.snapshot.critiqueRequests.first)
        #expect(request.focus == "Is the sofa ok?")
        #expect(vm.messages.first?.text == "Is the sofa ok?")
    }

    @Test func cancelStopsACritique() async {
        let (vm, _) = await makeAssistant(layouts: [storedPlan()])
        env.service.update { $0.isGated = true }
        env.service.enqueue(Support.critique("Fine."))

        vm.critique()
        await env.service.waitForArrivals()
        vm.cancel()

        #expect(vm.phase == .idle)
        await vm.waitUntilIdle()
        #expect(env.service.snapshot.observedCancellations == 1)
        #expect(vm.messages.map(\.kind) == [.request, .notice])
        #expect(Support.notices(vm) == [LayoutAssistantViewModel.cancelledText])
        env.service.release()
    }

    @Test func critiqueDetectsEnglish() async throws {
        let (vm, _) = await makeAssistant(layouts: [storedPlan()])
        env.service.enqueue(Support.critique("Fine."))

        vm.draftText = "Is the sofa ok?"
        vm.critique()
        await vm.waitUntilIdle()

        let request = try #require(env.service.snapshot.critiqueRequests.first)
        #expect(request.language == .english)
    }

    @Test func critiqueWithoutTextFollowsTheLocale() async throws {
        let (vm, _) = await makeAssistant(layouts: [storedPlan()], locale: Locale(identifier: "ru_RU"))
        env.service.enqueue(Support.critique("Хорошо", language: .russian))

        vm.critique()
        await vm.waitUntilIdle()

        let request = try #require(env.service.snapshot.critiqueRequests.first)
        #expect(request.language == .russian)
        #expect(request.focus == nil)
        #expect(vm.messages.first?.kind == .request)
    }

    @Test func critiqueOfAPreviewUsesTheProposal() async throws {
        let (vm, _) = await previewing(layouts: [storedPlan()])
        env.service.enqueue(Support.critique("Fine."))

        vm.critique()
        await vm.waitUntilIdle()

        let request = try #require(env.service.snapshot.critiqueRequests.first)
        #expect(request.layout.placements == proposalPlacements())
        #expect(request.language == .english)
    }

    @Test func critiqueNeedsSomethingPlaced() async {
        let (vm, _) = await makeAssistant()
        #expect(!vm.canCritique)
        vm.critique()
        #expect(env.service.snapshot.critiqueRequests.isEmpty)
        #expect(vm.messages.isEmpty)
    }

    @Test func critiqueFailureIsShown() async {
        let (vm, _) = await makeAssistant(layouts: [storedPlan()])
        env.service.enqueueCritiqueError(ClaudeError.authentication)

        vm.critique()
        await vm.waitUntilIdle()

        #expect(vm.messages.last?.kind == .failure(pointsToSettings: true))
        #expect(vm.phase == .idle)
    }
}
