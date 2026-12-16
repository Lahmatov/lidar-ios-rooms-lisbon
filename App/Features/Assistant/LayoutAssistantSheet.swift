import SwiftUI
import ScanSpaceKit

/// The AI layout assistant: a chat with Claude about the room. The user describes what
/// they want (or asks for a critique), Claude proposes a layout that the app checks, and
/// the proposal opens in `LayoutProposalPreviewScreen`. Has its own `NavigationStack`;
/// presented as a sheet from the room detail screen.
///
/// Phase 7.1: one title bar, the system navigation bar restyled by `retroScreen()` (navy,
/// the room name as the title, a Close button on the right); the window title bar it
/// replaces is gone, so there are never two. The chat fills the page; the progress line,
/// the review button and the composer sit in a bottom safe-area inset, so they stay above
/// the keyboard and the home indicator and the chat shrinks instead of being covered.
/// Focusing the text field scrolls the chat to the newest message, and dragging the chat
/// dismisses the keyboard. The message list reads only the messages (one `scrollTo` per
/// new message, no identity resets), the progress line only the phase, so a progress
/// update never re-evaluates the list.
struct LayoutAssistantSheet: View {
    @Bindable var model: LayoutAssistantViewModel
    let plan: FloorPlan
    let unit: LengthUnit
    let catalogDirectory: URL?
    let scanName: String

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isComposerFocused: Bool
    /// Raised when the text field gets focus; the chat scrolls to its end.
    @State private var focusScrollToken = 0

    var body: some View {
        NavigationStack {
            AssistantMessageList(model: model, scrollToken: focusScrollToken)
                .padding(.horizontal, RetroMetrics.windowPadding)
                .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
                .retroScreen()
                .navigationTitle(AssistantSheetText.windowTitle(scanName: scanName))
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        RetroBarButton("Close") { dismiss() }
                    }
                }
                .onChange(of: isComposerFocused) { _, focused in
                    if focused { focusScrollToken += 1 }
                }
                .aiConsentDialog(for: model)
        }
        .retroNavigationContainer()
        .presentationDetents([.medium, .large])
        .retroSheet()
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            RetroDivider()
            VStack(spacing: RetroMetrics.spacing) {
                AssistantProgressLine(model: model)
                AssistantReviewButton(
                    model: model,
                    plan: plan,
                    unit: unit,
                    catalogDirectory: catalogDirectory,
                    scanName: scanName
                )
                AssistantComposer(model: model, isInputFocused: $isComposerFocused)
            }
            .padding(RetroMetrics.windowPadding)
        }
        .background(RetroColor.face)
    }
}

/// Texts of the assistant sheet.
enum AssistantSheetText {
    /// "Living room - AI assistant": the room first, like a document window.
    static func windowTitle(scanName: String) -> String {
        let trimmed = scanName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "AI assistant" : "\(trimmed) - AI assistant"
    }
}

// MARK: - Messages

/// The chat. Reads only `model.messages`; scrolls to the end once per new message.
private struct AssistantMessageList: View {
    let model: LayoutAssistantViewModel
    /// Changes when the chat must scroll to its end without a new message (the keyboard
    /// came up and the visible part shrank).
    let scrollToken: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let bottomID = "assistant.bottom"
    /// Short and linear (no spring); none with Reduce Motion.
    private static let scrollDuration: Double = 0.15

    var body: some View {
        let messages = model.messages
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                    if messages.isEmpty {
                        AssistantIntroduction()
                    }
                    ForEach(messages) { message in
                        AssistantMessageRow(message: message)
                            .equatable()
                    }
                    Color.clear
                        .frame(height: 1)
                        .id(Self.bottomID)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, RetroMetrics.spacingSmall)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: messages.count) { _, _ in scrollToEnd(proxy) }
            .onChange(of: scrollToken) { _, _ in scrollToEnd(proxy) }
        }
        .onChange(of: messages.last) { _, last in AssistantAnnouncer.announce(last) }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        if reduceMotion {
            proxy.scrollTo(Self.bottomID, anchor: .bottom)
        } else {
            withAnimation(.linear(duration: Self.scrollDuration)) {
                proxy.scrollTo(Self.bottomID, anchor: .bottom)
            }
        }
    }
}

