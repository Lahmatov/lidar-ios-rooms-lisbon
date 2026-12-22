import SwiftUI
import ScanSpaceKit

/// The four message-box icons.
enum RetroMessageKind: Sendable {
    case info
    case warning
    case error
    case question

    /// What VoiceOver reads for the icon, so severity never depends on colour or shape alone.
    var accessibilityLabel: String {
        switch self {
        case .info: "Information"
        case .warning: "Warning"
        case .error: "Error"
        case .question: "Question"
        }
    }
}

/// An original message-box icon: a 16 x 16 pixel icon (`RetroPixelIcon`: a navy disc with
/// "i", a yellow triangle with "!", a red disc with a cross, a white disc with "?") drawn at
/// 32 pt by `RetroPixelIconView`. Each has its own outline shape and glyph; VoiceOver reads
/// the kind's name.
struct RetroMessageIcon: View {
    let kind: RetroMessageKind

    @ScaledMetric(relativeTo: .body) private var side: CGFloat = RetroMetrics.largeIconSide

    var body: some View {
        RetroPixelIconView(icon: kind.pixelIcon, side: side)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(kind.accessibilityLabel)
    }
}

extension RetroMessageKind {
    /// The icon artwork of the kind.
    var pixelIcon: RetroPixelIcon {
        switch self {
        case .info: RetroPixelIcon.info
        case .warning: RetroPixelIcon.warning
        case .error: RetroPixelIcon.error
        case .question: RetroPixelIcon.question
        }
    }
}

/// One button of a message box.
struct RetroMessageBoxAction: Identifiable {
    enum Role: Sendable {
        case normal
        /// Drawn with the default-button outline.
        case defaultAction
        /// Also run by the title bar's close button.
        case cancel
        /// Deletes or discards; VoiceOver hears the title, which must say so.
        case destructive
    }

    let title: String
    let role: Role
    let action: () -> Void

    /// Titles are unique within one box, so the title is the identity.
    var id: String { title }

    init(_ title: String, role: Role = .normal, action: @escaping () -> Void = {}) {
        self.title = title
        self.role = role
        self.action = action
    }
}

/// Runs `body` without any animation: a state change inside it (a presentation, a dismissal)
/// happens in one frame. Message boxes appear and disappear this way.
func retroPerformInstantly(_ body: () -> Void) {
    var transaction = Transaction(animation: nil)
    transaction.disablesAnimations = true
    withTransaction(transaction, body)
}

/// A message box: a `RetroWindow` with an icon, a message and a row of buttons (stacked
/// when they do not fit). Replaces alerts and confirmation dialogs.
struct RetroMessageBox: View {
    let title: String
    let message: String?
    let kind: RetroMessageKind
    let actions: [RetroMessageBoxAction]
    /// Called after any button ran its action (the presenter hides the box here).
    let onDismiss: () -> Void

    var body: some View {
        RetroWindow(title, onClose: closeAction, focusesTitle: true) {
            VStack(alignment: .leading, spacing: RetroMetrics.spacingLarge) {
                HStack(alignment: .top, spacing: RetroMetrics.spacingLarge) {
                    RetroMessageIcon(kind: kind)
                    if let message {
                        Text(message)
                            .font(.retroBody)
                            .foregroundStyle(RetroColor.text)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: RetroMetrics.spacing) {
                        Spacer(minLength: 0)
                        buttons(fillWidth: false)
                    }
                    VStack(spacing: RetroMetrics.spacing) {
                        buttons(fillWidth: true)
                    }
                }
            }
        }
        .frame(maxWidth: RetroMetrics.dialogMaxWidth)
        .padding(RetroMetrics.screenMargin)
        // A modal: VoiceOver stays inside the box, as in a system alert.
        .accessibilityAddTraits(.isModal)
    }

    /// The close button runs the cancel action; a box without one has no close button,
    /// so the user must choose.
    private var closeAction: (() -> Void)? {
        guard let cancel = actions.first(where: { $0.role == .cancel }) else { return nil }
        return { run(cancel) }
    }

    private func buttons(fillWidth: Bool) -> some View {
        ForEach(actions) { action in
            Button(action.title) { run(action) }
                .buttonStyle(.retro(action.role == .defaultAction ? .defaultAction : .normal, fillsWidth: fillWidth))
        }
    }

    private func run(_ action: RetroMessageBoxAction) {
        action.action()
        onDismiss()
    }
}

extension View {
    /// Presents `content` as a modal dialog centred over the screen: a full-screen cover
    /// that appears and disappears instantly (no slide, no fade), with a plain 50 % black
    /// dimming colour behind the box. The dimming is the cover's translucent
    /// `presentationBackground` colour, so it costs no blur and no material; it is not a
    /// view, so there is nothing for VoiceOver to land on. The content is usually a
    /// `RetroWindow`; the cover blocks touches on the screen below.
    ///
    /// Nothing here animates, so Reduce Motion needs no special case.
    ///
    /// To close it from your own button, use `retroPerformInstantly { isPresented = false }`.
    // NOTE: A translucent `presentationBackground` on a full-screen cover shows the
    // presenter through it from iOS 16.4 as far as known (the clear background used before
    // relies on the same). If a device shows black or the system background instead, put
    // `RetroColor.desktop`-style opaque fill back here. Also verify on a device that the
    // cover really appears without the slide-up (the transaction below is the known way).
    func retroDialog<DialogContent: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> DialogContent
    ) -> some View {
        fullScreenCover(isPresented: isPresented) {
            ZStack {
                Color.clear.ignoresSafeArea()
                content()
            }
            .presentationBackground(Color.black.opacity(RetroMetrics.dimOpacity))
            .tint(RetroColor.accent)
        }
        .transaction(value: isPresented.wrappedValue) { transaction in
            transaction.disablesAnimations = true
            transaction.animation = nil
        }
    }

    /// A message box in place of `alert` / `confirmationDialog`.
    ///
    /// ```swift
    /// .retroMessageBox("Delete this scan?", isPresented: $confirming, kind: .warning, message: text, actions: [
    ///     RetroMessageBoxAction("Delete", role: .destructive) { viewModel.delete(scan) },
    ///     RetroMessageBoxAction("Cancel", role: .cancel),
    /// ])
    /// ```
    func retroMessageBox(
        _ title: String,
        isPresented: Binding<Bool>,
        kind: RetroMessageKind = .info,
        message: String? = nil,
        actions: [RetroMessageBoxAction]
    ) -> some View {
        retroDialog(isPresented: isPresented) {
            RetroMessageBox(
                title: title,
                message: message,
                kind: kind,
                actions: actions.isEmpty ? [RetroMessageBoxAction("OK", role: .defaultAction)] : actions,
                onDismiss: { retroPerformInstantly { isPresented.wrappedValue = false } }
            )
        }
    }
}

#Preview("Message boxes") {
    VStack(spacing: 0) {
        RetroMessageBox(
            title: "Delete this scan?",
            message: "\"Mug\" will be deleted, including its photos and 3D model. This can't be undone.",
            kind: .warning,
            actions: [
                RetroMessageBoxAction("Delete", role: .destructive),
                RetroMessageBoxAction("Cancel", role: .cancel),
            ],
            onDismiss: {}
        )
        RetroMessageBox(
            title: "Something went wrong",
            message: "The floor plan could not be opened.",
            kind: .error,
            actions: [RetroMessageBoxAction("OK", role: .defaultAction)],
            onDismiss: {}
        )
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(RetroColor.desktop)
}
