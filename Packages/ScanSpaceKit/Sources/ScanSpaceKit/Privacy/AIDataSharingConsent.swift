import Foundation

/// The user's answer to "may the optional AI features send data to the AI provider?"
/// (Phase 7.2, App Store Review Guidelines 5.1.2(i) and 5.1.1(ii), ADR 0004).
///
/// One answer covers both AI features (the layout assistant and "add product by link"),
/// so the consent window always describes both (`AIDataSharingDisclosure`).
///
/// The answer is not a secret and lives in `UserDefaults` through `SettingsStore`
/// (`loadAIDataSharingConsent()` / `saveAIDataSharingConsent(_:)`). It is deliberately
/// not a field of `AppSettings`: `SettingsStore.save(_:)` never touches it, so a stale
/// copy of the settings can neither grant nor withdraw consent.
public enum AIDataSharingConsent: Equatable, Sendable {
    /// The consent window was never answered.
    case notAsked
    /// The user chose "Allow" for the consent text with this `version`, at `date`.
    case granted(version: Int, date: Date)
    /// The user chose "Not now" in the consent window or withdrew consent in Settings.
    case declined

    /// Version of the consent text in `AIDataSharingDisclosure`. Raise it whenever that
    /// text changes in meaning (another provider, another kind of data): a consent
    /// granted for an older version no longer counts, so the window is shown again.
    public static let currentTextVersion = 1

    /// A consent for the current text, given at `date` (cut to whole seconds, so the
    /// stored value reads back equal).
    public static func grant(at date: Date) -> AIDataSharingConsent {
        let wholeSeconds = date.timeIntervalSinceReferenceDate.rounded(.down)
        return .granted(version: currentTextVersion, date: Date(timeIntervalSinceReferenceDate: wholeSeconds))
    }

    /// `true` only for a consent granted for exactly the text with `version`.
    public func isGranted(forTextVersion version: Int) -> Bool {
        if case .granted(let grantedVersion, _) = self {
            return grantedVersion == version
        }
        return false
    }

    /// `true` when requests to the AI provider are allowed right now.
    public var isGranted: Bool {
        isGranted(forTextVersion: Self.currentTextVersion)
    }

    /// `true` for a consent that was granted for another version of the text: the user
    /// is asked again before the next request.
    public var isOutdated: Bool {
        if case .granted = self {
            return !isGranted
        }
        return false
    }

    /// When the consent was granted; `nil` unless `granted`.
    public var grantDate: Date? {
        if case .granted(_, let date) = self {
            return date
        }
        return nil
    }
}

// MARK: - Storage form

extension AIDataSharingConsent: Codable {
    private enum CodingKeys: String, CodingKey {
        case state, version, date
    }

    private enum StoredState: String, Codable {
        case notAsked, granted, declined
    }

    /// Tolerant and fail-closed: anything unreadable (an unknown state, a grant without
    /// its version or date) reads as `notAsked`, so the user is asked again and nothing
    /// is sent on the strength of a damaged value.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let state = (try? container.decode(StoredState.self, forKey: .state)) ?? .notAsked
        switch state {
        case .notAsked:
            self = .notAsked
        case .declined:
            self = .declined
        case .granted:
            let version = try? container.decode(Int.self, forKey: .version)
            let seconds = try? container.decode(Double.self, forKey: .date)
            if let version, let seconds, seconds.isFinite {
                self = .granted(version: version, date: Date(timeIntervalSinceReferenceDate: seconds))
            } else {
                self = .notAsked
            }
        }
    }

    /// `{"state": "granted", "version": 1, "date": <seconds since the reference date>}`;
    /// the other states store only `state`.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .notAsked:
            try container.encode(StoredState.notAsked, forKey: .state)
        case .declined:
            try container.encode(StoredState.declined, forKey: .state)
        case .granted(let version, let date):
            try container.encode(StoredState.granted, forKey: .state)
            try container.encode(version, forKey: .version)
            try container.encode(date.timeIntervalSinceReferenceDate, forKey: .date)
        }
    }
}
