import Foundation

/// `LayoutAssistantServing` through the Claude Messages API (ADR 0001).
///
/// A proposal request is one append-only conversation: the model answers through the
/// strict `propose_layout` tool, the app parses the (untrusted) input at the boundary and
/// checks the geometry with a `LayoutValidating`, and any violations go back as the
/// `tool_result` (`is_error: true`) of that call. At most
/// `LayoutAssistantLimits.maxProposals` proposals are requested; the one with the fewest
/// violations is returned (the later one on a tie).
///
/// Earlier messages and assistant blocks (thinking included) are never edited or
/// dropped, so every round reads the cached prefix (tools, system, stable context) and
/// preserved thinking stays bound to the conversation (an edit is a 400). The model is read
/// from Settings once per proposal request. No retries beyond the client's
/// own; no logging here (the client's DEBUG logger redacts the key).
public struct ClaudeLayoutAssistant: LayoutAssistantServing {
    let client: ClaudeClient
    let validator: any LayoutValidating
    let makeID: @Sendable () -> UUID

    /// The live assistant. The API key is read from `secrets` for each request; the model
    /// comes from `settingsStore`.
    public init(
        secrets: any SecretStore,
        settingsStore: any SettingsStore,
        transport: any ClaudeHTTPTransport = URLSessionClaudeTransport(),
        validator: any LayoutValidating = LayoutValidator()
    ) {
        self.init(
            client: ClaudeClient(secrets: secrets, settingsStore: settingsStore, transport: transport),
            validator: validator
        )
    }

    /// An assistant on a prepared client (tests, shared configuration).
    /// - Parameter makeID: ids of proposed placements (deterministic in tests).
    public init(
        client: ClaudeClient,
        validator: any LayoutValidating = LayoutValidator(),
        makeID: @escaping @Sendable () -> UUID = { UUID() }
    ) {
        self.client = client
        self.validator = validator
        self.makeID = makeID
    }

    // MARK: Proposal

    public func proposeLayout(
        _ request: LayoutProposalRequest,
        progress: @escaping LayoutAssistantProgressHandler
    ) async throws -> LayoutProposalOutcome {
        await progress(.preparing)
        let normalized = try LayoutAssistantInput.normalizedRequest(request.userRequest)
        try Self.requireRooms(in: request.plan)
        guard !request.catalog.isEmpty else { throw LayoutAssistantError.emptyCatalog }

        let refs = LayoutAssistantPromptBuilder.refs(
            plan: request.plan, catalog: request.catalog, baseLayout: request.baseLayout
        )
        let session = ProposalSession(
            request: request, refs: refs, featureLabels: refs.featureLabels(for: request.plan), progress: progress
        )
        let first = LayoutAssistantPromptBuilder.proposalRequest(request, normalizedRequest: normalized, refs: refs)
        return try await runFixLoop(first, session: session)
    }

    /// What every round of one proposal request shares.
    struct ProposalSession: Sendable {
        let request: LayoutProposalRequest
        let refs: LayoutAssistantRefs
        let featureLabels: [UUID: String]
        let progress: LayoutAssistantProgressHandler
    }

    /// One evaluated proposal.
    struct Candidate: Equatable, Sendable {
        let proposal: LayoutProposal
        let report: LayoutValidationReport
    }

    /// The tool calls of one turn that ended with at least one `propose_layout` call.
    struct ProposalTurn: Sendable {
        let turn: ClaudeTurn
        /// Every client tool call of the turn, in order (any name).
        let toolCalls: [ClaudeToolUse]
        /// Index into `toolCalls` of the first `propose_layout` call.
        let proposalIndex: Int

        var proposalCall: ClaudeToolUse { toolCalls[proposalIndex] }
    }

    private func runFixLoop(_ first: ClaudeMessagesRequest, session: ProposalSession) async throws -> LayoutProposalOutcome {
        let maxProposals = LayoutAssistantLimits.maxProposals
        var current = first
        var best: Candidate?
        var rounds: [LayoutProposalRound] = []
        for number in 1...maxProposals {
            try Task.checkCancellation()
            await session.progress(.waitingForModel(round: number, maxRounds: maxProposals))
            let proposalTurn: ProposalTurn
            do {
                proposalTurn = try await requestProposalTurn(current)
            } catch let error as ClaudeError {
                guard number > 1, let usable = best, !usable.proposal.isEmpty else { throw error }
                return Self.outcome(usable, rounds: rounds, termination: .interrupted(error), session: session)
            }
            let candidate = try await evaluate(proposalTurn.proposalCall, round: number, session: session)
            rounds.append(LayoutProposalRound(
                number: number, placementCount: candidate.proposal.placements.count,
                violationCount: candidate.report.count
            ))
            best = Self.preferred(best, candidate)
            if candidate.report.isValid && !candidate.proposal.isEmpty {
                return Self.outcome(candidate, rounds: rounds, termination: .valid, session: session)
            }
            guard number < maxProposals else { break }
            await session.progress(.correcting(round: number, violationCount: candidate.report.count))
            current = current.continued(
                after: proposalTurn.turn,
                with: Self.correctionMessage(for: proposalTurn, report: candidate.report, round: number)
            )
        }
        guard let chosen = best, !chosen.proposal.isEmpty else { throw LayoutAssistantError.noUsableProposal }
        return Self.outcome(chosen, rounds: rounds, termination: .roundLimitReached, session: session)
    }

