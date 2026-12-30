import Foundation

/// Raw-HTTP client for the Claude Messages API (no official Swift SDK), reused by the IKEA
/// import (Phase 4) and the layout assistant (Phase 5). Implements docs/claude-api-notes.md:
///
/// - The API key is read from the `SecretStore` for every HTTP request and only ever
///   placed in the `x-api-key` header. The model is read from Settings when a conversation
///   starts and stays the same until it ends.
/// - Consent (Phase 7.2, ADR 0004): every HTTP request, retries and later rounds of a
///   conversation included, first passes `AIConsentGate.requireConsent()`, which reads
///   the same `SettingsStore`. Without a granted consent nothing reaches the transport
///   and `ClaudeError.consentRequired` is thrown. This is the only code that talks to
///   the transport, so no feature can skip the check.
/// - `stop_reason` is handled in one place (`createMessage`): `schema_enforcement_failed`
///   discards the answer and sends the same request once more, `pause_turn` resumes (at most
///   5), `tool_use` / `end_turn` go back to the caller, and everything else (refusal,
///   `max_tokens`, an unknown reason) is an error.
/// - HTTP errors map to `ClaudeError`; transient ones are retried at most twice
///   (`retry-after` first, else exponential backoff with jitter; `x-should-retry: false`
///   respected). Cancellation is never retried.
public struct ClaudeClient: Sendable {
    /// Waits the given number of seconds (injected so tests run instantly).
    public typealias Sleep = @Sendable (TimeInterval) async throws -> Void
    /// Returns a value in `0...1` (injected so backoff is deterministic in tests).
    public typealias JitterSource = @Sendable () -> Double

    private let secrets: any SecretStore
    private let settingsStore: any SettingsStore
    /// The consent check in front of every request; reads `settingsStore`.
    private let consentGate: AIConsentGate
    private let transport: any ClaudeHTTPTransport
    private let retryPolicy: ClaudeRetryPolicy
    private let logger: ClaudeLogger
    private let sleep: Sleep
    private let jitter: JitterSource
    /// Records `.aiRoundTrip` per HTTP request: the span name and duration only, never the
    /// key, headers or bodies (Phase 7).
    private let performance: any PerformanceRecording

    public init(
        secrets: any SecretStore,
        settingsStore: any SettingsStore,
        transport: any ClaudeHTTPTransport = URLSessionClaudeTransport(),
        retryPolicy: ClaudeRetryPolicy = .default,
        logger: ClaudeLogger = .live,
        sleep: @escaping Sleep = ClaudeClient.taskSleep,
        jitter: @escaping JitterSource = { Double.random(in: 0...1) },
        performance: any PerformanceRecording = PerformanceMonitor.shared
    ) {
        self.performance = performance
        self.secrets = secrets
        self.settingsStore = settingsStore
        self.consentGate = AIConsentGate(settingsStore: settingsStore)
        self.transport = transport
        self.retryPolicy = retryPolicy
        self.logger = logger
        self.sleep = sleep
        self.jitter = jitter
    }

    /// The default `Sleep`: `Task.sleep`, which throws `CancellationError` when cancelled.
    public static let taskSleep: Sleep = { seconds in
        try await Task.sleep(for: .seconds(seconds))
    }

    // MARK: Turns

    /// Runs one assistant turn, resuming `pause_turn` with the same messages plus the
    /// assistant content unchanged (no extra user message).
    ///
    /// - Returns: the final response, whose stop reason is `tool_use`, `end_turn` or
    ///   `stop_sequence`, and the append-only history.
    /// - Throws: `ClaudeError` (`.consentRequired`, `.refusal`, `.maxTokens`,
    ///   `.schemaEnforcementFailed`, `.pauseLimitExceeded`, HTTP and key errors) or
    ///   `CancellationError`.
    public func createMessage(_ request: ClaudeMessagesRequest) async throws -> ClaudeTurn {
        let model = request.model ?? AppSettings.normalizedModel(settingsStore.load().claudeModel)
        var current = request
        var turnContent: [ClaudeContentBlock] = []
        var resumes = 0
        var schemaResends = 0
        while true {
            let response = try await send(current, model: model)
            if response.stopReason == .schemaEnforcementFailed, schemaResends < ClaudeAPI.maxSchemaResends {
                // Nothing of this answer is kept: the same request goes out again.
                schemaResends += 1
                logger.failure("schema enforcement failed; sending the request again")
                continue
            }
            let isPaused = try Self.checkStopReason(of: response)
            current.containerID = response.container?.id ?? current.containerID
            if !response.content.isEmpty {
                // An empty assistant message would make the next request invalid.
                current.messages.append(.assistant(response.content))
                turnContent.append(contentsOf: response.content)
            }
            guard isPaused else {
                return ClaudeTurn(
                    response: response, messages: current.messages, content: turnContent,
                    model: model, containerID: current.containerID
                )
            }
            guard resumes < ClaudeAPI.maxPauseResumes else {
                logger.failure("pause_turn limit reached")
                throw ClaudeError.pauseLimitExceeded
            }
            resumes += 1
        }
    }

