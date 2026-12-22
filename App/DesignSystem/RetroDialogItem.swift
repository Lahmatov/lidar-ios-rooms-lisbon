import SwiftUI

extension View {
    /// Like `retroDialog(isPresented:)`, driven by an optional item: one dialog slot for
    /// several message boxes, so a screen never stacks several full-screen covers.
    ///
    /// ```swift
    /// .retroDialog(item: $confirmation) { kind in
    ///     RetroMessageBox(title: kind.title, message: nil, kind: .warning, actions: …, onDismiss: { confirmation = nil })
    /// }
    /// ```
    func retroDialog<Item: Identifiable, DialogContent: View>(
        item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> DialogContent
    ) -> some View {
        fullScreenCover(item: item) { value in
            ZStack {
                Color.clear.ignoresSafeArea()
                content(value)
            }
            .presentationBackground(.clear)
            .tint(RetroColor.accent)
        }
        // NOTE: See `retroDialog(isPresented:)`: no slide-up animation where the system allows.
        .transaction(value: item.wrappedValue?.id) { transaction in
            transaction.disablesAnimations = true
        }
    }
}
