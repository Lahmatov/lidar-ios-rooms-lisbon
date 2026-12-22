import Foundation
import Testing
@testable import ScanSpaceKit

/// HTTP status → `ClaudeError` and the retry rules of docs/claude-api-notes.md.
@Suite("ClaudeClient HTTP errors and retries")
struct ClaudeErrorMappingTests {
    struct StatusCase: Sendable, CustomTestStringConvertible {
        let status: Int
        let body: String
        let expected: ClaudeError
        var testDescription: String { "HTTP \(status)" }
    }

    static let nonRetryable: [StatusCase] = [
        StatusCase(status: 400, body: ClaudeFixtures.invalidRequest400, expected: .invalidRequest(message: "max_tokens: field required")),
        StatusCase(status: 401, body: ClaudeFixtures.authentication401, expected: .authentication),
        StatusCase(status: 402, body: ClaudeFixtures.billing402, expected: .billing),
        StatusCase(status: 403, body: ClaudeFixtures.permission403, expected: .permissionDenied),
        StatusCase(status: 404, body: ClaudeFixtures.notFound404, expected: .modelNotFound(model: "claude-sonnet-5-6")),
        StatusCase(status: 413, body: ClaudeFixtures.tooLarge413, expected: .requestTooLarge),
        StatusCase(status: 418, body: "teapot", expected: .unexpectedStatus(418)),
        StatusCase(status: 409, body: "", expected: .unexpectedStatus(409)),
    ]

    private func run(_ harness: ClaudeTestSupport.Harness) async throws -> ClaudeTurn {
        try await harness.client.createMessage(ClaudeTestSupport.toolRequest())
    }

    @Test("client errors map to their case and are not retried", arguments: ClaudeErrorMappingTests.nonRetryable)
    func nonRetryableStatus(_ testCase: StatusCase) async {
        let harness = ClaudeTestSupport.harness([
            .response(status: testCase.status, body: testCase.body),
            .ok(ClaudeFixtures.toolUseSuccess),
        ])

        await #expect(throws: testCase.expected) { try await run(harness) }
        #expect(harness.transport.requestCount == 1)
        #expect(harness.sleeps.recorded.isEmpty)
    }

    @Test("404 names the model from Settings")
    func notFoundNamesModel() async {
        let harness = ClaudeTestSupport.harness(
            [.response(status: 404, body: ClaudeFixtures.notFound404)], model: "claude-nonexistent-1"
        )

        await #expect(throws: ClaudeError.modelNotFound(model: "claude-nonexistent-1")) { try await run(harness) }
    }

    @Test("400 without a JSON body still maps to invalidRequest")
    func invalidRequestWithoutBody() async {
        let harness = ClaudeTestSupport.harness([.response(status: 400, body: "nope")])

        await #expect(throws: ClaudeError.invalidRequest(message: "")) { try await run(harness) }
    }

    // MARK: 429

    @Test("429 with retry-after waits exactly that long, then succeeds")
    func rateLimitRetryAfter() async throws {
        let harness = ClaudeTestSupport.harness([
            .response(status: 429, body: ClaudeFixtures.rateLimit429, headers: ["retry-after": "3"]),
            .ok(ClaudeFixtures.toolUseSuccess),
        ])

        let turn = try await run(harness)

        #expect(turn.response.stopReason == .toolUse)
        #expect(harness.sleeps.recorded == [3])
        #expect(harness.transport.requestCount == 2)
    }

    @Test("429 that keeps failing throws rateLimited with the header value after two retries")
    func rateLimitExhausted() async {
        let limited = ClaudeFakeTransport.Step.response(
            status: 429, body: ClaudeFixtures.rateLimit429, headers: ["retry-after": "7"]
        )
        let harness = ClaudeTestSupport.harness([limited, limited, limited, .ok(ClaudeFixtures.toolUseSuccess)])

        await #expect(throws: ClaudeError.rateLimited(retryAfter: 7)) { try await run(harness) }
        #expect(harness.sleeps.recorded == [7, 7])
        #expect(harness.transport.requestCount == 3)
    }

    @Test("an absurd retry-after is capped")
    func absurdRetryAfterIsCapped() async throws {
        let harness = ClaudeTestSupport.harness([
            .response(status: 429, body: ClaudeFixtures.rateLimit429, headers: ["retry-after": "86400"]),
            .ok(ClaudeFixtures.toolUseSuccess),
        ])

        _ = try await run(harness)

        #expect(harness.sleeps.recorded == [ClaudeRetryPolicy.default.maxRetryAfter])
    }