    /// Runs a turn that must end in a call of the client tool `toolName` and decodes its
    /// input with `JSONDecoder`.
    ///
    /// When the turn ends without that call, a short reminder is appended to the history
    /// and the turn is repeated once. When a server tool only ever failed, that is surfaced
    /// as `.serverToolFailed` at once (a reminder cannot reopen the page).
    ///
    /// - Throws: `ClaudeError.invalidToolInput`, `.missingToolUse`, `.serverToolFailed`,
    ///   every `createMessage` error, or `CancellationError`.
    public func requireToolInput<Input: Decodable & Sendable>(
        _ inputType: Input.Type,
        toolName: String,
        request: ClaudeMessagesRequest,
        reminder: String? = nil
    ) async throws -> ClaudeToolCall<Input> {
        var current = request
        var serverErrors: [ClaudeServerToolError] = []
        for attempt in 0...ClaudeAPI.missingToolUseReminders {
            let turn = try await createMessage(current)
            serverErrors.append(contentsOf: turn.serverToolErrors)
            if let toolUse = turn.toolCalls.first(where: { $0.name == toolName }) {
                let input = try Self.decodeToolInput(toolUse.input, as: inputType)
                return ClaudeToolCall(input: input, toolUseID: toolUse.id, turn: turn, serverToolErrors: serverErrors)
            }
            if let serverError = turn.unrecoveredServerToolError {
                throw ClaudeError.serverToolFailed(tool: serverError.tool, code: serverError.code)
            }
            guard attempt < ClaudeAPI.missingToolUseReminders,
                  let message = turn.reminder(reminder ?? ClaudeAPI.toolReminder(toolName: toolName)) else { break }
            current = current.continued(after: turn, with: message)
        }
        logger.failure("no usable \(toolName) call")
        throw ClaudeError.missingToolUse
    }

    // MARK: Single request with retries

    /// One logical API request: retries transient failures, returns the decoded response.
    func send(_ request: ClaudeMessagesRequest, model: String) async throws -> ClaudeMessagesResponse {
        let includeFallbacks = ClaudeAPI.supportsServerSideFallback(model: model)
        let body: Data
        do {
            body = try request.body(model: model, includeFallbacks: includeFallbacks).jsonData()
        } catch {
            throw ClaudeError.invalidRequest(message: "The request could not be encoded.")
        }
        var retryIndex = 0
        while true {
            try Task.checkCancellation()
            // Before the Keychain and the network, and again before every retry: a
            // consent withdrawn meanwhile stops the next request.
            try consentGate.requireConsent()
            let apiKey = try await loadAPIKey()
            let urlRequest = try Self.makeURLRequest(body: body, apiKey: apiKey, includeFallbackBeta: includeFallbacks)
            logger.request(urlRequest, attempt: retryIndex + 1)
            let decision = try await attempt(urlRequest, model: model)
            switch decision {
            case .success(let response):
                return response
            case .failure(let failure):
                guard failure.isRetryable, retryIndex < retryPolicy.maxRetries else {
                    logger.failure("\(failure.error)")
                    throw failure.error
                }
                let delay = retryPolicy.delay(forRetry: retryIndex, retryAfter: failure.retryAfter, jitter: jitter())
                retryIndex += 1
                logger.retry(number: retryIndex, delay: delay, reason: "\(failure.error)")
                try await sleep(delay)
            }
        }
    }

    private enum AttemptResult {
        case success(ClaudeMessagesResponse)
        case failure(ClaudeFailureDecision)
    }

