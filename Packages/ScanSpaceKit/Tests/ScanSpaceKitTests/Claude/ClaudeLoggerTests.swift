import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("ClaudeLogger")
struct ClaudeLoggerTests {
    private func expectNoKey(in lines: [String], sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(!lines.isEmpty, "the path must log something", sourceLocation: sourceLocation)
        for line in lines {
            #expect(!line.contains(ClaudeFixtures.apiKey), "key leaked: \(line.prefix(80))", sourceLocation: sourceLocation)
            #expect(!line.contains("ClaudeFixtureKey"), sourceLocation: sourceLocation)
        }
    }

    @Test("success path: method, URL, status and request-id are logged; the key never is")
    func successPath() async throws {
        let harness = ClaudeTestSupport.harness([.ok(ClaudeFixtures.toolUseSuccess)])

        _ = try await harness.client.createMessage(ClaudeTestSupport.toolRequest())

        let lines = harness.logs.captured
        expectNoKey(in: lines)
        #expect(lines.contains { $0.contains("POST") && $0.contains("https://api.anthropic.com/v1/messages") })
        #expect(lines.contains { $0.contains("x-api-key: <redacted>") })
        #expect(lines.contains { $0.contains("anthropic-version: 2026-10-21") })
        #expect(lines.contains { $0.contains("200") && $0.contains("req_011CUok") })
    }

    @Test("error path: the key never appears")
    func errorPath() async {
        let harness = ClaudeTestSupport.harness([
            .response(status: 401, body: ClaudeFixtures.authentication401, headers: ["request-id": "req_401"]),
        ])

        await #expect(throws: ClaudeError.authentication) {
            try await harness.client.createMessage(ClaudeTestSupport.toolRequest())
        }

        expectNoKey(in: harness.logs.captured)
        #expect(harness.logs.captured.contains { $0.contains("401") })
    }

    @Test("retry path: every attempt and the retry delay are logged without the key")
    func retryPath() async throws {
        let harness = ClaudeTestSupport.harness([
            .response(status: 529, body: ClaudeFixtures.overloaded529),
            .failure(URLError(.networkConnectionLost)),
            .ok(ClaudeFixtures.toolUseSuccess),
        ])

        _ = try await harness.client.createMessage(ClaudeTestSupport.toolRequest())

        let lines = harness.logs.captured
        expectNoKey(in: lines)
        #expect(lines.filter { $0.contains("POST") }.count == 3)
        #expect(lines.contains { $0.contains("retry 1") })
        #expect(lines.contains { $0.contains("retry 2") })
    }

    @Test("a response header that echoes the key is redacted by the allow-list")
    func echoedSecretHeaderRedacted() async throws {
        let harness = ClaudeTestSupport.harness([
            .response(
                status: 200, body: ClaudeFixtures.toolUseSuccess,
                headers: ["request-id": "req_x", "x-echo-api-key": ClaudeFixtures.apiKey, "set-cookie": "session=abc"]
            ),
        ])

        _ = try await harness.client.createMessage(ClaudeTestSupport.toolRequest())

        expectNoKey(in: harness.logs.captured)
        #expect(!harness.logs.captured.contains { $0.contains("session=abc") })
    }

    @Test("headers outside the allow-list are redacted; names are lower-cased and sorted")
    func redaction() {
        let headers = [
            "X-Api-Key": ClaudeFixtures.apiKey,
            "Authorization": "Bearer secret",
            "anthropic-version": "2026-10-21",
            "Request-Id": "req_1",
            "X-Custom": "value",
        ]

        let line = ClaudeLogger.redactedHeaders(headers)

        #expect(line == "anthropic-version: 2026-10-21, authorization: <redacted>, request-id: req_1, x-api-key: <redacted>, x-custom: <redacted>")
        #expect(!ClaudeLogger.allowedHeaderNames.contains("x-api-key"))
        #expect(!ClaudeLogger.allowedHeaderNames.contains("authorization"))
    }

    @Test("long bodies are truncated")
    func truncation() {
        let body = Data(String(repeating: "a", count: 10_000).utf8)

        let text = ClaudeLogger.truncatedBody(body)

        #expect(text.count < ClaudeLogger.maxLoggedBodyCharacters + 40)
        #expect(text.contains("10000 bytes"))
        #expect(ClaudeLogger.truncatedBody(nil) == "<no body>")
        #expect(ClaudeLogger.truncatedBody(Data("{}".utf8)) == "{}")
    }

    @Test("the disabled logger writes nothing and does not crash")
    func disabled() async throws {
        let transport = ClaudeFakeTransport([.ok(ClaudeFixtures.toolUseSuccess)])
        let client = ClaudeClient(
            secrets: InMemorySecretStore(values: [.claudeAPIKey: ClaudeFixtures.apiKey]),
            settingsStore: InMemorySettingsStore(aiDataSharingConsent: ClaudeTestSupport.grantedConsent),
            transport: transport,
            logger: .disabled,
            sleep: { _ in },
            jitter: { 0 }
        )

        let turn = try await client.createMessage(ClaudeTestSupport.toolRequest())

        #expect(turn.response.stopReason == .toolUse)
    }
}