    @Test("429 without retry-after and with enforced_spend_limit_reached is the spend cap: no retry")
    func spendLimit() async {
        let harness = ClaudeTestSupport.harness([
            .response(status: 429, body: ClaudeFixtures.spendLimit429),
            .ok(ClaudeFixtures.toolUseSuccess),
        ])

        await #expect(throws: ClaudeError.spendLimitReached) { try await run(harness) }
        #expect(harness.transport.requestCount == 1)
        #expect(harness.sleeps.recorded.isEmpty)
    }

    @Test("429 without retry-after and without the spend code retries with backoff")
    func rateLimitWithoutRetryAfter() async throws {
        let harness = ClaudeTestSupport.harness([
            .response(status: 429, body: ClaudeFixtures.rateLimit429),
            .ok(ClaudeFixtures.toolUseSuccess),
        ])

        _ = try await run(harness)

        #expect(harness.sleeps.recorded == [1])
    }

    // MARK: 5xx

    @Test("500 is retried with backoff, then succeeds")
    func serverErrorThenSuccess() async throws {
        let harness = ClaudeTestSupport.harness([
            .response(status: 500, body: ClaudeFixtures.apiError500),
            .ok(ClaudeFixtures.toolUseSuccess),
        ])

        _ = try await run(harness)

        #expect(harness.sleeps.recorded == [1])
        #expect(harness.transport.requestCount == 2)
    }

    @Test("529 twice backs off exponentially (1 s, 2 s), then succeeds")
    func overloadedBackoff() async throws {
        let overloaded = ClaudeFakeTransport.Step.response(status: 529, body: ClaudeFixtures.overloaded529)
        let harness = ClaudeTestSupport.harness([overloaded, overloaded, .ok(ClaudeFixtures.toolUseSuccess)])

        _ = try await run(harness)

        #expect(harness.sleeps.recorded == [1, 2])
        #expect(harness.transport.requestCount == 3)
    }

    @Test("529 three times throws overloaded after two retries")
    func overloadedExhausted() async {
        let overloaded = ClaudeFakeTransport.Step.response(status: 529, body: ClaudeFixtures.overloaded529)
        let harness = ClaudeTestSupport.harness([overloaded, overloaded, overloaded, .ok(ClaudeFixtures.toolUseSuccess)])

        await #expect(throws: ClaudeError.overloaded) { try await run(harness) }
        #expect(harness.transport.requestCount == 3)
        #expect(harness.transport.remainingSteps == 1, "no fourth request")
    }

    @Test("5xx three times throws server(status:)", arguments: [500, 502, 503])
    func serverExhausted(status: Int) async {
        let failing = ClaudeFakeTransport.Step.response(status: status, body: ClaudeFixtures.apiError500)
        let harness = ClaudeTestSupport.harness([failing, failing, failing])

        await #expect(throws: ClaudeError.server(status: status)) { try await run(harness) }
        #expect(harness.transport.requestCount == 3)
    }

    @Test("jitter lengthens the backoff by up to a quarter")
    func jitterApplied() async throws {
        let harness = ClaudeTestSupport.harness(
            [.response(status: 529, body: ClaudeFixtures.overloaded529), .ok(ClaudeFixtures.toolUseSuccess)],
            jitter: 1
        )

        _ = try await run(harness)

        #expect(harness.sleeps.recorded == [1.25])
    }

    @Test("retry-after wins over backoff for 529 too")
    func retryAfterWinsOverBackoff() async throws {
        let harness = ClaudeTestSupport.harness([
            .response(status: 529, body: ClaudeFixtures.overloaded529, headers: ["retry-after": "5"]),
            .ok(ClaudeFixtures.toolUseSuccess),
        ])

        _ = try await run(harness)

        #expect(harness.sleeps.recorded == [5])
    }

    @Test("x-should-retry: false stops retries", arguments: [429, 500, 529])
    func shouldRetryFalse(status: Int) async {
        let harness = ClaudeTestSupport.harness([
            .response(status: status, body: ClaudeFixtures.overloaded529, headers: ["x-should-retry": "false", "retry-after": "1"]),
            .ok(ClaudeFixtures.toolUseSuccess),
        ])

        let error = await #expect(throws: ClaudeError.self) { try await run(harness) }
        #expect(error?.isTransient == true)
        #expect(harness.transport.requestCount == 1)
        #expect(harness.sleeps.recorded.isEmpty)
    }

    // MARK: URLError

    @Test("a timeout has its own error and is not repeated: the answer was generated and billed")
    func timeoutNotRetried() async {
        let harness = ClaudeTestSupport.harness([.failure(URLError(.timedOut)), .ok(ClaudeFixtures.toolUseSuccess)])

        await #expect(throws: ClaudeError.timedOut) { try await run(harness) }

        #expect(harness.transport.requestCount == 1)
        #expect(harness.sleeps.recorded.isEmpty)
    }

