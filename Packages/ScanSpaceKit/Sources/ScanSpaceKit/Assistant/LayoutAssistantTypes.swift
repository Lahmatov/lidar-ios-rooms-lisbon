import Foundation

/// Fixed limits of the AI layout assistant (Phase 5). Everything the model sends back is
/// checked against them at the boundary, and everything sent to the model is capped by
/// them, so neither a hostile answer nor a huge catalog can exhaust memory or tokens.
public enum LayoutAssistantLimits {
    /// Corrections requested after the first proposal. With the first proposal that is
    /// at most `maxProposals` proposals per request.
    public static let maxFixRounds = 3
    public static let maxProposals = maxFixRounds + 1
    /// Most placements accepted from one `propose_layout` call.
    public static let maxProposedPlacements = 200
    /// A coordinate further than this outside the plan's bounds is "absurd"
    /// (`LayoutViolationKind.coordinateOutOfRange`); nearer ones are left to the geometry
    /// checks, which explain the problem better.
    public static let coordinateMarginMeters: Double = 50
    /// Largest absolute coordinate accepted when the plan has no bounds.
    public static let maxCoordinateMeters: Double = 1_000
    /// Most catalog items described to the model (own furniture first).
    public static let maxCatalogItems = 300
    /// Longest user request, in characters.
    public static let maxRequestLength = 2_000
    /// Longest per-placement reason kept from the model.
    public static let maxReasonLength = 300
    /// Longest proposal summary kept from the model.
    public static let maxSummaryLength = 1_500
    /// Longest critique text kept from the model.
    public static let maxCritiqueLength = 12_000
    /// Earlier chat turns recapped in a follow-up request.
    public static let maxConversationTurns = 6
    /// Longest recap of one earlier turn.
    public static let maxConversationTurnLength = 600
    /// Most violations listed in one correction message; the rest are counted.
    public static let maxViolationsInFeedback = 40
    /// `output_config.effort` of proposal and critique requests.
    public static let effort = ClaudeEffort.medium
}

/// The language the assistant answers in. Only the two languages the app's users write.
public enum LayoutAssistantLanguage: String, Codable, CaseIterable, Sendable {
    case english
    case russian

    /// The name used in prompts ("Answer in Russian.").
    public var promptName: String {
        switch self {
        case .english: "English"
        case .russian: "Russian"
        }
    }

    /// Russian when `text` holds Cyrillic letters and at least as many of them as Latin
    /// letters; English when it holds only Latin letters; otherwise (no letters, e.g. an
    /// empty critique request) Russian for a Russian app locale and English for any other.
    public static func detect(text: String, locale: Locale = .current) -> LayoutAssistantLanguage {
        var cyrillic = 0
        var latin = 0
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if value >= 0x0400 && value <= 0x04FF {
                cyrillic += 1
            } else if (value >= 0x41 && value <= 0x5A) || (value >= 0x61 && value <= 0x7A) {
                latin += 1
            }
        }
        if cyrillic > 0 && cyrillic >= latin { return .russian }
        if latin > 0 { return .english }
        let code = locale.language.languageCode?.identifier ?? ""
        return code == "ru" ? .russian : .english
    }
}

/// One earlier turn of the assistant chat, recapped for a follow-up request. The text is
/// what the user typed or the summary the assistant gave; never raw model output.
public struct LayoutAssistantTurn: Equatable, Sendable {
    public enum Role: String, Sendable {
        case user
        case assistant
    }

    public var role: Role
    public var text: String

    public init(role: Role, text: String) {
        self.role = role
        self.text = text
    }
}

/// "Arrange the furniture": everything one proposal request needs.
public struct LayoutProposalRequest: Equatable, Sendable {
    public var plan: FloorPlan
    /// Every item the model may place (all sources).
    public var catalog: FurnitureCatalog
    /// The layout the model starts from: the open layout, or the proposal being
    /// previewed when the user asks for a change. `nil` or empty means an empty room.
    public var baseLayout: FurnitureLayout?
    /// What the user typed, untrimmed. Checked with `LayoutAssistantInput.normalizedRequest`.
    public var userRequest: String
    /// Earlier turns of this chat, oldest first.
    public var conversation: [LayoutAssistantTurn]
    public var settings: LayoutValidatorSettings

    public init(
        plan: FloorPlan,
        catalog: FurnitureCatalog,
        baseLayout: FurnitureLayout? = nil,
        userRequest: String,
        conversation: [LayoutAssistantTurn] = [],
        settings: LayoutValidatorSettings = .default
    ) {
        self.plan = plan
        self.catalog = catalog
        self.baseLayout = baseLayout
        self.userRequest = userRequest
        self.conversation = conversation
        self.settings = settings
    }
}

