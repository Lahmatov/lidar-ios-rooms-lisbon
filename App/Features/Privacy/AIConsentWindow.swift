import SwiftUI
import ScanSpaceKit

/// The consent window shown before the first AI request (Phase 7.2): what is sent, to
/// whom, that the feature is optional, and Allow / Not now. All words come from
/// `AIDataSharingDisclosure`. Shown with `aiConsentDialog(for:)`.
struct AIConsentWindow: View {
    let onAllow: () -> Void
    let onDecline: () -> Void

    var body: some View {
        // Large Dynamic Type: when the window does not fit it scrolls, buttons included.
        ViewThatFits(in: .vertical) {
            window
            ScrollView { window }
        }
    }

    private var window: some View {
        RetroWindow(AIDataSharingDisclosure.windowTitle, onClose: onDecline, focusesTitle: true) {
            VStack(alignment: .leading, spacing: RetroMetrics.spacingLarge) {
                HStack(alignment: .top, spacing: RetroMetrics.spacingLarge) {
                    RetroMessageIcon(kind: .question)
                    text(AIDataSharingDisclosure.introduction, font: .retroBody)
                    Spacer(minLength: 0)
                }
                ForEach(AIDataSharingDisclosure.sections) { section in
                    sectionView(section)
                }
                text(AIDataSharingDisclosure.neverSent, font: .retroBody)
                text(AIDataSharingDisclosure.directConnection, font: .retroBody)
                text(AIDataSharingDisclosure.withdrawal, font: .retroBody)
                PrivacyPolicyLinkOrSummary(fillsWidth: true, showsHint: false)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: RetroMetrics.spacing) {
                        Spacer(minLength: 0)
                        buttons(fillsWidth: false)
                    }
                    VStack(spacing: RetroMetrics.spacing) {
                        buttons(fillsWidth: true)
                    }
                }
            }
        }
        .frame(maxWidth: RetroMetrics.dialogMaxWidth)
        .padding(RetroMetrics.screenMargin)
        .accessibilityAddTraits(.isModal)
    }

    private func sectionView(_ section: AIDataSharingDisclosure.Section) -> some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            text(section.title, font: .retroCaption)
            ForEach(section.items, id: \.self) { item in
                HStack(alignment: .firstTextBaseline, spacing: RetroMetrics.spacing) {
                    // Decoration: VoiceOver reads the item, not "bullet".
                    text("•", font: .retroBody)
                        .accessibilityHidden(true)
                    text(item, font: .retroBody)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func text(_ content: String, font: Font) -> some View {
        Text(content)
            .font(font)
            .foregroundStyle(RetroColor.text)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func buttons(fillsWidth: Bool) -> some View {
        Button(AIDataSharingDisclosure.allowTitle, action: onAllow)
            .buttonStyle(.retro(.defaultAction, fillsWidth: fillsWidth))
        Button(AIDataSharingDisclosure.declineTitle, action: onDecline)
            .buttonStyle(.retro(.normal, fillsWidth: fillsWidth))
    }
}

/// The privacy policy link of this build, or the bundled summary when none is configured.
/// Used by the consent window and by Settings, About.
struct PrivacyPolicyLinkOrSummary: View {
    var fillsWidth = true
    var showsHint = true

    var body: some View {
        if let url = AppLinks.privacyPolicyURL {
            if showsHint {
                link(url)
                    .accessibilityHint("Opens the privacy policy in the browser.")
            } else {
                link(url)
            }
        } else {
            Text(PrivacyNotes.summary)
                .font(.retroSmall)
                .foregroundStyle(RetroColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func link(_ url: URL) -> some View {
        Link(AIDataSharingDisclosure.privacyPolicyTitle, destination: url)
            .buttonStyle(.retro(.normal, fillsWidth: fillsWidth))
    }
}

#Preview {
    AIConsentWindow(onAllow: {}, onDecline: {})
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RetroColor.desktop)
}
