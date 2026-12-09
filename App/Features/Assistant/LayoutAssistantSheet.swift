import SwiftUI
import ScanSpaceKit

/// The AI layout assistant: a chat with Claude about the room. The user describes what
/// they want (or asks for a critique), Claude proposes a layout that the app checks, and
/// the proposal opens in `LayoutProposalPreviewScreen`. Has its own `NavigationStack`;
/// presented as a sheet from the room detail screen.
///
/// Phase 7: a `RetroWindow` titled with the room name (its close button dismisses the
/// sheet). The chat, the progress line, the review button and the composer are separate
/// views: the message list reads only the messages (one `scrollTo` per new message, no
/// identity resets), the progress line only the phase, so a progress update never
/// re-evaluates the list.
struct LayoutAssistantSheet: View {
    @Bindable var model: LayoutAssistantViewModel
    let plan: FloorPlan
    let unit: LengthUnit
    let catalogDirectory: URL?
    let scanName: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            RetroWindow(AssistantSheetText.windowTitle(scanName: scanName), onClose: { dismiss() }) {
                VStack(spacing: RetroMetrics.spacing) {
                    AssistantMessageList(model: model)
                    AssistantProgressLine(model: model)
                    AssistantReviewButton(
                        model: model,
                        plan: plan,
                        unit: unit,
                        catalogDirectory: catalogDirectory,
                        scanName: scanName
                    )
                    AssistantComposer(model: model)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .background(RetroColor.face)
            // The window's title bar is this page's title; pushed pages keep the system bar.
            .toolbar(.hidden, for: .navigationBar)
        }
        .presentationDetents([.medium, .large])
        .retroSheet()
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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let bottomID = "assistant.bottom"
    /// Short and linear (no spring); none with Reduce Motion.
    private static let scrollDuration: Double = 0.15

    var body: some View {
        let messages = model.messages
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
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
                .padding(.vertical, 4)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: messages.count) { _, _ in scrollToEnd(proxy) }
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
        VStack(alignment: .leading, spacing: 6) {
            Label("Describe how you want to use the room", systemImage: "sparkles")
                .font(.retroCaption)
            Text("For example: “A bedroom with a double bed and a desk by the window.” Claude proposes a layout from your catalog, and the app checks it before you see it.")
                .font(.retroSmall)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(RetroColor.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .retroInsetPanel(fill: RetroColor.window, padding: 8)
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
                VStack(alignment: .leading, spacing: 6) {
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
                .retroRaisedPanel(padding: 6)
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
                Label("Review proposal", systemImage: "rectangle.and.text.magnifyingglass")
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

    @FocusState private var isInputFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            TextField("What should the room be used for?", text: $model.draftText, axis: .vertical)
                .lineLimit(1...5)
                .focused($isInputFocused)
                .disabled(model.isWorking)
                .padding(.vertical, 6)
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
            isInputFocused = false
            model.send()
        } label: {
            Label("Send", systemImage: "paperplane.fill")
        }
        .buttonStyle(.retro(.defaultAction, fillsWidth: true))
        .disabled(!model.canSend)

        Button {
            isInputFocused = false
            model.critique()
        } label: {
            Label("Critique my layout", systemImage: "checkmark.bubble")
        }
        .buttonStyle(.retro(.normal, fillsWidth: true))
        .disabled(!model.canCritique)
    }
}
