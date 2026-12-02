import SwiftUI
import ScanSpaceKit

/// The AI layout assistant: a chat with Claude about the room. The user describes what
/// they want (or asks for a critique), Claude proposes a layout that the app checks, and
/// the proposal opens in `LayoutProposalPreviewScreen`. Has its own `NavigationStack`;
/// presented as a sheet from the room detail screen.
struct LayoutAssistantSheet: View {
    @Bindable var model: LayoutAssistantViewModel
    let plan: FloorPlan
    let unit: LengthUnit
    let catalogDirectory: URL?
    let scanName: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isInputFocused: Bool

    private static let bottomID = "assistant.bottom"

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                messageList
                Divider()
                composer
            }
            .navigationTitle("AI assistant")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: model.messages.last) { _, last in announce(last) }
            .onChange(of: model.phase) { old, new in
                // Polite: only when the assistant starts working, not on every tick.
                if !old.isWorking, let text = new.progress?.statusText {
                    AccessibilityNotification.Announcement(text).post()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: Messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if model.messages.isEmpty {
                        introduction
                    }
                    ForEach(model.messages) { message in
                        AssistantMessageRow(message: message)
                    }
                    if let progress = model.phase.progress {
                        progressRow(progress)
                    }
                    if model.preview != nil {
                        reviewLink
                    }
                    Color.clear.frame(height: 1).id(Self.bottomID)
                }
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: model.messages.count) { scrollToEnd(proxy) }
            .onChange(of: model.phase) { scrollToEnd(proxy) }
            .onChange(of: model.preview == nil) { scrollToEnd(proxy) }
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Describe how you want to use the room", systemImage: "sparkles")
                .font(.headline)
            Text("For example: “A bedroom with a double bed and a desk by the window.” Claude proposes a layout from your catalog, and the app checks it before you see it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func progressRow(_ progress: LayoutAssistantProgress) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                ProgressView()
                Text(verbatim: progress.statusText)
                Spacer(minLength: 8)
                cancelButton
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(verbatim: progress.statusText)
                }
                cancelButton
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var cancelButton: some View {
        Button("Cancel") { model.cancel() }
            .buttonStyle(.bordered)
            .frame(minHeight: 44)
    }

    private var reviewLink: some View {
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
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityHint("Shows the proposed layout with its checks. Nothing is saved yet.")
    }

    // MARK: Composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("What should the room be used for?", text: $model.draftText, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.roundedBorder)
                .focused($isInputFocused)
                .disabled(model.isWorking)
                .frame(minHeight: 44)
            if let problem = model.requestProblem {
                Label(problem, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { composerButtons }
                VStack(spacing: 8) { composerButtons }
            }
        }
        .padding()
        .background(.bar)
    }

    @ViewBuilder
    private var composerButtons: some View {
        Button {
            isInputFocused = false
            model.send()
        } label: {
            Label("Send", systemImage: "paperplane.fill")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!model.canSend)

        Button {
            isInputFocused = false
            model.critique()
        } label: {
            Label("Critique my layout", systemImage: "checkmark.bubble")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(!model.canCritique)
    }

    // MARK: Helpers

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        if reduceMotion {
            proxy.scrollTo(Self.bottomID, anchor: .bottom)
        } else {
            withAnimation { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
        }
    }

    /// Tells VoiceOver when a proposal, a critique or a problem arrives.
    private func announce(_ message: LayoutAssistantMessage?) {
        guard let message, message.role == .assistant else { return }
        switch message.kind {
        case .proposal:
            AccessibilityNotification.Announcement("Proposal ready. Choose Review proposal.").post()
        case .critique:
            AccessibilityNotification.Announcement("Critique ready.").post()
        case .failure:
            AccessibilityNotification.Announcement("Problem: \(message.text)").post()
        case .request, .notice:
            break
        }
    }
}
