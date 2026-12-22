import SwiftUI
import ScanSpaceKit

/// Texts of the privacy rows in Settings that are not part of `AIDataSharingDisclosure`.
enum SettingsPrivacyText {
    static let reviewTitle = "Review and Allow…"
    static let reviewAccessibilityLabel = "Review and Allow"
    static let withdrawn = "Permission withdrawn. Nothing is sent to the AI service."
    /// One line for the assistant introduction and the import sheet: optional, own key.
    static let optionalNote = "Optional: this feature needs your own API key, which you add in Settings."

    /// The status line of the consent group; `date` is formatted for the user's locale.
    static func status(for consent: AIDataSharingConsent, date: Date? = nil) -> String {
        let formatted = date?.formatted(date: .abbreviated, time: .omitted)
        return AIDataSharingDisclosure.statusText(for: consent, formattedDate: formatted)
    }
}

/// Settings, AI page: the consent state, with Review and Allow or Withdraw.
struct AIDataSharingGroup: View {
    let viewModel: SettingsViewModel

    var body: some View {
        let consent = viewModel.aiDataSharingConsent
        RetroGroupBox(AIDataSharingDisclosure.settingsTitle) {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                Text(SettingsPrivacyText.status(for: consent, date: consent.grantDate))
                    .font(.retroBody)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                if consent.isGranted {
                    Button(AIDataSharingDisclosure.withdrawTitle) {
                        viewModel.withdrawAIDataSharing()
                        AccessibilityNotification.Announcement(SettingsPrivacyText.withdrawn).post()
                    }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                } else {
                    Button(SettingsPrivacyText.reviewTitle) {
                        viewModel.reviewAIDataSharing()
                    }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                    .accessibilityLabel(SettingsPrivacyText.reviewAccessibilityLabel)
                }
                Text(AIDataSharingDisclosure.neverSent)
                    .font(.retroSmall)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Settings, About page: the privacy policy link, or the summary when the build has none.
struct PrivacyGroup: View {
    var body: some View {
        RetroGroupBox("Privacy") {
            PrivacyPolicyLinkOrSummary(fillsWidth: true, showsHint: true)
        }
    }
}
