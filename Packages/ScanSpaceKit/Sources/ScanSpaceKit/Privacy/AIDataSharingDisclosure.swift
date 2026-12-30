import Foundation

/// The words of the consent window and of the consent row in Settings (Phase 7.2).
///
/// They live in the package, next to `AIDataSharingConsent.currentTextVersion`, so the
/// text and its version change together and tests can check that the window names the
/// provider and everything that is sent. The lists below must match what
/// `LayoutAssistantPromptBuilder` and `ClaudeIKEAProductImporter` put into a request:
/// when a request starts to carry another kind of data, add it here **and** raise
/// `AIDataSharingConsent.currentTextVersion`.
public enum AIDataSharingDisclosure {
    /// The company that receives the data.
    public static let providerName = "Anthropic"

    public static let windowTitle = "Send Data to the AI Service?"

    public static let introduction =
        "The AI features are optional. When you use them, ScanSpace sends the data listed below to "
        + "\(providerName), the company that runs the AI service. Nothing is sent before you allow it."

    /// One block of the window: a feature and what it sends.
    public struct Section: Identifiable, Equatable, Sendable {
        public let title: String
        public let items: [String]

        public var id: String { title }

        public init(title: String, items: [String]) {
            self.title = title
            self.items = items
        }
    }

    /// What the layout assistant sends (proposals, corrections and critiques alike).
    public static let assistantSection = Section(
        title: "AI layout assistant",
        items: [
            "The floor plan geometry of the scan: room names and outlines, walls, doors, windows and "
                + "openings, and the outlines of fixed objects the scan found",
            "Your furniture list: names, categories, sizes and prices",
            "The current layout and your layout check settings",
            "The request you type and the earlier messages of that chat",
        ]
    )

    /// What "add product by link" sends.
    public static let productImportSection = Section(
        title: "Add product by link",
        items: [
            "The link you paste, or the article number and the product name you type",
        ]
    )

    /// Every section, in the order the window shows them. One consent covers all of them.
    public static let sections: [Section] = [assistantSection, productImportSection]

    public static let neverSent = "Photos, camera images and 3D scans are never sent."

    public static let directConnection =
        "Requests go directly from this iPhone to \(providerName) with your own API key. "
        + "The developer of ScanSpace does not receive them."

    public static let withdrawal = "You can withdraw this permission at any time in Settings, on the AI page."

    /// Title of the link (or of the summary heading) that leads to the privacy policy.
    public static let privacyPolicyTitle = "Privacy Policy"

    public static let allowTitle = "Allow"
    public static let declineTitle = "Not now"

    // MARK: Settings row

    /// Title of the consent group on the AI page of Settings.
    public static let settingsTitle = "AI data sharing"
    public static let withdrawTitle = "Withdraw Permission"

    /// The state line of the Settings row, e.g. "Allowed on 16 Dec 2026".
    /// - Parameter formattedDate: the grant date as the app formats it; `nil` leaves the
    ///   date out.
    public static func statusText(for consent: AIDataSharingConsent, formattedDate: String? = nil) -> String {
        switch consent {
        case .notAsked:
            return "Not asked yet. You will be asked before the first AI request."
        case .declined:
            return "Not allowed. Nothing is sent to \(providerName)."
        case .granted:
            if consent.isOutdated {
                return "The description of what is sent has changed. You will be asked again before the next AI request."
            }
            guard let formattedDate, !formattedDate.isEmpty else { return "Allowed." }
            return "Allowed on \(formattedDate)."
        }
    }
}
