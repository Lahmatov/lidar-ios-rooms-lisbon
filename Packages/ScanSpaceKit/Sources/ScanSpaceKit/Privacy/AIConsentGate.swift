import Foundation

/// The one place that decides whether data may be sent to the AI provider (Phase 7.2,
/// ADR 0004).
///
/// - `ClaudeClient` calls `requireConsent()` before every HTTP request, so no caller of
///   the Claude API can skip the check: without a consent for the current text the
///   request never reaches the transport and `ClaudeError.consentRequired` is thrown.
/// - The view models of the two AI features ask the same gate before they start an
///   action (`isGranted`), so the consent window appears before anything else happens,
///   and they write the user's answer through it (`grant()`, `decline()`).
///
/// The gate holds no state: every call reads or writes the `SettingsStore`, so a consent
/// withdrawn in Settings counts for the very next request. A request that is already
/// on the wire may finish.
public struct AIConsentGate: Sendable {
    private let settingsStore: any SettingsStore
    private let now: @Sendable () -> Date

    /// - Parameter now: the clock for the date of a grant (fixed in tests).
    public init(settingsStore: any SettingsStore, now: @escaping @Sendable () -> Date = { Date() }) {
        self.settingsStore = settingsStore
        self.now = now
    }

    /// The stored answer.
    public var consent: AIDataSharingConsent {
        settingsStore.loadAIDataSharingConsent()
    }

    /// `true` when the user allowed data sharing for the current consent text.
    public var isGranted: Bool {
        consent.isGranted
    }

    /// - Throws: `ClaudeError.consentRequired` unless `isGranted`.
    public func requireConsent() throws {
        guard isGranted else { throw ClaudeError.consentRequired }
    }

    /// "Allow" in the consent window, or "Allow" in Settings: stores a consent for the
    /// current text with the current date.
    public func grant() {
        settingsStore.saveAIDataSharingConsent(.grant(at: now()))
    }

    /// "Not now" in the consent window, or "Withdraw" in Settings: stores `declined`.
    /// The next AI action asks again; nothing asks before that.
    public func decline() {
        settingsStore.saveAIDataSharingConsent(.declined)
    }
}

/// A view model that starts AI requests and therefore may have to ask for consent first.
/// Adopted by `LayoutAssistantViewModel`, `IKEAImportViewModel` and, for "Review and
/// Allow…" in Settings, `SettingsViewModel`; the app shows one consent window for any of
/// them.
///
/// Contract:
/// - An AI action that is started without a granted consent does nothing except set
///   `isAwaitingAIConsent` to `true`: no chat message, no loading state, no call to the
///   service.
/// - `allowAIDataSharing()` stores the consent, clears the flag and carries on with the
///   action that asked.
/// - `declineAIDataSharing()` stores "declined", clears the flag and drops the pending
///   action. The window appears again only when the user starts an AI action again.
/// - Both calls do nothing while `isAwaitingAIConsent` is `false`, so a late or repeated
///   call (a dialog dismissed twice) can never change a stored answer.
///
/// `Sendable` on purpose: every adopter is a main-actor class, and the app's generic
/// consent dialog captures the model in `Binding` closures, which are `@Sendable`.
@MainActor
public protocol AIConsentRequesting: AnyObject, Sendable {
    /// `true` while an AI action waits for the user's answer in the consent window.
    var isAwaitingAIConsent: Bool { get }
    /// The user chose "Allow".
    func allowAIDataSharing()
    /// The user chose "Not now" or closed the window.
    func declineAIDataSharing()
}
