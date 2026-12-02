import SwiftUI
import ScanSpaceKit

/// One chat bubble: the user's request on the right, assistant text, critiques, notices
/// and failures on the left. Each bubble is a single VoiceOver element.
struct AssistantMessageRow: View {
    let message: LayoutAssistantMessage

    var body: some View {
        switch message.kind {
        case .request:
            bubble(
                background: Color.accentColor.opacity(0.18), alignment: .trailing, label: "You: \(message.text)"
            ) {
                Text(verbatim: message.text)
            }
        case .proposal:
            bubble(
                background: Color(.secondarySystemGroupedBackground),
                alignment: .leading,
                label: "Assistant proposal: \(message.text)"
            ) {
                Label {
                    Text(verbatim: message.text)
                } icon: {
                    Image(systemName: "sparkles").accessibilityHidden(true)
                }
            }
        case .critique:
            bubble(
                background: Color(.secondarySystemGroupedBackground),
                alignment: .leading,
                label: "Assistant critique: \(plainCritique)"
            ) {
                AssistantMarkdownText(text: message.text)
            }
        case .notice:
            Text(verbatim: message.text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: message.text))
        case .failure(let pointsToSettings):
            failureBubble(pointsToSettings: pointsToSettings)
        }
    }

    private var plainCritique: String {
        AssistantMarkdown.blocks(from: message.text).map(\.plainText).joined(separator: ". ")
    }

    private func failureBubble(pointsToSettings: Bool) -> some View {
        let label = pointsToSettings
            ? "Problem: \(message.text) Open the Settings tab to check your API key and model."
            : "Problem: \(message.text)"
        return bubble(background: Color.red.opacity(0.12), alignment: .leading, label: label) {
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text(verbatim: message.text)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .accessibilityHidden(true)
                }
                if pointsToSettings {
                    Text("Open the Settings tab to check your API key and model.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    /// `label` is what VoiceOver reads; it sits on the same element that ignores its
    /// children, so the bubble is one element with one label.
    private func bubble<Content: View>(
        background: Color,
        alignment: HorizontalAlignment,
        label: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 0) {
            if alignment == .trailing { Spacer(minLength: 32) }
            content()
                .padding(12)
                .background(background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: label))
            if alignment == .leading { Spacer(minLength: 32) }
        }
    }
}
