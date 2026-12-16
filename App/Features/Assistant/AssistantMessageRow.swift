import SwiftUI
import ScanSpaceKit

/// One chat message as an inset panel: the user's request on the right (tooltip yellow),
/// assistant text, critiques and failures on the left (white), each under a bold sender
/// caption so the sender is never shown by colour alone; notices are a centred line. Each
/// message is a single VoiceOver element with the same label as before Phase 7.
///
/// Phase 7: Equatable over the message, and a critique uses the blocks the message parsed
/// when it was made, so a new message or a progress update never re-renders or re-parses
/// the earlier rows.
struct AssistantMessageRow: View, Equatable {
    let message: LayoutAssistantMessage

    nonisolated static func == (lhs: AssistantMessageRow, rhs: AssistantMessageRow) -> Bool {
        lhs.message == rhs.message
    }

    var body: some View {
        let label = AssistantMessagePresentation.accessibilityLabel(for: message)
        switch message.kind {
        case .request:
            panel(fill: RetroColor.tooltip, alignment: .trailing, label: label) {
                Text(verbatim: message.text)
            }
        case .proposal:
            panel(fill: RetroColor.window, alignment: .leading, label: label) {
                Label {
                    Text(verbatim: message.text)
                } icon: {
                    Image(systemName: "sparkles").accessibilityHidden(true)
                }
            }
        case .critique:
            panel(fill: RetroColor.window, alignment: .leading, label: label) {
                AssistantMarkdownText(blocks: message.blocks)
            }
        case .notice:
            Text(verbatim: message.text)
                .font(.retroSmall)
                .foregroundStyle(RetroColor.text)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: label))
        case .failure(let pointsToSettings):
            panel(fill: RetroColor.window, alignment: .leading, label: label) {
                VStack(alignment: .leading, spacing: 6) {
                    Label {
                        Text(verbatim: message.text)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(RetroColor.errorText)
                            .accessibilityHidden(true)
                    }
                    if pointsToSettings {
                        Text(AssistantMessagePresentation.settingsHint)
                            .font(.retroSmall)
                    }
                }
            }
        }
    }

    /// `label` is what VoiceOver reads; it sits on the same element that ignores its
    /// children, so the panel is one element with one label.
    private func panel<Content: View>(
        fill: Color,
        alignment: HorizontalAlignment,
        label: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 0) {
            if alignment == .trailing { Spacer(minLength: 32) }
            VStack(alignment: .leading, spacing: 4) {
                if let sender = AssistantMessagePresentation.sender(of: message) {
                    Text(sender)
                        .font(.retroCaption)
                }
                content()
                    .font(.retroBody)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(RetroColor.text)
            .retroInsetPanel(fill: fill, padding: 8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: label))
            if alignment == .leading { Spacer(minLength: 32) }
        }
    }
}

/// The texts of a chat message: its sender caption and its VoiceOver label.
enum AssistantMessagePresentation {
    /// Shown under a failure that Settings can fix. Optional-feature wording, no pressure.
    static let settingsHint = "Add or check your API key in Settings to use the assistant."

    /// "You" or "Assistant"; `nil` for a notice (a centred line, not a message).
    static func sender(of message: LayoutAssistantMessage) -> String? {
        switch message.kind {
        case .notice: nil
        case .request, .proposal, .critique, .failure:
            message.role == .user ? "You" : "Assistant"
        }
    }

    static func accessibilityLabel(for message: LayoutAssistantMessage) -> String {
        switch message.kind {
        case .request:
            "You: \(message.text)"
        case .proposal:
            "Assistant proposal: \(message.text)"
        case .critique:
            "Assistant critique: \(message.spokenText)"
        case .notice:
            message.text
        case .failure(let pointsToSettings):
            pointsToSettings
                ? "Problem: \(message.text) \(settingsHint)"
                : "Problem: \(message.text)"
        }
    }
}
