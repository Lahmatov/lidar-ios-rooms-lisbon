import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("ClaudeError")
struct ClaudeErrorTests {
    static let allCases: [ClaudeError] = [
        .missingAPIKey, .keychainUnavailable, .consentRequired, .invalidRequest(message: "x"), .authentication, .billing,
        .permissionDenied, .modelNotFound(model: "claude-x"), .requestTooLarge, .rateLimited(retryAfter: 3),
        .rateLimited(retryAfter: nil), .spendLimitReached, .overloaded, .server(status: 500), .unexpectedStatus(418),
        .timedOut, .network(code: -1009), .invalidResponse("x"), .maxTokens, .schemaEnforcementFailed, .refusal(category: "cyber"), .refusal(category: nil),
        .pauseLimitExceeded, .missingToolUse, .invalidToolInput("x"), .serverToolFailed(tool: "web_fetch", code: "x"),
    ]

    @Test("only rate limit, overload, server, timeout and network errors are transient", arguments: ClaudeErrorTests.allCases)
    func transient(_ error: ClaudeError) {
        let expected: Bool
        switch error {
        case .rateLimited, .overloaded, .server, .timedOut, .network: expected = true
        default: expected = false
        }

        #expect(error.isTransient == expected)
    }

    @Test("missing key, bad key, unknown model and a rejected request point to Settings", arguments: ClaudeErrorTests.allCases)
    func pointsToSettings(_ error: ClaudeError) {
        let expected: Bool
        switch error {
        case .missingAPIKey, .authentication, .modelNotFound, .invalidRequest: expected = true
        default: expected = false
        }

        #expect(error.pointsToSettings == expected)
    }

    @Test("every case has a non-empty message", arguments: ClaudeErrorTests.allCases)
    func messages(_ error: ClaudeError) {
        let message = error.errorDescription ?? ""

        #expect(!message.isEmpty)
    }

    @Test("consentRequired has a message, is not transient and does not point to Settings")
    func consentRequiredProperties() {
        let message = ClaudeError.consentRequired.errorDescription ?? ""

        #expect(!message.isEmpty)
        #expect(!ClaudeError.consentRequired.isTransient)
        #expect(!ClaudeError.consentRequired.pointsToSettings)
    }

    @Test("messages follow docs/claude-api-notes.md")
    func documentedMessages() {
        #expect(ClaudeError.authentication.errorDescription == "Invalid API key: check Settings.")
        #expect(ClaudeError.billing.errorDescription == "Billing problem in the Anthropic Console.")
        #expect(ClaudeError.modelNotFound(model: "claude-x").errorDescription == "Model “claude-x” not found: check Settings.")
        #expect(ClaudeError.network(code: -1009).errorDescription == "No network connection.")
        #expect(ClaudeError.timedOut.errorDescription == "Claude took too long to answer. Try again, or ask for less at once.")
        #expect(ClaudeError.overloaded.errorDescription == "Claude is overloaded. Try again in a moment.")
        #expect(ClaudeError.refusal(category: "cyber").errorDescription == "The model declined the request.")
    }

    @Test("rate limit message shows whole seconds rounded up, only for sane values")
    func rateLimitMessage() {
        #expect(ClaudeError.rateLimited(retryAfter: 2.2).errorDescription == "Rate limit reached. Try again in 3 s.")
        #expect(ClaudeError.rateLimited(retryAfter: nil).errorDescription == "Rate limit reached. Try again in a moment.")
        #expect(ClaudeError.rateLimited(retryAfter: 0).errorDescription == "Rate limit reached. Try again in a moment.")
        #expect(ClaudeError.rateLimited(retryAfter: .infinity).errorDescription == "Rate limit reached. Try again in a moment.")
        #expect(ClaudeError.rateLimited(retryAfter: 100_000).errorDescription == "Rate limit reached. Try again in a moment.")
    }

    @Test("no message carries the request message, model text aside")
    func noLeakInMessages() {
        let secretish = "sk-ant-should-not-show"

        #expect(ClaudeError.invalidRequest(message: secretish).errorDescription?.contains(secretish) == false)
        #expect(ClaudeError.invalidResponse(secretish).errorDescription?.contains(secretish) == false)
        #expect(ClaudeError.invalidToolInput(secretish).errorDescription?.contains(secretish) == false)
    }
}