private struct AssistantIntroduction: View {
    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.insetPadding) {
            Label("Describe how you want to use the room", systemImage: "sparkles")
                .font(.retroCaption)
            Text("For example: “A bedroom with a double bed and a desk by the window.” Claude proposes a layout from your catalog, and the app checks it before you see it.")
                .font(.retroSmall)
                .fixedSize(horizontal: false, vertical: true)
            Text(SettingsPrivacyText.optionalNote)
                .font(.retroSmall)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(RetroColor.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .retroInsetPanel(fill: RetroColor.window, padding: RetroMetrics.windowPadding)
        .accessibilityElement(children: .combine)
    }
}

/// Tells VoiceOver when a proposal, a critique or a problem arrives.
@MainActor
enum AssistantAnnouncer {
    static func announce(_ message: LayoutAssistantMessage?) {
        guard let text = announcement(for: message) else { return }
        AccessibilityNotification.Announcement(text).post()
    }

    static func announcement(for message: LayoutAssistantMessage?) -> String? {
        guard let message, message.role == .assistant else { return nil }
        switch message.kind {
        case .proposal: return "Proposal ready. Choose Review proposal."
        case .critique: return "Critique ready."
        case .failure: return "Problem: \(message.text)"
        case .request, .notice: return nil
        }
    }
}

// MARK: - Progress

/// The running request: its status line, a busy bar and Cancel. Reads only the phase.
private struct AssistantProgressLine: View {
    let model: LayoutAssistantViewModel

    var body: some View {
        let phase = model.phase
        // A stack that always exists, so the change handler below sees the first step.
        VStack(spacing: 0) {
            if let progress = phase.progress {
                VStack(alignment: .leading, spacing: RetroMetrics.insetPadding) {
                    Text(verbatim: progress.statusText)
                        .font(.retroBody)
                        .foregroundStyle(RetroColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: RetroMetrics.spacing) {
                        RetroProgressBar(fraction: nil)
                        Button("Cancel") { model.cancel() }
                            .buttonStyle(.retro)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .retroRaisedPanel(padding: RetroMetrics.insetPadding)
                .accessibilityElement(children: .contain)
            }
        }
        .onChange(of: phase) { old, new in
            // Polite: only when the assistant starts working, not on every step.
            if !old.isWorking, let text = new.progress?.statusText {
                AccessibilityNotification.Announcement(text).post()
            }
        }
    }
}

// MARK: - Review

/// "Review proposal", only while a proposal waits for a decision.
private struct AssistantReviewButton: View {
    let model: LayoutAssistantViewModel
    let plan: FloorPlan
    let unit: LengthUnit
    let catalogDirectory: URL?
    let scanName: String

    var body: some View {
        if model.preview != nil {
            NavigationLink {
                LayoutProposalPreviewScreen(
                    model: model,
                    plan: plan,
                    unit: unit,
                    catalogDirectory: catalogDirectory,
                    scanName: scanName
                )
            } label: {
                Label("Review Proposal", systemImage: "rectangle.and.text.magnifyingglass")
            }
            .buttonStyle(.retro(.defaultAction, fillsWidth: true))
            .accessibilityHint("Shows the proposed layout with its checks. Nothing is saved yet.")
        }
    }
}

// MARK: - Composer

/// The text field, the request problem and Send / Critique. Typing re-evaluates only this.
private struct AssistantComposer: View {
    @Bindable var model: LayoutAssistantViewModel
    /// Owned by the sheet, which scrolls the chat when the field gets focus.
    var isInputFocused: FocusState<Bool>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            TextField("What should the room be used for?", text: $model.draftText, axis: .vertical)
                .lineLimit(1...5)
                .focused(isInputFocused)
                .disabled(model.isWorking)
                .padding(.vertical, RetroMetrics.insetPadding)
                .retroTextField()
            if let problem = model.requestProblem {
                Label(problem, systemImage: "exclamationmark.circle")
                    .font(.retroSmall)
                    .foregroundStyle(RetroColor.errorText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RetroMetrics.spacing) { buttons }
                VStack(spacing: RetroMetrics.spacing) { buttons }
            }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        Button {
            isInputFocused.wrappedValue = false
            model.send()
        } label: {
            Label("Send", systemImage: "paperplane.fill")
        }
        .buttonStyle(.retro(.defaultAction, fillsWidth: true))
        .disabled(!model.canSend)

        Button {
            isInputFocused.wrappedValue = false
            model.critique()
        } label: {
            Label("Critique My Layout", systemImage: "checkmark.bubble")
        }
        .buttonStyle(.retro(.normal, fillsWidth: true))
        .disabled(!model.canCritique)
    }
}