    @Test("a lost connection is retried, then succeeds")
    func lostConnectionRetried() async throws {
        let harness = ClaudeTestSupport.harness([
            .failure(URLError(.networkConnectionLost)), .ok(ClaudeFixtures.toolUseSuccess),
        ])

        _ = try await run(harness)

        #expect(harness.transport.requestCount == 2)
        #expect(harness.sleeps.recorded == [1])
    }

    @Test("no connection three times throws network(code:)")
    func offlineExhausted() async {
        let offline = ClaudeFakeTransport.Step.failure(URLError(.notConnectedToInternet))
        let harness = ClaudeTestSupport.harness([offline, offline, offline])

        await #expect(throws: ClaudeError.network(code: URLError.Code.notConnectedToInternet.rawValue)) {
            try await run(harness)
        }
        #expect(harness.transport.requestCount == 3)
    }

    @Test("a TLS failure maps to network(code:) without retry")
    func tlsFailureNotRetried() async {
        let harness = ClaudeTestSupport.harness([
            .failure(URLError(.secureConnectionFailed)),
            .ok(ClaudeFixtures.toolUseSuccess),
        ])

        await #expect(throws: ClaudeError.network(code: URLError.Code.secureConnectionFailed.rawValue)) {
            try await run(harness)
        }
        #expect(harness.transport.requestCount == 1)
    }

    @Test("cancellation during the backoff sleep propagates")
    func cancelledDuringSleep() async {
        let transport = ClaudeFakeTransport([
            .response(status: 529, body: ClaudeFixtures.overloaded529),
            .ok(ClaudeFixtures.toolUseSuccess),
        ])
        let client = ClaudeClient(
            secrets: InMemorySecretStore(values: [.claudeAPIKey: ClaudeFixtures.apiKey]),
            settingsStore: InMemorySettingsStore(aiDataSharingConsent: ClaudeTestSupport.grantedConsent),
            transport: transport,
            logger: .disabled,
            sleep: { _ in throw CancellationError() },
            jitter: { 0 }
        )

        await #expect(throws: CancellationError.self) {
            try await client.createMessage(ClaudeTestSupport.toolRequest())
        }
        #expect(transport.requestCount == 1)
    }
}

@Suite("ClaudeRetryPolicy")
struct ClaudeRetryPolicyTests {
    @Test("defaults: two retries, 1 s base, retry-after capped")
    func defaults() {
        let policy = ClaudeRetryPolicy.default

        #expect(policy.maxRetries == 2)
        #expect(policy.baseDelay == 1)
        #expect(policy.maxRetryAfter > 0)
    }

    @Test("backoff doubles per retry and stops at the cap")
    func backoffDoubles() {
        let policy = ClaudeRetryPolicy(maxRetries: 5, baseDelay: 1, maxBackoffDelay: 4, jitterFraction: 0.25, maxRetryAfter: 30)

        let delays = (0..<4).map { policy.delay(forRetry: $0, retryAfter: nil, jitter: 0) }

        #expect(delays == [1, 2, 4, 4])
    }

    @Test("jitter outside 0...1 is clamped")
    func jitterClamped() {
        let policy = ClaudeRetryPolicy.default

        #expect(policy.delay(forRetry: 0, retryAfter: nil, jitter: 7) == 1.25)
        #expect(policy.delay(forRetry: 0, retryAfter: nil, jitter: -3) == 1)
        #expect(policy.delay(forRetry: 0, retryAfter: nil, jitter: .nan) == 1)
    }

    @Test("retry-after wins and is capped; a negative or non-finite one falls back to backoff")
    func retryAfter() {
        let policy = ClaudeRetryPolicy.default

        #expect(policy.delay(forRetry: 1, retryAfter: 4, jitter: 1) == 4)
        #expect(policy.delay(forRetry: 0, retryAfter: 10_000, jitter: 0) == policy.maxRetryAfter)
        #expect(policy.delay(forRetry: 0, retryAfter: -1, jitter: 0) == 1)
        #expect(policy.delay(forRetry: 0, retryAfter: .infinity, jitter: 0) == 1)
    }

    @Test("retry-after header parsing accepts seconds only")
    func parseRetryAfter() {
        #expect(ClaudeFailureClassifier.retryAfter(from: "3") == 3)
        #expect(ClaudeFailureClassifier.retryAfter(from: " 1.5 ") == 1.5)
        #expect(ClaudeFailureClassifier.retryAfter(from: "-2") == nil)
        #expect(ClaudeFailureClassifier.retryAfter(from: "Wed, 21 Oct 2026 07:28:00 GMT") == nil)
        #expect(ClaudeFailureClassifier.retryAfter(from: nil) == nil)
        #expect(ClaudeFailureClassifier.retryAfter(from: "nan") == nil)
    }
}
