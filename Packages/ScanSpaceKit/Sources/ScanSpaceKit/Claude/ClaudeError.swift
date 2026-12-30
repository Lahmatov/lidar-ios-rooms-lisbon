import Foundation

/// Every way a call to the Claude Messages API can fail, as the UI needs to tell them
/// apart (see `docs/claude-api-notes.md`). Thrown by `ClaudeClient` and passed through
/// by the features built on it (IKEA import in Phase 4, the layout assistant in Phase 5).
///
/// No case carries the API key, request headers or the full response body, so an error
/// can be logged or shown as it is.
public enum ClaudeError: Error, Equatable, Sendable, LocalizedError {
    // MARK: Before the request

    /// No API key is stored in the Keychain.
    case missingAPIKey
    /// The Keychain could not be read.
    case keychainUnavailable
    /// The user has not allowed sending data to the AI provider for the current consent
    /// text (Phase 7.2). Thrown by `AIConsentGate.requireConsent()` before anything is
    /// read from the Keychain or sent; the UI answers with the consent window.
    case consentRequired

    // MARK: HTTP errors

    /// 400 `invalid_request_error`. `message` is the API's `error.message`.
    case invalidRequest(message: String)
    /// 401 `authentication_error`.
    case authentication
    /// 402 `billing_error`.
    case billing
    /// 403 `permission_error`.
    case permissionDenied
    /// 404 `not_found_error`: the model in Settings does not exist.
    case modelNotFound(model: String)
    /// 413 `request_too_large`.
    case requestTooLarge
    /// 429 `rate_limit_error` that was still failing after the retries.
    /// `retryAfter` is the `retry-after` header in seconds, when sent.
    case rateLimited(retryAfter: TimeInterval?)
    /// 429 without `retry-after` and with `enforced_spend_limit_reached`: the monthly
    /// spend cap. Retrying does not help.
    case spendLimitReached
    /// 529 `overloaded_error` that was still failing after the retries.
    case overloaded
    /// 500 `api_error` (or another 5xx) that was still failing after the retries.
    case server(status: Int)
    /// Any other unexpected HTTP status.
    case unexpectedStatus(Int)
    /// No answer within `ClaudeAPI.requestTimeout`. Not repeated by the client: the answer
    /// may have been generated (and billed) already.
    case timedOut
    /// No connection or another `URLError`; `code` is `URLError.Code.rawValue`.
    case network(code: Int)

    // MARK: Responses that cannot be used

    /// HTTP 200 whose body is not the expected JSON. The text is a short reason
    /// without response content.
    case invalidResponse(String)
    /// `stop_reason: max_tokens`: the answer was cut off; partial tool input is never parsed.
    case maxTokens
    /// `stop_reason: schema_enforcement_failed`, also after the resend: the output never
    /// matched the strict schema. Its content is discarded, never parsed.
    case schemaEnforcementFailed
    /// `stop_reason: refusal`. `category` is `stop_details.category`, informational only.
    case refusal(category: String?)
    /// `stop_reason: pause_turn` more often than the resume limit allows.
    case pauseLimitExceeded
    /// The model answered without calling the required tool, also after one reminder.
    case missingToolUse
    /// The tool was called, but its input does not decode into the expected type.
    case invalidToolInput(String)
    /// A server tool (web search / web fetch) returned an error object;
    /// `tool` is e.g. `web_fetch`, `code` its `error_code`.
    case serverToolFailed(tool: String, code: String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            "Add your Claude API key in Settings to use the AI features."
        case .consentRequired:
            "Nothing was sent: the AI features need your permission to send data. Start the request again to choose."
        case .keychainUnavailable:
            "The API key couldn't be read from the Keychain. Unlock the iPhone and try again."
        case .invalidRequest:
            "Claude rejected the request. Check the model in Settings: its name, and whether your Anthropic organisation can use it."
        case .authentication:
            "Invalid API key: check Settings."
        case .billing:
            "Billing problem in the Anthropic Console."
        case .permissionDenied:
            "No access: this API key isn't allowed to do that."
        case .modelNotFound(let model):
            "Model “\(model)” not found: check Settings."
        case .requestTooLarge:
            "The request is too large."
        case .rateLimited(let retryAfter):
            Self.rateLimitMessage(retryAfter: retryAfter)
        case .spendLimitReached:
            "The monthly spend limit of this API key is reached. Raise it in the Anthropic Console."
        case .overloaded:
            "Claude is overloaded. Try again in a moment."
        case .server:
            "The Claude API had a problem. Try again in a moment."
        case .unexpectedStatus(let status):
            "The Claude API answered with an unexpected status (\(status))."
        case .timedOut:
            "Claude took too long to answer. Try again, or ask for less at once."
        case .network:
            "No network connection."
        case .invalidResponse:
            "The answer from Claude couldn't be read. Try again."
        case .maxTokens:
            "The answer was cut off. Try again."
        case .schemaEnforcementFailed:
            "Claude's answer didn't have the expected form. Try again."
        case .refusal:
            "The model declined the request."
        case .pauseLimitExceeded:
            "The request took too many steps. Try again."
        case .missingToolUse:
            "Claude didn't return the data in the expected form. Try again."
        case .invalidToolInput:
            "Claude returned data that couldn't be read. Try again."
        case .serverToolFailed:
            "The web page couldn't be opened."
        }
    }

    private static func rateLimitMessage(retryAfter: TimeInterval?) -> String {
        guard let retryAfter, retryAfter.isFinite, retryAfter > 0, retryAfter < 86_400 else {
            return "Rate limit reached. Try again in a moment."
        }
        let seconds = Int(retryAfter.rounded(.up))
        return "Rate limit reached. Try again in \(seconds) s."
    }

    /// `true` for failures where the same request can succeed later. The client has
    /// already retried these up to its limit before throwing, except a timeout.
    public var isTransient: Bool {
        switch self {
        case .rateLimited, .overloaded, .server, .timedOut, .network:
            true
        case .missingAPIKey, .keychainUnavailable, .consentRequired, .invalidRequest, .authentication, .billing,
             .permissionDenied, .modelNotFound, .requestTooLarge, .spendLimitReached, .unexpectedStatus,
             .invalidResponse, .maxTokens, .schemaEnforcementFailed, .refusal, .pauseLimitExceeded, .missingToolUse,
             .invalidToolInput, .serverToolFailed:
            false
        }
    }

    /// `true` when the fix is in the Settings tab (key or model). A 400 counts: the app's
    /// requests are fixed, so the usual cause is a model that does not accept them or that
    /// the organisation cannot use (Claude Opus 5.6 needs 30-day data retention).
    public var pointsToSettings: Bool {
        switch self {
        case .missingAPIKey, .authentication, .modelNotFound, .invalidRequest:
            true
        default:
            false
        }
    }
}
