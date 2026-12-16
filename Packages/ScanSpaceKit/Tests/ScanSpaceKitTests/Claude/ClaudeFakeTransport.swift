import Foundation
import Synchronization
@testable import ScanSpaceKit

/// Scripted `ClaudeHTTPTransport`: answers each request with the next queued step and
/// records every request. Never touches the network and never blocks a thread.
final class ClaudeFakeTransport: ClaudeHTTPTransport {
    enum Step {
        case response(status: Int, body: String, headers: [String: String] = [:])
        case failure(any Error)

        static func ok(_ body: String) -> Step {
            .response(status: 200, body: body, headers: ["request-id": "req_011CUok", "content-type": "application/json"])
        }
    }

    enum FakeError: Error, Equatable {
        case noScriptedResponse
        case cannotMakeResponse
    }

    private struct State {
        var steps: [Step]
        var requests: [URLRequest] = []
    }

    private let state: Mutex<State>

    init(_ steps: [Step]) {
        state = Mutex(State(steps: steps))
    }

    var requests: [URLRequest] { state.withLock { $0.requests } }
    var requestCount: Int { state.withLock { $0.requests.count } }
    var remainingSteps: Int { state.withLock { $0.steps.count } }

    /// The JSON body of request `index`, parsed.
    func body(at index: Int) throws -> ClaudeJSONValue {
        let requests = self.requests
        guard requests.indices.contains(index), let data = requests[index].httpBody else {
            throw FakeError.noScriptedResponse
        }
        return try JSONDecoder().decode(ClaudeJSONValue.self, from: data)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let step: Step? = state.withLock { state in
            state.requests.append(request)
            return state.steps.isEmpty ? nil : state.steps.removeFirst()
        }
        guard let step else { throw FakeError.noScriptedResponse }
        switch step {
        case .response(let status, let body, let headers):
            let url = request.url ?? URL(filePath: "/claude-fake")
            guard let response = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers
            ) else {
                throw FakeError.cannotMakeResponse
            }
            return (Data(body.utf8), response)
        case .failure(let error):
            throw error
        }
    }
}

/// Records the delays the client asked to sleep for, without sleeping.
final class ClaudeSleepRecorder: Sendable {
    private let delays = Mutex<[TimeInterval]>([])

    var recorded: [TimeInterval] { delays.withLock { $0 } }

    var sleep: ClaudeClient.Sleep {
        { [self] seconds in delays.withLock { $0.append(seconds) } }
    }
}

/// Captures every log line the client writes.
final class ClaudeLogCapture: Sendable {
    private let lines = Mutex<[String]>([])

    var captured: [String] { lines.withLock { $0 } }

    var logger: ClaudeLogger {
        ClaudeLogger(sink: { [self] line in lines.withLock { $0.append(line) } })
    }
}

enum ClaudeTestSupport {
    /// A consent for the current text, for fixtures whose subject is not the consent.
    static let grantedDate = Date(timeIntervalSinceReferenceDate: 800_000_000)
    static let grantedConsent = AIDataSharingConsent.grant(at: grantedDate)

    struct Harness {
        let client: ClaudeClient
        let transport: ClaudeFakeTransport
        let sleeps: ClaudeSleepRecorder
        let logs: ClaudeLogCapture
        let secrets: InMemorySecretStore
        let settings: InMemorySettingsStore
    }

    /// A client wired to fakes: the fixture key, an instant sleep, zero jitter and a log capture.
    static func harness(
        _ steps: [ClaudeFakeTransport.Step],
        apiKey: String? = ClaudeFixtures.apiKey,
        model: String = AppSettings.defaultClaudeModel,
        jitter: Double = 0,
        consent: AIDataSharingConsent = ClaudeTestSupport.grantedConsent
    ) -> Harness {
        let transport = ClaudeFakeTransport(steps)
        let sleeps = ClaudeSleepRecorder()
        let logs = ClaudeLogCapture()
        var secretValues: [SecretKey: String] = [:]
        if let apiKey {
            secretValues[.claudeAPIKey] = apiKey
        }
        let secrets = InMemorySecretStore(values: secretValues)
        let settings = InMemorySettingsStore(AppSettings(claudeModel: model), aiDataSharingConsent: consent)
        let client = ClaudeClient(
            secrets: secrets,
            settingsStore: settings,
            transport: transport,
            retryPolicy: .default,
            logger: logs.logger,
            sleep: sleeps.sleep,
            jitter: { jitter }
        )
        return Harness(client: client, transport: transport, sleeps: sleeps, logs: logs, secrets: secrets, settings: settings)
    }

    /// A one-message request with the IKEA tool attached.
    static func toolRequest() -> ClaudeMessagesRequest {
        ClaudeMessagesRequest(
            system: "Answer by calling the tool.",
            messages: [.user("Read \(ClaudeFixtures.productPage)")],
            tools: [.client(IKEAProductTool.definition)],
            effort: .low
        )
    }

    /// Decodable shape used to test `requireToolInput` independently of the IKEA mapping.
    struct StrictProduct: Decodable, Equatable, Sendable {
        let name: String
        let widthCm: Double
    }
}

extension ClaudeError {
    /// `true` for `.invalidResponse` with any reason.
    var claudeTestIsInvalidResponse: Bool {
        if case .invalidResponse = self { return true }
        return false
    }

    /// The reason of `.invalidToolInput`, else `nil`.
    var claudeTestInvalidToolInputReason: String? {
        if case .invalidToolInput(let reason) = self { return reason }
        return nil
    }
}
