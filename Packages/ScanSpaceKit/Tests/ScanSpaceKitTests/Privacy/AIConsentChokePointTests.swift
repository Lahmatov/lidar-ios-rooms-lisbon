import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("AI consent choke point")
struct AIConsentChokePointTests {
    private static let link = URL(string: ClaudeFixtures.productPage)

    private func assistant(_ harness: ClaudeTestSupport.Harness) -> ClaudeLayoutAssistant {
        ClaudeLayoutAssistant(
            client: harness.client, validator: AssistantServiceFakeValidator(), makeID: AssistantServiceIDSequence().makeID
        )
    }

    private func linkQuery() throws -> IKEAProductQuery {
        .link(try #require(Self.link))
    }

    // MARK: Without consent

    @Test("proposeLayout without consent sends nothing")
    func proposeBlocked() async {
        let harness = ClaudeTestSupport.harness([.ok(AssistantServiceTestSupport.proposal())], consent: .notAsked)
        let service = assistant(harness)

        await #expect(throws: ClaudeError.consentRequired) {
            try await service.proposeLayout(AssistantServiceTestSupport.request(), progress: { _ in })
        }
        #expect(harness.transport.requestCount == 0)
    }

    @Test("critiqueLayout without consent sends nothing")
    func critiqueBlocked() async {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess)], consent: .declined)
        let service = assistant(harness)

        await #expect(throws: ClaudeError.consentRequired) {
            try await service.critiqueLayout(AssistantServiceTestSupport.critiqueRequest(), progress: { _ in })
        }
        #expect(harness.transport.requestCount == 0)
    }

    @Test("import by link without consent sends nothing")
    func importLinkBlocked() async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess)], consent: .notAsked)
        let importer = ClaudeIKEAProductImporter(client: harness.client)
        let query = try linkQuery()

        await #expect(throws: ClaudeError.consentRequired) {
            try await importer.importProduct(query)
        }
        #expect(harness.transport.requestCount == 0)
    }

    @Test("import by article number without consent sends nothing")
    func importArticleBlocked() async {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess)], consent: .notAsked)
        let importer = ClaudeIKEAProductImporter(client: harness.client)

        await #expect(throws: ClaudeError.consentRequired) {
            try await importer.importProduct(.article(number: "69440591", name: nil))
        }
        #expect(harness.transport.requestCount == 0)
    }

    @Test("an outdated grant blocks the request too")
    func outdatedBlocked() async throws {
        let outdated = AIDataSharingConsent.granted(
            version: AIDataSharingConsent.currentTextVersion + 1, date: Date(timeIntervalSinceReferenceDate: 1)
        )
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess)], consent: outdated)

        await #expect(throws: ClaudeError.consentRequired) {
            try await harness.client.createMessage(ClaudeTestSupport.toolRequest())
        }
        #expect(harness.transport.requestCount == 0)
    }

    @Test("the gate comes before the Keychain: no key and no consent reports consentRequired")
    func gateBeforeKeychain() async {
        let harness = ClaudeTestSupport.harness([], apiKey: nil, consent: .notAsked)

        await #expect(throws: ClaudeError.consentRequired) {
            try await harness.client.createMessage(ClaudeTestSupport.toolRequest())
        }
        #expect(harness.transport.requestCount == 0)
    }

    @Test("a missing key with consent still reports missingAPIKey")
    func missingKeyWithConsent() async {
        let harness = ClaudeTestSupport.harness([], apiKey: nil)

        await #expect(throws: ClaudeError.missingAPIKey) {
            try await harness.client.createMessage(ClaudeTestSupport.toolRequest())
        }
    }

    // MARK: Granting and withdrawing

    @Test("after the consent is saved the same call reaches the transport once and succeeds")
    func grantedLater() async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess)], consent: .notAsked)
        let importer = ClaudeIKEAProductImporter(client: harness.client)
        let query = try linkQuery()
        harness.settings.saveAIDataSharingConsent(.grant(at: ClaudeTestSupport.grantedDate))

        _ = try await importer.importProduct(query)

        #expect(harness.transport.requestCount == 1)
    }

    @Test("a withdrawn consent stops the next call")
    func withdrawn() async throws {
        let harness = ClaudeTestSupport.harness([
            .ok(ClaudeFixtures.toolUseSuccess), .ok(ClaudeFixtures.toolUseSuccess),
        ])
        let importer = ClaudeIKEAProductImporter(client: harness.client)
        let query = try linkQuery()
        _ = try await importer.importProduct(query)
        harness.settings.saveAIDataSharingConsent(.declined)

        await #expect(throws: ClaudeError.consentRequired) {
            try await importer.importProduct(query)
        }
        #expect(harness.transport.requestCount == 1)
    }

    @Test("consent withdrawn during the backoff sleep stops the retry")
    func withdrawnDuringRetry() async {
        let transport = ClaudeFakeTransport([
            .response(status: 529, body: ClaudeFixtures.overloaded529),
            .ok(ClaudeFixtures.toolUseSuccess),
        ])
        let store = InMemorySettingsStore(aiDataSharingConsent: ClaudeTestSupport.grantedConsent)
        let client = ClaudeClient(
            secrets: InMemorySecretStore(values: [.claudeAPIKey: ClaudeFixtures.apiKey]),
            settingsStore: store,
            transport: transport,
            logger: .disabled,
            sleep: { _ in store.saveAIDataSharingConsent(.declined) },
            jitter: { 0 }
        )

        await #expect(throws: ClaudeError.consentRequired) {
            try await client.createMessage(ClaudeTestSupport.toolRequest())
        }
        #expect(transport.requestCount == 1)
    }
}