    /// One model turn that must contain a `propose_layout` call. Without one, a reminder
    /// is appended to the history and the turn is repeated once.
    /// - Throws: `ClaudeError.missingToolUse` after the reminder, every client error,
    ///   `CancellationError`.
    func requestProposalTurn(_ request: ClaudeMessagesRequest) async throws -> ProposalTurn {
        let turn = try await client.createMessage(request)
        if let found = Self.proposalTurn(turn) { return found }
        try Task.checkCancellation()
        guard let reminder = turn.reminder(LayoutAssistantPromptBuilder.missingToolReminder) else {
            throw ClaudeError.missingToolUse
        }
        let repeated = try await client.createMessage(request.continued(after: turn, with: reminder))
        guard let found = Self.proposalTurn(repeated) else { throw ClaudeError.missingToolUse }
        return found
    }

    /// Parses the call at the boundary and validates the geometry off the cooperative pool.
    func evaluate(_ call: ClaudeToolUse, round: Int, session: ProposalSession) async throws -> Candidate {
        let request = session.request
        let parsed = LayoutProposalParser.parse(
            LayoutProposalToolInput(json: call.input), plan: request.plan, refs: session.refs, makeID: makeID
        )
        await session.progress(.validating(round: round))
        let input = LayoutValidationInput(
            plan: request.plan, placements: parsed.validationPlacements,
            settings: request.settings, featureLabels: session.featureLabels
        )
        let validator = self.validator
        let geometry = try await BlockingWork.run { validator.validate(input) }
        let report = LayoutValidationReport(
            violations: parsed.boundaryViolations + geometry.violations,
            placementOrder: parsed.proposal.placements.map(\.id)
        )
        return Candidate(proposal: parsed.proposal, report: report)
    }

    // MARK: Helpers

    /// One user message with a `tool_result` for every tool call of the turn: the
    /// validator findings for the first `propose_layout` call, "ignored" for the others.
    static func correctionMessage(for proposalTurn: ProposalTurn, report: LayoutValidationReport, round: Int) -> ClaudeMessage {
        let remaining = LayoutAssistantLimits.maxFixRounds - round
        let correction = LayoutAssistantPromptBuilder.correctionText(report: report, round: round, remainingRounds: remaining)
        var results: [ClaudeContentBlock] = []
        for (index, call) in proposalTurn.toolCalls.enumerated() {
            let text = index == proposalTurn.proposalIndex ? correction : LayoutAssistantPromptBuilder.ignoredToolCallText
            results.append(.toolResult(toolUseID: call.id, content: text, isError: true))
        }
        return ClaudeMessage(role: .user, content: results)
    }

    /// `nil` when the turn has no `propose_layout` call.
    static func proposalTurn(_ turn: ClaudeTurn) -> ProposalTurn? {
        let calls = turn.toolCalls
        guard let index = calls.firstIndex(where: { $0.name == LayoutProposalTool.name }) else { return nil }
        return ProposalTurn(turn: turn, toolCalls: calls, proposalIndex: index)
    }

    /// Fewest violations wins, the later proposal on a tie; a proposal without
    /// placements never beats one with placements.
    static func preferred(_ current: Candidate?, _ new: Candidate) -> Candidate {
        guard let current else { return new }
        if current.proposal.isEmpty != new.proposal.isEmpty {
            return new.proposal.isEmpty ? current : new
        }
        return new.report.count <= current.report.count ? new : current
    }

    static func outcome(
        _ candidate: Candidate,
        rounds: [LayoutProposalRound],
        termination: LayoutProposalOutcome.Termination,
        session: ProposalSession
    ) -> LayoutProposalOutcome {
        LayoutProposalOutcome(
            proposal: candidate.proposal,
            report: candidate.report,
            rounds: rounds,
            termination: termination,
            isCatalogTruncated: session.refs.isCatalogTruncated
        )
    }

    /// - Throws: `LayoutAssistantError.noRooms` when no room has at least three corners.
    static func requireRooms(in plan: FloorPlan) throws {
        let minimumCorners = 3
        guard plan.rooms.contains(where: { $0.polygon.count >= minimumCorners }) else {
            throw LayoutAssistantError.noRooms
        }
    }
}
