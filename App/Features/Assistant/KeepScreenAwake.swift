import SwiftUI
import UIKit

/// Stops auto-lock while `isNeeded` is `true` and the view is on screen.
///
/// An AI request is one non-streaming HTTP call that can take minutes. With the screen
/// locked iOS suspends the app and the connection is dropped, so the paid answer is lost.
private struct KeepScreenAwake: ViewModifier {
    /// Read here, not in the caller's `body`, so a progress step re-evaluates only this.
    let isNeeded: @MainActor () -> Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: isNeeded(), initial: true) { _, isNeededNow in
                UIApplication.shared.isIdleTimerDisabled = isNeededNow
            }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

extension View {
    /// Apply it outside the `NavigationStack` of a sheet: a pushed screen must not end it.
    func keepsScreenAwake(while isNeeded: @escaping @MainActor () -> Bool) -> some View {
        modifier(KeepScreenAwake(isNeeded: isNeeded))
    }
}
