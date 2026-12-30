import Foundation

/// The consent step in front of every request (Phase 7.2, ADR 0004). Without a granted
/// consent `send()` and `critique()` only remember the action and raise the flag; the
/// chat, the draft and the phase stay as they were.
extension LayoutAssistantViewModel: AIConsentRequesting {
    func askForConsent(before action: PendingConsentAction) {
        pendingConsentAction = action
        isAwaitingAIConsent = true
    }

    /// "Allow": stores the consent and carries on with the action that asked. The action
    /// re-checks its own guards.
    public func allowAIDataSharing() {
        guard isAwaitingAIConsent else { return }
        consentGate.grant()
        isAwaitingAIConsent = false
        let action = pendingConsentAction
        pendingConsentAction = nil
        switch action {
        case .send: send()
        case .critique: critique()
        case nil: break
        }
    }

    /// "Not now": stores "declined" and drops the action.
    public func declineAIDataSharing() {
        guard isAwaitingAIConsent else { return }
        consentGate.decline()
        isAwaitingAIConsent = false
        pendingConsentAction = nil
    }
}
