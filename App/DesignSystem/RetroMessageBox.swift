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

/// An original message-box icon drawn in code: a navy disc with "i", a yellow triangle
/// with "!", a red disc with a cross, a white disc with "?". Each has its own outline
/// shape and glyph.
struct RetroMessageIcon: View {
    let kind: RetroMessageKind

    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 36

    var body: some View {
        ZStack {
            switch kind {
            case .info:
                Circle().fill(Color(retro: RetroPalette.iconInfo))
                glyph("i", color: RetroColor.highlight)
            case .warning:
                RetroTriangle().fill(Color(retro: RetroPalette.iconWarning))
                RetroTriangle().stroke(RetroColor.darkShadow, lineWidth: 1.5)
                glyph("!", color: RetroColor.text).offset(y: side * 0.1)
            case .error:
                Circle().fill(Color(retro: RetroPalette.iconError))
                Image(systemName: "xmark")
                    .font(.system(size: side * 0.45, weight: .heavy))
                    .foregroundStyle(RetroColor.highlight)
            case .question:
                Circle().fill(RetroColor.highlight)
                Circle().strokeBorder(RetroColor.darkShadow, lineWidth: 1.5)
                glyph("?", color: Color(retro: RetroPalette.iconInfo))
            }
        }
        .frame(width: side, height: side)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.accessibilityLabel)
    }

    private func glyph(_ character: String, color: Color) -> some View {
        Text(character)
            .font(.system(size: side * 0.62, weight: .bold, design: .serif))
            .foregroundStyle(color)
    }
}

/// An upward triangle filling its frame.
struct RetroTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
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
        RetroWindow(title, onClose: closeAction) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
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
        .frame(maxWidth: 420)
        .padding(16)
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
    /// Presents `content` as a modal dialog centred over the screen (a full-screen cover
    /// with a clear background, so VoiceOver focus is trapped as in a system alert).
    /// The content is usually a `RetroWindow`.
    func retroDialog<DialogContent: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> DialogContent
    ) -> some View {
        fullScreenCover(isPresented: isPresented) {
            ZStack {
                // No dimming layer: the classic look has none, and it keeps the cover free
                // of translucency. The cover itself blocks touches on the screen below.
                Color.clear.ignoresSafeArea()
                content()
            }
            .presentationBackground(.clear)
            .tint(RetroColor.accent)
        }
        // NOTE: Disables the cover's slide-up so the box simply appears. If a device
        // still animates it, the system animation is acceptable (verify on device).
        .transaction(value: isPresented.wrappedValue) { transaction in
            transaction.disablesAnimations = true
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
                onDismiss: { isPresented.wrappedValue = false }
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
