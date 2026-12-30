import Foundation

/// Links the app opens outside itself (Phase 7.2). The only one so far is the privacy
/// policy (App Store Review Guideline 5.1.1(i)).
public enum AppLinks {
    /// Info.plist key that holds the privacy policy address. `project.yml` fills it from
    /// the build setting of the same name (default in `Config/Signing.xcconfig`, override
    /// in `Config/Local.xcconfig`).
    public static let privacyPolicyInfoKey = "SCANSPACE_PRIVACY_POLICY_URL"

    /// The privacy policy of this build, or `nil` when none is configured. `nil` means:
    /// show `PrivacyNotes.summary` instead of a link.
    public static let privacyPolicyURL: URL? = AppLinks.parsePrivacyPolicyURL(
        Bundle.main.object(forInfoDictionaryKey: AppLinks.privacyPolicyInfoKey)
    )

    /// The Info.plist value as a link, when it is a usable `https` address.
    public static func parsePrivacyPolicyURL(_ infoValue: Any?) -> URL? {
        guard let text = infoValue as? String else { return nil }
        return httpsURL(from: text)
    }

    /// `text` as an `https` URL with a host and without credentials; `nil` for anything
    /// else (empty, `http`, another scheme, no host, not a URL) and for the reserved
    /// example domains, which are placeholders and would be a dead link.
    public static func httpsURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: { $0.isWhitespace }),
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil,
              !isPlaceholderHost(host),
              let url = components.url else {
            return nil
        }
        return url
    }

    /// Domains reserved for examples (RFC 2606): the default of the build setting and the
    /// `.example` top-level domain used in `Config/Local.xcconfig.example`.
    private static let placeholderDomains = ["example.com", "example.org", "example.net", "example"]

    private static func isPlaceholderHost(_ host: String) -> Bool {
        placeholderDomains.contains { host == $0 || host.hasSuffix(".\($0)") }
    }
}

/// Short privacy texts shown in the app itself (Phase 7.2).
public enum PrivacyNotes {
    /// Shown in Settings, About, when the build has no privacy policy link.
    public static let summary =
        "ScanSpace has no account, no advertising and no analytics. What you scan and plan stays on this "
        + "iPhone. Data leaves the device only when you use the optional AI features, and only after you "
        + "allowed it. Photos, camera images and 3D scans are never sent."

    /// Shown in Settings, About, and where room sizes and areas are first shown.
    public static let measurementsAreApproximate =
        "Measurements are approximate. Check important sizes with a tape measure."
}
