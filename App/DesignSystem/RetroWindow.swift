import SwiftUI
import ScanSpaceKit

/// A window: grey body in a raised frame under a title bar with a navy gradient and a bold
/// white title. Use it for sheets, dialogs, floating panels and tool windows. A pushed
/// screen does not use it: it keeps the system navigation bar, restyled as the same navy
/// title bar by `retroScreen()` and `RetroNavigationBarAppearance` (Phase 7.1).
///
/// The close and help buttons appear only when they have an action.
struct RetroWindow<Content: View>: View {
    private let title: String
    private let isActive: Bool
    private let contentPadding: CGFloat
    private let onHelp: (() -> Void)?
    private let onClose: (() -> Void)?
    private let focusesTitle: Bool
    private let content: Content

    init(
        _ title: String,
        isActive: Bool = true,
        contentPadding: CGFloat = RetroMetrics.windowPadding,
        onHelp: (() -> Void)? = nil,
        onClose: (() -> Void)? = nil,
        focusesTitle: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.isActive = isActive
        self.contentPadding = contentPadding
        self.onHelp = onHelp
        self.onClose = onClose
        self.focusesTitle = focusesTitle
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            RetroTitleBar(title: title, isActive: isActive, onHelp: onHelp, onClose: onClose, focusesTitle: focusesTitle)
            content
                .padding(contentPadding)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        // Two bevel lines plus one line of face colour around the title bar.
        .padding(retroBorderWidth(.window) + RetroMetrics.lineWidth)
        .retroBevel(.window, fill: RetroColor.face)
        .foregroundStyle(RetroColor.text)
    }
}

/// The title bar on its own, for layouts that place the window body themselves.
struct RetroTitleBar: View {
    let title: String
    var isActive: Bool
    var onHelp: (() -> Void)?
    var onClose: (() -> Void)?
    /// Moves the VoiceOver cursor to the title when the bar appears (message boxes).
    var focusesTitle: Bool

    @AccessibilityFocusState private var isTitleFocused: Bool

    // Explicit: a private property would make the memberwise initialiser private.
    init(
        title: String,
        isActive: Bool = true,
        onHelp: (() -> Void)? = nil,
        onClose: (() -> Void)? = nil,
        focusesTitle: Bool = false
    ) {
        self.title = title
        self.isActive = isActive
        self.onHelp = onHelp
        self.onClose = onClose
        self.focusesTitle = focusesTitle
    }

    var body: some View {
        HStack(spacing: RetroMetrics.spacingTight) {
            Text(title)
                .font(.retroTitle)
                .foregroundStyle(RetroColor.titleText)
                // Never cut off: a long title wraps onto as many lines as it needs.
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($isTitleFocused)
                .padding(.vertical, RetroMetrics.spacingSmall)
            Spacer(minLength: RetroMetrics.spacingSmall)
            if let onHelp {
                Button(action: onHelp) {
                    Image(systemName: "questionmark").font(.caption.weight(.heavy))
                }
                .buttonStyle(.retro(.titleBar))
                .accessibilityLabel("Help")
            }
            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.caption.weight(.heavy))
                }
                .buttonStyle(.retro(.titleBar))
                .accessibilityLabel("Close")
            }
        }
        .padding(.leading, RetroMetrics.insetPadding)
        .padding(.trailing, RetroMetrics.spacingTight)
        .background(RetroColor.titleBarGradient(isActive: isActive))
        .task {
            guard focusesTitle else { return }
            // The cover is on screen after this yield; focus set earlier is lost.
            await Task.yield()
            isTitleFocused = true
        }
    }
}

#Preview("Window") {
    RetroWindow("Properties", onHelp: {}, onClose: {}) {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            Text("A window body on the face colour.").font(.retroBody)
            HStack {
                Button("OK") {}.buttonStyle(.retroDefault)
                Button("Cancel") {}.buttonStyle(.retro)
                Button("Apply") {}.buttonStyle(.retro).disabled(true)
            }
        }
    }
    .padding()
    .background(RetroColor.desktop)
}
