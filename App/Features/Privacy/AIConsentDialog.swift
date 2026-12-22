import SwiftUI
import ScanSpaceKit

/// Presents the consent window while `model.isAwaitingAIConsent` is true. Allow and
/// Not now call the model, which clears the flag, so the dialog closes by itself.
struct AIConsentDialog<Model: AIConsentRequesting>: ViewModifier {
    let model: Model

    @MainActor
    func body(content: Content) -> some View {
        // Read first so Observation tracks the flag.
        let isAwaiting = model.isAwaitingAIConsent
        // Decline is a no-op unless awaiting, so a late setter call cannot undo an Allow.
        let isPresented = Binding(
            get: { isAwaiting },
            set: { shown in
                if !shown { model.declineAIDataSharing() }
            }
        )
        return content.retroDialog(isPresented: isPresented) {
            AIConsentWindow(
                onAllow: { retroPerformInstantly { model.allowAIDataSharing() } },
                onDecline: { retroPerformInstantly { model.declineAIDataSharing() } }
            )
        }
    }
}

extension View {
    /// Asks for permission to send data to the AI service when `model` is waiting for it.
    func aiConsentDialog<Model: AIConsentRequesting>(for model: Model) -> some View {
        modifier(AIConsentDialog(model: model))
    }
}
