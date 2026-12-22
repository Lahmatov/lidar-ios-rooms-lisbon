import Foundation
#if canImport(os)
import os
#endif

/// DEBUG-only diagnostics for Claude API calls: method, URL, status, `request-id`,
/// headers through an allow-list and truncated bodies.
///
/// Every header not on `allowedHeaderNames` is written as `<redacted>`, so `x-api-key`
/// (and anything like it) can never reach a log line. In release builds nothing is
/// formatted or written. Never `print`s; the live sink is `os.Logger`.
public struct ClaudeLogger: Sendable {
    public typealias Sink = @Sendable (String) -> Void

    /// Lower-case header names whose values may be logged.
    public static let allowedHeaderNames: Set<String> = [
        ClaudeAPI.Header.version,
        ClaudeAPI.Header.beta,
        ClaudeAPI.Header.contentType,
        ClaudeAPI.Header.requestID,
        ClaudeAPI.Header.retryAfter,
        ClaudeAPI.Header.shouldRetry,
        "content-length",
        "date",
    ]
    public static let redactedPlaceholder = "<redacted>"
    public static let maxLoggedBodyCharacters = 1_000

    private let sink: Sink?

    /// - Parameter sink: receives each finished line; `nil` disables logging.
    public init(sink: Sink?) {
        self.sink = sink
    }

    public static let disabled = ClaudeLogger(sink: nil)

    /// `os.Logger` in DEBUG builds, disabled otherwise.
    public static var live: ClaudeLogger {
        #if DEBUG && canImport(os)
        return ClaudeLogger(sink: { line in
            Logger(subsystem: "ScanSpaceKit", category: "ClaudeAPI").debug("\(line, privacy: .public)")
        })
        #else
        return .disabled
        #endif
    }

    // MARK: Events

    func request(_ request: URLRequest, attempt: Int) {
        emit {
            let method = request.httpMethod ?? "GET"
            let url = request.url?.absoluteString ?? "<no url>"
            let headers = Self.redactedHeaders(request.allHTTPHeaderFields ?? [:])
            return "request attempt \(attempt): \(method) \(url) [\(headers)] body: \(Self.truncatedBody(request.httpBody))"
        }
    }

    func response(_ response: HTTPURLResponse, body: Data) {
        emit {
            let requestID = response.value(forHTTPHeaderField: ClaudeAPI.Header.requestID) ?? "-"
            var headers: [String: String] = [:]
            for (key, value) in response.allHeaderFields {
                headers["\(key)"] = "\(value)"
            }
            let headerText = Self.redactedHeaders(headers)
            return "response \(response.statusCode) request-id \(requestID) [\(headerText)] body: \(Self.truncatedBody(body))"
        }
    }

    func retry(number: Int, delay: TimeInterval, reason: String) {
        emit { "retry \(number) in \(String(format: "%.2f", delay)) s after \(reason)" }
    }

    func failure(_ reason: String) {
        emit { "failed: \(reason)" }
    }

    private func emit(_ line: () -> String) {
        #if DEBUG
        guard let sink else { return }
        sink(line())
        #endif
    }

    // MARK: Formatting

    /// `name: value` pairs, names lower-cased and sorted, values outside the allow-list
    /// replaced by `<redacted>`.
    static func redactedHeaders(_ headers: [String: String]) -> String {
        headers
            .map { (name: $0.key.lowercased(), value: $0.value) }
            .sorted { $0.name < $1.name }
            .map { header in
                let value = allowedHeaderNames.contains(header.name) ? header.value : redactedPlaceholder
                return "\(header.name): \(value)"
            }
            .joined(separator: ", ")
    }

    /// The body as text, cut to `maxLoggedBodyCharacters`.
    static func truncatedBody(_ data: Data?) -> String {
        guard let data, !data.isEmpty else { return "<no body>" }
        let text = String(decoding: data, as: UTF8.self)
        guard text.count > maxLoggedBodyCharacters else { return text }
        return "\(text.prefix(maxLoggedBodyCharacters))… (\(data.count) bytes)"
    }
}