/// A layout the model proposed, after boundary validation: every placement refers to a
/// catalog item and has finite numbers. It is the **complete** layout, not a change list.
public struct LayoutProposal: Equatable, Sendable {
    /// With fresh ids, in the model's order. `roomID` is the room that contains the
    /// centre (the app decides it; the model's `roomId` is only checked).
    public var placements: [FurniturePlacement]
    /// The model's one-line reason per placement id, sanitised and capped.
    public var reasons: [UUID: String]
    /// The model's summary, sanitised and capped; may be empty.
    public var summary: String

    public init(placements: [FurniturePlacement] = [], reasons: [UUID: String] = [:], summary: String = "") {
        self.placements = placements
        self.reasons = reasons
        self.summary = summary
    }

    public var isEmpty: Bool { placements.isEmpty }
}

/// What one proposal of the fix loop looked like (for the progress list and logs).
public struct LayoutProposalRound: Identifiable, Equatable, Sendable {
    /// 1 for the first proposal, up to `LayoutAssistantLimits.maxProposals`.
    public var number: Int
    public var placementCount: Int
    public var violationCount: Int

    public init(number: Int, placementCount: Int, violationCount: Int) {
        self.number = number
        self.placementCount = placementCount
        self.violationCount = violationCount
    }

    public var id: Int { number }
}

/// The result of a proposal request: the best proposal of the fix loop with its report.
public struct LayoutProposalOutcome: Equatable, Sendable {
    /// Why the fix loop stopped.
    public enum Termination: Equatable, Sendable {
        /// The returned proposal has no violations.
        case valid
        /// `LayoutAssistantLimits.maxFixRounds` corrections were used up; the returned
        /// proposal is the one with the fewest violations (the later one on a tie).
        case roundLimitReached
        /// A correction round failed (network, rate limit, no tool call, …) after at
        /// least one usable proposal; that proposal is returned with the error.
        case interrupted(ClaudeError)
    }

    public var proposal: LayoutProposal
    /// Boundary and geometry violations of `proposal`.
    public var report: LayoutValidationReport
    /// Every proposal of the loop, in order.
    public var rounds: [LayoutProposalRound]
    public var termination: Termination
    /// `true` when the catalog had more items than `LayoutAssistantLimits.maxCatalogItems`.
    public var isCatalogTruncated: Bool

    public init(
        proposal: LayoutProposal,
        report: LayoutValidationReport,
        rounds: [LayoutProposalRound],
        termination: Termination,
        isCatalogTruncated: Bool = false
    ) {
        self.proposal = proposal
        self.report = report
        self.rounds = rounds
        self.termination = termination
        self.isCatalogTruncated = isCatalogTruncated
    }

    public var isValid: Bool { report.isValid }
}

/// Where a running assistant request is, for the progress line.
public enum LayoutAssistantProgress: Equatable, Sendable {
    /// Building the request.
    case preparing
    /// Waiting for proposal `round` (1-based) of at most `maxRounds`.
    case waitingForModel(round: Int, maxRounds: Int)
    /// Checking proposal `round` with the validator.
    case validating(round: Int)
    /// Proposal `round` had `violationCount` problems; a correction is being requested.
    case correcting(round: Int, violationCount: Int)
    /// Waiting for the critique text.
    case critiquing

    /// One line for the progress view and VoiceOver.
    public var statusText: String {
        switch self {
        case .preparing:
            return "Preparing the request…"
        case .waitingForModel(let round, let maxRounds):
            if round <= 1 { return "Claude is arranging the furniture…" }
            return "Claude is fixing the layout (try \(round) of \(maxRounds))…"
        case .validating:
            return "Checking the layout…"
        case .correcting(_, let violationCount):
            let noun = violationCount == 1 ? "problem" : "problems"
            return "Found \(violationCount) \(noun), asking Claude to fix them…"
        case .critiquing:
            return "Claude is reviewing your layout…"
        }
    }
}

/// "Critique my layout": a plain-text review, nothing is changed.
public struct LayoutCritiqueRequest: Equatable, Sendable {
    public var plan: FloorPlan
    public var catalog: FurnitureCatalog
    public var layout: FurnitureLayout
    public var settings: LayoutValidatorSettings
    public var language: LayoutAssistantLanguage
    /// An optional question from the user ("is the desk in a good spot?"), untrimmed.
    public var focus: String?

    public init(
        plan: FloorPlan,
        catalog: FurnitureCatalog,
        layout: FurnitureLayout,
        settings: LayoutValidatorSettings = .default,
        language: LayoutAssistantLanguage = .english,
        focus: String? = nil
    ) {
        self.plan = plan
        self.catalog = catalog
        self.layout = layout
        self.settings = settings
        self.language = language
        self.focus = focus
    }
}

