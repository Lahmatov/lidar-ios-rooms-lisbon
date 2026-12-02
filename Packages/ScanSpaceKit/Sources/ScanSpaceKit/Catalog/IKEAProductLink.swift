import Foundation

/// Which links the "Add by link" flow accepts: `https` pages on `ikea.com` or one of its
/// subdomains. IKEA serves its country sites as paths under `www.ikea.com`
/// (e.g. `/pt/pt/`), so no other domain is listed; add an official country domain to
/// `allowedDomains` only after checking it (the same list restricts the server-side
/// web tools).
public enum IKEAProductLink {
    /// Registrable domains whose host or subdomains are accepted.
    public static let allowedDomains = ["ikea.com"]
    /// Longer links are rejected (product pages are far shorter).
    public static let maxLength = 2_048

    private static let httpsScheme = "https"
    private static let httpsPort = 443

    /// The link without its fragment, or `nil` when it is not an `https` IKEA page
    /// (other scheme or host, user credentials, a non-default port, too long).
    public static func validated(_ url: URL) -> URL? {
        guard url.absoluteString.count <= maxLength,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == httpsScheme,
              components.user == nil, components.password == nil,
              let host = components.host, isAllowedHost(host) else { return nil }
        if let port = components.port, port != httpsPort {
            return nil
        }
        components.fragment = nil
        return components.url
    }

    /// Parses trimmed text, then applies `validated(_:)`.
    public static func validated(string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxLength, let url = URL(string: trimmed) else { return nil }
        return validated(url)
    }

    /// `true` for an allowed domain itself or one of its subdomains (label-exact, so
    /// `notikea.com` and `ikea.com.example` fail). Non-ASCII hosts never match.
    public static func isAllowedHost(_ host: String) -> Bool {
        let lowered = host.lowercased()
        guard !lowered.isEmpty, lowered.allSatisfy(\.isASCII) else { return false }
        return allowedDomains.contains { domain in
            lowered == domain || (lowered.hasSuffix(".\(domain)") && lowered.count > domain.count + 1 && !lowered.hasPrefix("."))
        }
    }
}
