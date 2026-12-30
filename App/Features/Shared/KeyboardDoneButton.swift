import SwiftUI
import UIKit

/// Number pads have no return key, so a form with number fields needs another way to put
/// the keyboard away besides dragging the content.
@MainActor
enum KeyboardDismissal {
    /// Asks the current first responder to resign, which hides the keyboard.
    static func dismiss() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

extension View {
    /// A "Done" button on the bar above the keyboard that hides the keyboard.
    func keyboardDoneButton() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { KeyboardDismissal.dismiss() }
                    .buttonStyle(.retro(.toolbar))
            }
        }
    }
}
