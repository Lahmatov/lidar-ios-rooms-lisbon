import Foundation

/// Fixed facts about the Claude Messages API, as decided in `docs/claude-api-notes.md`.
/// Every request header and limit the client uses is named here exactly once.
public enum ClaudeAPI {
    /// `POST https://api.anthropic.com/v1/messages`.
    public static let messagesURL = URL(string: "https://api.anthropic.com/v1/messages")

    /// The `anthropic-version` header (decided with the user). On this version the API
    /// rejects `temperature`, `top_p` and `top_k`, so the request type has no such fields.
    public static let version = "2026-10-21"

    /// Beta header that enables `fallbacks: "default"` (server-side refusal fallback).
    public static let serverSideFallbackBeta = "server-side-fallback-2026-07-01"

    /// Models that accept `fallbacks: "default"`. Others (e.g. Claude Haiku 5.5, which
    /// has no server-side fallback, or an unknown id typed in Settings) get neither the
    /// field nor the beta header, so changing the model cannot turn requests into 400s.
    public static let serverSideFallbackModels: Set<String> = [
        "claude-sonnet-5-6",
        "claude-opus-5-6",
        "claude-sonnet-5-5",
        "claude-opus-5-5",
        "claude-opus-5",
        "claude-fable-5-2",
        "claude-fable-5-1",
        "claude-fable-5",
    ]

    /// `max_tokens` for non-streaming requests: lower caps cut answers off mid-thought.
    public static let defaultMaxTokens = 16_000

    /// `pause_turn` resumes allowed in one turn before `ClaudeError.pauseLimitExceeded`.
    public static let maxPauseResumes = 5

    /// Times one turn is sent again, unchanged, after `schema_enforcement_failed` (the
    /// output never matched a strict schema). Every such answer is billed, so the bound is
    /// per turn, `pause_turn` resumes included.
    public static let maxSchemaResends = 1

    /// Reminders sent when the model ends its turn without the required tool call.
    public static let missingToolUseReminders = 1

    /// Idle timeout of one request. Non-streaming answers send no bytes until they are
    /// complete, so this is in effect the limit for the whole thinking turn. It is the API's
    /// own ten-minute limit for non-streaming requests; a request that reaches it is not
    /// repeated (`ClaudeError.timedOut`), because the answer was generated and billed.
    public static let requestTimeout: TimeInterval = 600
    /// Upper bound for one request including the transfer.
    public static let resourceTimeout: TimeInterval = 900

    /// Header names, lower case.
    public enum Header {
        public static let apiKey = "x-api-key"
        public static let version = "anthropic-version"
        public static let contentType = "content-type"
        public static let beta = "anthropic-beta"
        public static let requestID = "request-id"
        public static let retryAfter = "retry-after"
        public static let shouldRetry = "x-should-retry"
    }

    public static let jsonContentType = "application/json"

    /// `error.details.error_code` of a 429 caused by the monthly spend cap.
    public static let spendLimitErrorCode = "enforced_spend_limit_reached"

    public static func supportsServerSideFallback(model: String) -> Bool {
        serverSideFallbackModels.contains(model)
    }

    /// The short user message appended when the required tool was not called.
    public static func toolReminder(toolName: String) -> String {
        "Please answer by calling the \(toolName) tool."
    }
}
