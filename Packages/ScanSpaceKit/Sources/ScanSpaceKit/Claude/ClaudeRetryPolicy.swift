import Foundation

/// When and how long the client waits before repeating a failed request
/// (docs/claude-api-notes.md: at most 2 retries, exponential backoff with jitter,
/// `retry-after` takes priority).
public struct ClaudeRetryPolicy: Equatable, Sendable {
    /// Retries after the first attempt.
    public var maxRetries: Int
    /// Backoff before the first retry; doubles for each further retry.
    public var baseDelay: TimeInterval
    /// Upper bound of the backoff (before jitter).
    public var maxBackoffDelay: TimeInterval
    /// Jitter adds up to this fraction of the backoff.
    public var jitterFraction: Double
    /// A larger `retry-after` is capped to this, so a broken header cannot stall the UI.
    public var maxRetryAfter: TimeInterval

    public init(
        maxRetries: Int = 2,
        baseDelay: TimeInterval = 1,
        maxBackoffDelay: TimeInterval = 16,
        jitterFraction: Double = 0.25,
        maxRetryAfter: TimeInterval = 60
    ) {
        self.maxRetries = maxRetries
        self.baseDelay = baseDelay
        self.maxBackoffDelay = maxBackoffDelay
        self.jitterFraction = jitterFraction
        self.maxRetryAfter = maxRetryAfter
    }

    public static let `default` = ClaudeRetryPolicy()

    /// Seconds to wait before retry number `retryIndex + 1`.
    /// - Parameters:
    ///   - retryIndex: 0 for the first retry.
    ///   - retryAfter: the parsed `retry-after` header; wins over the backoff when valid.
    ///   - jitter: a value in `0...1` from the injected jitter source (clamped).
    public func delay(forRetry retryIndex: Int, retryAfter: TimeInterval?, jitter: Double) -> TimeInterval {
        if let retryAfter, retryAfter.isFinite, retryAfter >= 0 {
            return Swift.min(retryAfter, maxRetryAfter)
        }
        let exponent = Double(Swift.max(retryIndex, 0))
        let backoff = Swift.min(baseDelay * pow(2, exponent), maxBackoffDelay)
        let clampedJitter = jitter.isFinite ? Swift.min(Swift.max(jitter, 0), 1) : 0
        let extra = backoff * jitterFraction * clampedJitter
        return backoff + extra
    }
}

/// What to do with one failed attempt.
struct ClaudeFailureDecision: Equatable, Sendable {
    /// Thrown when no retry is left (or allowed).
    let error: ClaudeError
    let isRetryable: Bool
    /// The `retry-after` header in seconds, when sent and valid.
    let retryAfter: TimeInterval?
}

/// Maps HTTP failures and `URLError`s to `ClaudeError` plus a retry decision, following
/// the table in docs/claude-api-notes.md. Reads only the status, three headers and the
/// error body's `type` / `message` / `details.error_code`.
enum ClaudeFailureClassifier {
    static let overloadedStatus = 529
    static let maxErrorMessageLength = 300

    /// `URLError` codes worth retrying: missing connectivity. Not `.timedOut`: a
    /// non-streaming turn that ran into the time limit would be generated and billed again,
    /// and the user would wait for the limit once more.
    static let retryableURLErrorCodes: Set<URLError.Code> = [
        .notConnectedToInternet,
        .networkConnectionLost,
        .cannotConnectToHost,
        .cannotFindHost,
        .dnsLookupFailed,
    ]

    static func classify(response: HTTPURLResponse, body: Data, model: String) -> ClaudeFailureDecision {
        let retryAfterSeconds = Self.retryAfter(from: response.value(forHTTPHeaderField: ClaudeAPI.Header.retryAfter))
        let serverForbidsRetry = response.value(forHTTPHeaderField: ClaudeAPI.Header.shouldRetry)?
            .trimmingCharacters(in: .whitespaces).lowercased() == "false"
        let apiError = (try? ClaudeJSONValue.parse(body))?["error"]
        let (error, retryable) = mapStatus(
            response.statusCode, apiError: apiError, retryAfter: retryAfterSeconds, model: model
        )
        return ClaudeFailureDecision(
            error: error, isRetryable: retryable && !serverForbidsRetry, retryAfter: retryAfterSeconds
        )
    }

    static func classify(_ urlError: URLError) -> ClaudeFailureDecision {
        guard urlError.code != .timedOut else {
            return ClaudeFailureDecision(error: .timedOut, isRetryable: false, retryAfter: nil)
        }
        return ClaudeFailureDecision(
            error: .network(code: urlError.code.rawValue),
            isRetryable: retryableURLErrorCodes.contains(urlError.code),
            retryAfter: nil
        )
    }

    /// `retry-after` as seconds. HTTP-date values are not used (the API sends seconds).
    // NOTE: the official SDKs also read a `retry-after-ms` header; the notes only name
    // `retry-after`, so that is the only one honoured here.
    static func retryAfter(from header: String?) -> TimeInterval? {
        guard let header, let seconds = TimeInterval(header.trimmingCharacters(in: .whitespaces)),
              seconds.isFinite, seconds >= 0 else { return nil }
        return seconds
    }

    private static func mapStatus(
        _ status: Int, apiError: ClaudeJSONValue?, retryAfter: TimeInterval?, model: String
    ) -> (ClaudeError, Bool) {
        switch status {
        case 400:
            let message = String((apiError?["message"]?.stringValue ?? "").prefix(maxErrorMessageLength))
            return (.invalidRequest(message: message), false)
        case 401:
            return (.authentication, false)
        case 402:
            return (.billing, false)
        case 403:
            return (.permissionDenied, false)
        case 404:
            return (.modelNotFound(model: model), false)
        case 413:
            return (.requestTooLarge, false)
        case 429:
            let errorCode = apiError?["details"]?["error_code"]?.stringValue
            if retryAfter == nil, errorCode == ClaudeAPI.spendLimitErrorCode {
                return (.spendLimitReached, false)
            }
            return (.rateLimited(retryAfter: retryAfter), true)
        case overloadedStatus:
            return (.overloaded, true)
        case 500...599:
            return (.server(status: status), true)
        default:
            return (.unexpectedStatus(status), false)
        }
    }
}