public struct LayoutCritique: Equatable, Sendable {
    /// The model's answer (light markdown: headings, bullets, bold), capped. Untrusted:
    /// render it with `AssistantMarkdown`, never as links or HTML.
    public var text: String
    /// What the validator found in the layout (also given to the model as context).
    public var report: LayoutValidationReport
    public var language: LayoutAssistantLanguage

    public init(text: String, report: LayoutValidationReport, language: LayoutAssistantLanguage) {
        self.text = text
        self.report = report
        self.language = language
    }
}

/// Problems of the assistant itself. Claude API problems are thrown as `ClaudeError`
/// unchanged and cancellation as `CancellationError`.
public enum LayoutAssistantError: Error, Equatable, Sendable, LocalizedError {
    /// The request text is empty after trimming.
    case emptyRequest
    case requestTooLong(maxLength: Int)
    /// The floor plan has no room to place furniture in.
    case noRooms
    /// There is nothing in the catalog to place.
    case emptyCatalog
    /// Critique of a layout without any (known) placement.
    case emptyLayout
    /// The critique came back without text.
    case emptyAnswer
    /// No proposal of the loop held a single usable placement.
    case noUsableProposal

    public var errorDescription: String? {
        switch self {
        case .emptyRequest:
            "Describe what you would like, for example “a cosy living room with a reading corner”."
        case .requestTooLong(let maxLength):
            "The request is too long. Keep it under \(maxLength) characters."
        case .noRooms:
            "This scan has no rooms yet, so there is nowhere to place furniture."
        case .emptyCatalog:
            "The catalog is empty. Add furniture to the catalog first."
        case .emptyLayout:
            "This layout has no furniture yet, so there is nothing to review."
        case .emptyAnswer:
            "Claude returned an empty answer. Please try again."
        case .noUsableProposal:
            "Claude did not return a usable layout. Please try again or rephrase the request."
        }
    }
}

/// Checks of what the user typed, shared by the view model (to enable the send button)
/// and the service (which checks again).
public enum LayoutAssistantInput {
    /// The request trimmed and with line breaks and control characters turned into
    /// spaces.
    /// - Throws: `LayoutAssistantError.emptyRequest`, `.requestTooLong`.
    public static func normalizedRequest(_ raw: String) throws -> String {
        let text = singleLine(raw)
        guard !text.isEmpty else { throw LayoutAssistantError.emptyRequest }
        guard text.count <= LayoutAssistantLimits.maxRequestLength else {
            throw LayoutAssistantError.requestTooLong(maxLength: LayoutAssistantLimits.maxRequestLength)
        }
        return text
    }

    /// `raw` without control characters, with runs of whitespace collapsed, cut to
    /// `maxLength` characters when given. Used for every text that goes into a prompt
    /// or comes back from the model as a short single-line value.
    public static func singleLine(_ raw: String, maxLength: Int? = nil) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            let isControl = CharacterSet.controlCharacters.contains(scalar)
            let isLineBreak = CharacterSet.newlines.contains(scalar)
            if isControl || isLineBreak {
                scalars.append(" ")
            } else {
                scalars.append(scalar)
            }
        }
        let collapsed = String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let maxLength else { return collapsed }
        return String(collapsed.prefix(Swift.max(0, maxLength))).trimmingCharacters(in: .whitespaces)
    }
}

/// Reports progress to the UI. Called on the main actor, any number of times.
public typealias LayoutAssistantProgressHandler = @MainActor @Sendable (LayoutAssistantProgress) -> Void

/// The AI layout assistant behind a protocol, so the view model is tested with a fake.
///
/// Both calls are cancellable: cancelling the calling task stops waiting for the API and
/// throws `CancellationError`. Neither call changes any stored layout.
public protocol LayoutAssistantServing: Sendable {
    /// Asks the model for a layout, validates it and lets the model correct it up to
    /// `LayoutAssistantLimits.maxFixRounds` times.
    /// - Throws: `LayoutAssistantError`, `ClaudeError`, `CancellationError`.
    func proposeLayout(
        _ request: LayoutProposalRequest,
        progress: @escaping LayoutAssistantProgressHandler
    ) async throws -> LayoutProposalOutcome

    /// Asks the model for a plain-text review of a layout.
    /// - Throws: `LayoutAssistantError`, `ClaudeError`, `CancellationError`.
    func critiqueLayout(
        _ request: LayoutCritiqueRequest,
        progress: @escaping LayoutAssistantProgressHandler
    ) async throws -> LayoutCritique
}
