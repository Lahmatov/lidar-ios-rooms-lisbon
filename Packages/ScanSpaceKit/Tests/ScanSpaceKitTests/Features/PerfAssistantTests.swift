import Foundation
import Testing
@testable import ScanSpaceKit

/// Phase 7: one `.aiRoundTrip` per HTTP request (retries included) and one `.aiProposal`
/// per assistant run, with nothing but the span name, duration and an optional count;
/// chat messages parse their markdown once; proposal previews build their 3D boxes and
/// price total once.
@MainActor
@Suite("Assistant measurements and stored chat values")
struct PerfAssistantTests {
    typealias Support = AssistantVMTestSupport

    let env = AssistantVMEnvironment()
    let monitor = PerformanceMonitor()

    // MARK: ClaudeClient

    func makeClient(_ steps: [ClaudeFakeTransport.Step]) -> (ClaudeClient, ClaudeFakeTransport) {
        let transport = ClaudeFakeTransport(steps)
        let client = ClaudeClient(
            secrets: InMemorySecretStore(values: [.claudeAPIKey: ClaudeFixtures.apiKey]),
            settingsStore: InMemorySettingsStore(
                aiDataSharingConsent: .grant(at: Date(timeIntervalSinceReferenceDate: 800_000_000))
            ),
            transport: transport,
            logger: ClaudeLogCapture().logger,
            sleep: { _ in },
            jitter: { 0 },
            performance: monitor
        )
        return (client, transport)
    }

    @Test func everyHTTPRequestIsOneRoundTrip() async throws {
        let serverError = ClaudeFixtures.errorBody(type: "api_error", message: "Internal server error")
        let (client, transport) = makeClient([
            .response(status: 500, body: serverError),
            .ok(ClaudeFixtures.toolUseSuccess),
        ])

        _ = try await client.createMessage(ClaudeTestSupport.toolRequest())

        #expect(transport.requestCount == 2)
        #expect(PerfVMSupport.spanCount(.aiRoundTrip, in: monitor) == 2)
    }

    @Test func failedRequestsAreMeasuredToo() async {
        let (client, transport) = makeClient([.failure(URLError(.notConnectedToInternet))])

        await #expect(throws: (any Error).self) {
            _ = try await client.createMessage(ClaudeTestSupport.toolRequest())
        }

        #expect(transport.requestCount >= 1)
        #expect(PerfVMSupport.spanCount(.aiRoundTrip, in: monitor) == transport.requestCount)
    }

    @Test func roundTripSamplesHoldNoRequestData() async throws {
        let (client, _) = makeClient([.ok(ClaudeFixtures.toolUseSuccess)])

        _ = try await client.createMessage(ClaudeTestSupport.toolRequest())

        let samples = monitor.snapshot().recent
        #expect(samples.map(\.name) == [.aiRoundTrip])
        #expect(samples.allSatisfy { $0.count == nil })
        #expect(!String(describing: monitor.snapshot()).contains(ClaudeFixtures.apiKey))
    }

    // MARK: LayoutAssistantViewModel

    func makeAssistant() async -> LayoutAssistantViewModel {
        let editor = await env.loadedEditor()
        return LayoutAssistantViewModel(
            editor: editor,
            assistant: env.service,
            settingsStore: env.settingsStore,
            locale: LayoutUITestSupport.posix,
            performance: monitor
        )
    }

    func proposalPlacements() -> [FurniturePlacement] {
        [Support.placement(20, item: env.table, x: 5, z: 1), Support.placement(21, item: env.sofa, x: 2, z: 2)]
    }

    @Test func everyAssistantRunIsOneProposalSpan() async {
        let vm = await makeAssistant()
        env.service.enqueue(Support.outcome(proposalPlacements()))
        env.service.enqueue(LayoutCritique(text: "Looks good.", report: .valid, language: .english))

        vm.draftText = "Arrange it"
        vm.send()
        await vm.waitUntilIdle()
        vm.critique()
        await vm.waitUntilIdle()

        #expect(PerfVMSupport.spanCount(.aiProposal, in: monitor) == 2)
    }

    @Test func aCancelledRunIsNotMeasured() async {
        let vm = await makeAssistant()
        env.service.update { $0.isGated = true }
        env.service.enqueue(Support.outcome(proposalPlacements()))
        vm.draftText = "Arrange it"
        vm.send()
        await env.service.waitForArrivals(1)

        vm.cancel()
        env.service.release()
        await vm.waitUntilIdle()

        #expect(PerfVMSupport.spanCount(.aiProposal, in: monitor) == 0)
    }

    @Test func messagesKeepTheirIdentity() async {
        let vm = await makeAssistant()
        env.service.enqueue(Support.outcome(proposalPlacements()))
        vm.draftText = "Arrange it"
        vm.send()
        let firstID = vm.messages.first?.id
        await vm.waitUntilIdle()

        #expect(vm.messages.first?.id == firstID)
        #expect(vm.messages.count >= 2)
    }

    // MARK: Values

    @Test func messageStoresItsParsedBlocks() {
        let text = "# Verdict\n- **Sofa** too close\n\nOtherwise fine."
        let message = LayoutAssistantMessage(role: .assistant, kind: .critique, text: text)

        #expect(message.blocks == AssistantMarkdown.blocks(from: text))
        #expect(message.spokenText == AssistantMarkdown.blocks(from: text).map(\.plainText).joined(separator: ". "))
    }

    @Test func editedMessageTextIsParsedAgain() {
        var message = LayoutAssistantMessage(role: .assistant, kind: .critique, text: "Old")

        message.text = "**New**"

        #expect(message.blocks == AssistantMarkdown.blocks(from: "**New**"))
        #expect(message.spokenText == "New")
    }

    @Test func previewStoresItsDerivedValues() {
        let placements = proposalPlacements()
        let outcome = Support.outcome(placements, violatingIDs: [placements[0].id])
        let resolved = placements.map { placement in
            ResolvedPlacement(placement: placement, item: placement.itemID == env.sofa.id ? env.sofa : env.table)
        }

        let preview = LayoutAssistantPreview(outcome: outcome, resolved: resolved)

        #expect(preview.solids == LayoutSolidBuilder.solids(for: resolved))
        #expect(preview.priceSummary == LayoutPricing.summary(for: resolved))
        #expect(preview.violatingPlacementIDs == outcome.report.violatingPlacementIDs)
        #expect(preview.highlightedSolids.first { $0.id == placements[0].id }?.color == LayoutAssistantPreview.violationColor)
        #expect(preview.highlightedSolids.first { $0.id == placements[1].id }?.color != LayoutAssistantPreview.violationColor)
    }

    @Test func previewFollowsAChangedResolution() {
        let placements = proposalPlacements()
        var preview = LayoutAssistantPreview(outcome: Support.outcome(placements), resolved: [])
        #expect(preview.solids.isEmpty)

        preview.resolved = [ResolvedPlacement(placement: placements[1], item: env.sofa)]

        #expect(preview.solids.count == 1)
    }
}
