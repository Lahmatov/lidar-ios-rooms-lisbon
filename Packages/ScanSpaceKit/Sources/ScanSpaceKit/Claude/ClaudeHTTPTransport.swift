import Foundation

/// Sends one HTTP request. The seam between `ClaudeClient` and the network: tests inject a
/// scripted fake, the app uses `URLSessionClaudeTransport`.
public protocol ClaudeHTTPTransport: Sendable {
    /// - Throws: `URLError` for network failures (`.cancelled` when the task was
    ///   cancelled) or `CancellationError`.
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// `URLSession` transport with an ephemeral configuration: no cookies, no URL cache,
/// no credential storage, nothing written to disk. The API key travels only in the
/// request header set by `ClaudeClient`.
public struct URLSessionClaudeTransport: ClaudeHTTPTransport {
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = URLSessionClaudeTransport.makeConfiguration()) {
        session = URLSession(configuration: configuration)
    }

    public static func makeConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = ClaudeAPI.requestTimeout
        configuration.timeoutIntervalForResource = ClaudeAPI.resourceTimeout
        // Fail fast offline: the client maps that to "No network connection".
        configuration.waitsForConnectivity = false
        return configuration
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }
}
