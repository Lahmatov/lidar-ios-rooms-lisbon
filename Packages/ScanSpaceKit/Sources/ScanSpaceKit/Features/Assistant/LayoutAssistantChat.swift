import Foundation

// Value types shared by `LayoutAssistantViewModel` and the assistant screens in `App/`.

/// One bubble of the assistant chat.
public struct LayoutAssistantMessage: Identifiable, Equatable, Sendable {
    public enum Role: String, Sendable {
        case user
        case assistant
    }

    public enum Kind: Equatable, Sendable {
        /// What the user typed (or the fixed text of a critique request).
        case request
        /// The summary of a proposal; the proposal itself is in `LayoutAssistantPreview`.
        case proposal
        /// A critique (light markdown, see `AssistantTextBlock`).
        case critique
        /// A local note: "Applied to “Layout 1”.", "Cancelled.", …
        case notice
        /// An error text. `pointsToSettings` adds an "Open Settings" action.
        case failure(pointsToSettings: Bool)
    }

    public var id: UUID
    public var role: Role
    public var kind: Kind
    /// Plain text. Model text is untrusted: show it as text only (no links, no HTML).
    public var text: String

    public init(id: UUID = UUID(), role: Role, kind: Kind, text: String) {
        self.id = id
        self.role = role
        self.kind = kind
        self.text = text
    }
}

/// Whether the assistant is busy.
public enum LayoutAssistantPhase: Equatable, Sendable {
    case idle
    case working(LayoutAssistantProgress)

    public var isWorking: Bool {
        if case .working = self { return true }
        return false
    }

    public var progress: LayoutAssistantProgress? {
        if case .working(let progress) = self { return progress }
        return nil
    }
}

/// A proposal waiting for the user's decision (Accept, Save as new, Reject, Tweak
/// manually). Nothing is stored until the user decides.
public struct LayoutAssistantPreview: Equatable, Sendable {
    public var outcome: LayoutProposalOutcome
    /// The proposal's placements with their catalog items, in drawing order: feed them
    /// to `LayoutPlanOverlay.shapes` (2D) and `LayoutSolidBuilder.solids` (3D).
    public var resolved: [ResolvedPlacement]

    public init(outcome: LayoutProposalOutcome, resolved: [ResolvedPlacement]) {
        self.outcome = outcome
        self.resolved = resolved
    }

    public var proposal: LayoutProposal { outcome.proposal }
    public var report: LayoutValidationReport { outcome.report }
    public var isValid: Bool { outcome.report.isValid }
    /// Placements to highlight in the 2D and 3D preview.
    public var violatingPlacementIDs: Set<UUID> { outcome.report.violatingPlacementIDs }
    public var solids: [PlacedFurnitureSolid] { LayoutSolidBuilder.solids(for: resolved) }
    public var priceSummary: LayoutPriceSummary { LayoutPricing.summary(for: resolved) }

    /// Box colour of a placement with violations in the 3D preview.
    public static let violationColor = FurnitureColor(red: 0.86, green: 0.2, blue: 0.18)

    /// `solids` with every violating placement shown as a plain box in `violationColor`
    /// (no model), so problems stand out in the existing 3D view without a new renderer.
    /// Colour is never the only cue: the violation list names the same items.
    public var highlightedSolids: [PlacedFurnitureSolid] {
        let violating = violatingPlacementIDs
        return solids.map { solid in
            guard violating.contains(solid.id) else { return solid }
            var marked = solid
            marked.color = Self.violationColor
            marked.modelPath = nil
            marked.parametric = nil
            return marked
        }
    }
}

/// A question the user must answer before the assistant changes anything that exists.
/// A saved layout is never replaced without one of these being confirmed.
public enum LayoutAssistantConfirmation: Identifiable, Equatable, Sendable {
    /// Accept would replace the `placementCount` items of the saved layout `name`.
    case replaceLayout(name: String, placementCount: Int)
    /// Accept or Tweak manually would throw away unsaved manual changes of `name`.
    case discardUnsavedChanges(name: String)

    public var id: String {
        switch self {
        case .replaceLayout(let name, _): "replace:\(name)"
        case .discardUnsavedChanges(let name): "discard:\(name)"
        }
    }

    public var title: String {
        switch self {
        case .replaceLayout(let name, _): "Replace “\(name)”?"
        case .discardUnsavedChanges: "Discard unsaved changes?"
        }
    }

    public var message: String {
        switch self {
        case .replaceLayout(let name, let placementCount):
            let noun = placementCount == 1 ? "item" : "items"
            return "The \(placementCount) \(noun) of “\(name)” will be replaced by the proposed layout. "
                + "Choose “Save as new” to keep both."
        case .discardUnsavedChanges(let name):
            return "“\(name)” has changes that are not saved yet. They will be lost."
        }
    }

    /// Label of the destructive button.
    public var confirmTitle: String {
        switch self {
        case .replaceLayout: "Replace"
        case .discardUnsavedChanges: "Discard"
        }
    }
}

/// An error prepared for the chat: a text and what the user can do about it.
public struct LayoutAssistantFailure: Equatable, Sendable {
    public var message: String
    /// The API key or the model in Settings is the cause.
    public var pointsToSettings: Bool
    /// Trying again later may work (network, rate limit, overload).
    public var isTransient: Bool

    public init(message: String, pointsToSettings: Bool = false, isTransient: Bool = false) {
        self.message = message
        self.pointsToSettings = pointsToSettings
        self.isTransient = isTransient
    }

    public static let genericMessage = "Something went wrong. Please try again."

    /// `nil` for a cancellation (not a failure). `ClaudeError` and
    /// `LayoutAssistantError` keep their own texts; anything else gets a generic one, so
    /// no internal detail reaches the screen.
    public static func make(from error: any Error) -> LayoutAssistantFailure? {
        if error is CancellationError { return nil }
        if let claudeError = error as? ClaudeError {
            return LayoutAssistantFailure(
                message: claudeError.errorDescription ?? genericMessage,
                pointsToSettings: claudeError.pointsToSettings,
                isTransient: claudeError.isTransient
            )
        }
        if let assistantError = error as? LayoutAssistantError {
            return LayoutAssistantFailure(message: assistantError.errorDescription ?? genericMessage)
        }
        return LayoutAssistantFailure(message: genericMessage)
    }
}

// MARK: - Light markdown

/// A run of text inside an `AssistantTextBlock`.
public struct AssistantTextSpan: Equatable, Sendable {
    public var text: String
    public var isBold: Bool

    public init(text: String, isBold: Bool = false) {
        self.text = text
        self.isBold = isBold
    }
}

/// One block of a model answer, as `AssistantMarkdown.blocks(from:)` splits it. Only
/// headings, list items, bold and paragraphs exist: links, images, HTML and code are
/// kept as plain text, so model output can never become something tappable.
public struct AssistantTextBlock: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// `#`…`###`; `level` is 1…3.
        case heading(level: Int)
        /// `- ` or `* `.
        case bullet
        /// `1. `; the number as written.
        case numbered(Int)
        case paragraph
    }

    /// Position of the block in the answer.
    public var id: Int
    public var kind: Kind
    public var spans: [AssistantTextSpan]

    public init(id: Int, kind: Kind, spans: [AssistantTextSpan]) {
        self.id = id
        self.kind = kind
        self.spans = spans
    }

    /// The text without styling (VoiceOver, copying).
    public var plainText: String {
        spans.map(\.text).joined()
    }
}