    /// One HTTP round trip. Cancellation is rethrown as `CancellationError`.
    private func attempt(_ urlRequest: URLRequest, model: String) async throws -> AttemptResult {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await timedSend(urlRequest)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError {
            logger.failure("network error \(error.code.rawValue)")
            return .failure(ClaudeFailureClassifier.classify(error))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            logger.failure("transport error")
            return .failure(ClaudeFailureDecision(
                error: .network(code: URLError.Code.unknown.rawValue), isRetryable: false, retryAfter: nil
            ))
        }
        logger.response(response, body: data)
        guard (200..<300).contains(response.statusCode) else {
            return .failure(ClaudeFailureClassifier.classify(response: response, body: data, model: model))
        }
        return .success(try Self.decodeResponse(data))
    }

    // MARK: Helpers

    /// One HTTP round trip, measured as `.aiRoundTrip` (also when it fails).
    private func timedSend(_ urlRequest: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let span = performance.begin(.aiRoundTrip)
        defer { performance.end(span) }
        return try await transport.send(urlRequest)
    }

    /// Reads the key off the cooperative pool (the Keychain call can block briefly).
    private func loadAPIKey() async throws -> String {
        let secrets = self.secrets
        let stored: String?
        do {
            stored = try await BlockingWork.run { try secrets.string(for: .claudeAPIKey) }
        } catch {
            throw ClaudeError.keychainUnavailable
        }
        guard let key = stored?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            throw ClaudeError.missingAPIKey
        }
        return key
    }

    static func makeURLRequest(body: Data, apiKey: String, includeFallbackBeta: Bool) throws -> URLRequest {
        guard let url = ClaudeAPI.messagesURL else {
            throw ClaudeError.invalidRequest(message: "The API address is invalid.")
        }
        var request = URLRequest(
            url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: ClaudeAPI.requestTimeout
        )
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: ClaudeAPI.Header.apiKey)
        request.setValue(ClaudeAPI.version, forHTTPHeaderField: ClaudeAPI.Header.version)
        request.setValue(ClaudeAPI.jsonContentType, forHTTPHeaderField: ClaudeAPI.Header.contentType)
        if includeFallbackBeta {
            request.setValue(ClaudeAPI.serverSideFallbackBeta, forHTTPHeaderField: ClaudeAPI.Header.beta)
        }
        request.httpBody = body
        return request
    }

    static func decodeResponse(_ data: Data) throws -> ClaudeMessagesResponse {
        do {
            return try JSONDecoder().decode(ClaudeMessagesResponse.self, from: data)
        } catch {
            let isJSON = (try? ClaudeJSONValue.parse(data)) != nil
            throw ClaudeError.invalidResponse(isJSON ? "The response is not a message." : "The response is not JSON.")
        }
    }

    /// The one place that interprets `stop_reason`.
    /// - Returns: `true` for `pause_turn` (resume), `false` when the turn is complete.
    static func checkStopReason(of response: ClaudeMessagesResponse) throws -> Bool {
        switch response.stopReason {
        case .refusal:
            throw ClaudeError.refusal(category: response.stopDetails?.category)
        case .maxTokens:
            throw ClaudeError.maxTokens
        case .schemaEnforcementFailed:
            throw ClaudeError.schemaEnforcementFailed
        case .pauseTurn:
            return true
        case .none:
            throw ClaudeError.invalidResponse("The response has no stop reason.")
        case .other:
            // E.g. `model_context_window_exceeded`: the answer may be cut off anywhere.
            throw ClaudeError.invalidResponse("The response has an unexpected stop reason.")
        case .endTurn, .toolUse, .stopSequence:
            return false
        }
    }

    static func decodeToolInput<Input: Decodable>(_ input: ClaudeJSONValue, as inputType: Input.Type) throws -> Input {
        do {
            return try input.decoded(as: inputType)
        } catch let error as DecodingError {
            throw ClaudeError.invalidToolInput(describe(error))
        } catch {
            throw ClaudeError.invalidToolInput("The tool input could not be read.")
        }
    }

    /// A short reason that names the field (never its value).
    private static func describe(_ error: DecodingError) -> String {
        switch error {
        case .keyNotFound(let key, _):
            return "Missing field “\(key.stringValue)”."
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            return path.isEmpty ? "The tool input has the wrong shape." : "Invalid field “\(path)”."
        @unknown default:
            return "The tool input could not be read."
        }
    }
}
